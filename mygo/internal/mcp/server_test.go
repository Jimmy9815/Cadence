package mcp_test

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"cadence/internal/api"
	"cadence/internal/mcp"
	"cadence/internal/prefs"
	"cadence/internal/remote"
	"cadence/internal/service"
	"cadence/internal/store"
)

func runRPC(t *testing.T, srv *mcp.Server, requests ...map[string]any) []map[string]any {
	t.Helper()
	var in bytes.Buffer
	for _, req := range requests {
		b, err := json.Marshal(req)
		if err != nil {
			t.Fatal(err)
		}
		in.Write(b)
		in.WriteByte('\n')
	}
	var out bytes.Buffer
	if err := srv.ServeStdio(context.Background(), &in, &out); err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(out.String()), "\n")
	resps := make([]map[string]any, 0, len(lines))
	for _, line := range lines {
		if strings.TrimSpace(line) == "" {
			continue
		}
		var m map[string]any
		if err := json.Unmarshal([]byte(line), &m); err != nil {
			t.Fatalf("invalid json response %q: %v", line, err)
		}
		resps = append(resps, m)
	}
	return resps
}

func decodeToolTextJSON(t *testing.T, resp map[string]any) map[string]any {
	t.Helper()
	result := resp["result"].(map[string]any)
	if isErr, _ := result["isError"].(bool); isErr {
		t.Fatalf("unexpected tool error: %+v", result)
	}
	content := result["content"].([]any)[0].(map[string]any)
	var obj map[string]any
	if err := json.Unmarshal([]byte(content["text"].(string)), &obj); err != nil {
		t.Fatalf("tool output not valid JSON: %v\n%s", err, content["text"])
	}
	return obj
}

func TestMCPServerLocalAndReadOnlyMode(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "mcp.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()

	srv := mcp.NewLocalServer(db, mcp.Options{})
	resps := runRPC(t, srv,
		map[string]any{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": map[string]any{"protocolVersion": "2024-11-05"}},
		map[string]any{"jsonrpc": "2.0", "method": "notifications/initialized"},
		map[string]any{"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
		map[string]any{"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": map[string]any{
			"name": "cadence_create_order",
			"arguments": map[string]any{
				"po": "PO-MCP-1", "client": "客户A", "due": "2027-01-15", "generateCard": true,
				"items": []map[string]any{
					{"model": "FX1 后胸壳", "code": "RRO-001", "ordered": 100, "unit": "件"},
				},
			},
		}},
	)
	// Notification produces no response -> 3 responses
	if len(resps) != 3 {
		t.Fatalf("expected 3 responses, got %d", len(resps))
	}
	tools := resps[1]["result"].(map[string]any)["tools"].([]any)
	if len(tools) < 12 {
		t.Fatalf("expected >=12 tools in read-write mode, got %d", len(tools))
	}
	order := decodeToolTextJSON(t, resps[2])
	orderID := order["id"].(string)
	itemID := order["items"].([]any)[0].(map[string]any)["id"].(string)

	// Record production, record shipment, check unshipped summary
	resps = runRPC(t, srv,
		map[string]any{"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": map[string]any{
			"name": "cadence_record_production",
			"arguments": map[string]any{
				"orderId": orderID,
				"items":   []map[string]any{{"itemId": itemID, "qty": 60}},
			},
		}},
		map[string]any{"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": map[string]any{
			"name": "cadence_record_shipment",
			"arguments": map[string]any{
				"batchNumber": "SH-MCP-01",
				"lines":       []map[string]any{{"orderId": orderID, "itemId": itemID, "qty": 40}},
			},
		}},
		map[string]any{"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": map[string]any{
			"name":      "cadence_unshipped_summary",
			"arguments": map[string]any{"groupBy": "model"},
		}},
	)
	summary := decodeToolTextJSON(t, resps[2])
	rows := summary["rows"].([]any)
	if len(rows) != 1 || rows[0].(map[string]any)["unshipped"].(float64) != 60 {
		t.Fatalf("unexpected unshipped summary: %+v", summary)
	}

	// Read-only server must hide and reject write tools
	roSrv := mcp.NewLocalServer(db, mcp.Options{ReadOnly: true})
	roResps := runRPC(t, roSrv,
		map[string]any{"jsonrpc": "2.0", "id": 10, "method": "tools/list"},
		map[string]any{"jsonrpc": "2.0", "id": 11, "method": "tools/call", "params": map[string]any{
			"name":      "cadence_create_card",
			"arguments": map[string]any{"title": "不应创建"},
		}},
	)
	roTools := roResps[0]["result"].(map[string]any)["tools"].([]any)
	if len(roTools) != 7 {
		t.Fatalf("expected 7 read-only tools, got %d", len(roTools))
	}
	if isErr, _ := roResps[1]["result"].(map[string]any)["isError"].(bool); !isErr {
		t.Fatalf("expected write tool to be rejected in read-only mode: %+v", roResps[1])
	}
}

func TestMCPServerRemoteMode(t *testing.T) {
	dir := t.TempDir()
	db, err := store.Open(filepath.Join(dir, "remote-mcp.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ps, err := prefs.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	svc := service.New(db, ps)
	ts := httptest.NewServer(api.NewServerWithOptions(svc, nil, api.ServerOptions{Token: "mcp-tok"}))
	defer ts.Close()

	cl, err := remote.New(ts.URL, "mcp-tok")
	if err != nil {
		t.Fatal(err)
	}
	srv := mcp.NewRemoteServer(cl, mcp.Options{})
	resps := runRPC(t, srv,
		map[string]any{"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": map[string]any{
			"name":      "cadence_create_card",
			"arguments": map[string]any{"title": "远端 MCP 卡片", "client": "客户B", "priority": "urgent", "items": []string{"核对包装"}},
		}},
		map[string]any{"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": map[string]any{
			"name":      "cadence_overview",
			"arguments": map[string]any{"upcomingDays": 7},
		}},
	)
	card := decodeToolTextJSON(t, resps[0])
	if card["title"] != "远端 MCP 卡片" || card["itemsTotal"].(float64) != 1 {
		t.Fatalf("unexpected remote created card: %+v", card)
	}
	overview := decodeToolTextJSON(t, resps[1])
	if overview["activeCards"].(float64) != 1 {
		t.Fatalf("expected 1 active card in overview, got %+v", overview)
	}
}
