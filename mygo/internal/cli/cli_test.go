package cli_test

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"cadence/internal/api"
	"cadence/internal/cli"
	"cadence/internal/prefs"
	"cadence/internal/store"
	"cadence/internal/service"
)

func TestCardAndOrderCLILifecycle(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "cli.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()

	// Boards
	out, err := cli.Execute([]string{"boards"}, db)
	if err != nil {
		t.Fatal(err)
	}
	var boardsResp map[string]any
	if err := json.Unmarshal(out, &boardsResp); err != nil {
		t.Fatal(err)
	}

	// Create card
	out, err = cli.Execute([]string{
		"create", "--title", "样品A", "--client", "李", "--brand", " Kempa ",
		"--priority", "urgent", "--tags", "红，蓝", "--due", "2028-02-29", "--add-item", "验收",
	}, db)
	if err != nil {
		t.Fatal(err)
	}
	var card map[string]any
	_ = json.Unmarshal(out, &card)
	cardID := card["id"].(string)
	if card["due"] != "2028-02-29" || card["brand"] != "Kempa" {
		t.Fatalf("unexpected card output: %+v", card)
	}

	// Production order CLI
	out, err = cli.Execute([]string{"order", "create", "--name", "PO-001", "--client", "甲", "--generate-card"}, db)
	if err != nil {
		t.Fatal(err)
	}
	var order map[string]any
	_ = json.Unmarshal(out, &order)
	orderID := order["id"].(string)

	out, err = cli.Execute([]string{"order", "add-item", orderID, "--model", "FX1", "--ordered", "100", "--unit", "件"}, db)
	if err != nil {
		t.Fatal(err)
	}
	_ = json.Unmarshal(out, &order)
	items := order["items"].([]any)
	itemID := items[0].(map[string]any)["id"].(string)

	if _, err := cli.Execute([]string{"order", "produce", orderID, "--item", itemID, "--qty", "40"}, db); err != nil {
		t.Fatal(err)
	}
	out, err = cli.Execute([]string{"order", "ship", orderID, "--item", itemID, "--qty", "30", "--batch", "SH-001"}, db)
	if err != nil {
		t.Fatal(err)
	}
	_ = json.Unmarshal(out, &order)
	if order["shipped"].(float64) != 30 || order["stock"].(float64) != 10 {
		t.Fatalf("unexpected order metrics: %+v", order)
	}

	// Archive card
	if _, err := cli.Execute([]string{"archive", cardID}, db); err != nil {
		t.Fatal(err)
	}
	out, err = cli.Execute([]string{"list"}, db)
	if err != nil {
		t.Fatal(err)
	}
	var activeCards []any
	_ = json.Unmarshal(out, &activeCards)
	// 1 auto-generated production card remains active
	if len(activeCards) != 1 {
		t.Fatalf("expected 1 active card (generated), got %d", len(activeCards))
	}
}

func TestRemoteServerCLILifecycleAndAuth(t *testing.T) {
	dir := t.TempDir()
	db, err := store.Open(filepath.Join(dir, "remote-cli.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ps, err := prefs.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	svc := service.New(db, ps)
	ts := httptest.NewServer(api.NewServerWithOptions(svc, nil, api.ServerOptions{
		Token: "cli-secret-token",
	}))
	defer ts.Close()

	run := func(args ...string) (int, string, string) {
		var stdout, stderr bytes.Buffer
		code := cli.Run(args, nil, &stdout, &stderr)
		return code, strings.TrimSpace(stdout.String()), strings.TrimSpace(stderr.String())
	}

	// Reject conflicting --db and --server
	if code, _, errOut := run("--db", "/tmp/a.sqlite", "--server", ts.URL, "boards"); code != 1 || !strings.Contains(errOut, "不能同时使用") {
		t.Fatalf("expected conflict error, got code=%d stderr=%s", code, errOut)
	}

	// Reject missing token on protected server
	if code, _, errOut := run("--server", ts.URL, "boards"); code != 1 || !strings.Contains(errOut, "未授权") {
		t.Fatalf("expected unauthorized error, got code=%d stderr=%s", code, errOut)
	}

	// Boards with explicit flags
	code, out, errOut := run("--server", ts.URL, "--token", "cli-secret-token", "boards")
	if code != 0 {
		t.Fatalf("boards failed: code=%d stderr=%s", code, errOut)
	}
	if !strings.Contains(out, `"boards"`) {
		t.Fatalf("unexpected boards output: %s", out)
	}

	// Env var fallback (CADENCE_SERVER + CADENCE_API_TOKEN)
	t.Setenv("CADENCE_SERVER", ts.URL)
	t.Setenv("CADENCE_API_TOKEN", "cli-secret-token")

	code, out, errOut = run("create", "--title", "远端样品卡", "--client", "客户甲", "--priority", "high")
	if code != 0 {
		t.Fatalf("remote create failed: code=%d stderr=%s", code, errOut)
	}
	var card map[string]any
	if err := json.Unmarshal([]byte(out), &card); err != nil {
		t.Fatal(err)
	}
	cardID := card["id"].(string)

	// Update + archive + restore card remotely
	if code, _, errOut = run("update", cardID, "--notes", "远端更新", "--add-item", "确认打样"); code != 0 {
		t.Fatalf("remote update failed: %s", errOut)
	}
	if code, _, errOut = run("archive", cardID); code != 0 {
		t.Fatalf("remote archive failed: %s", errOut)
	}
	if code, _, errOut = run("restore", cardID); code != 0 {
		t.Fatalf("remote restore failed: %s", errOut)
	}

	// ProductionOrder full lifecycle remotely
	code, out, errOut = run("order", "create", "--name", "PO-R01", "--client", "客户甲", "--generate-card")
	if code != 0 {
		t.Fatalf("remote order create failed: %s", errOut)
	}
	var order map[string]any
	_ = json.Unmarshal([]byte(out), &order)
	orderID := order["id"].(string)

	code, out, errOut = run("order", "add-item", orderID, "--model", "FX1", "--ordered", "50", "--unit", "套")
	if code != 0 {
		t.Fatalf("remote add-item failed: %s", errOut)
	}
	_ = json.Unmarshal([]byte(out), &order)
	itemID := order["items"].([]any)[0].(map[string]any)["id"].(string)

	if code, _, errOut = run("order", "produce", orderID, "--item", itemID, "--qty", "20"); code != 0 {
		t.Fatalf("remote produce failed: %s", errOut)
	}
	code, out, errOut = run("order", "ship", orderID, "--item", itemID, "--qty", "15", "--batch", "SH-R1")
	if code != 0 {
		t.Fatalf("remote ship failed: %s", errOut)
	}
	_ = json.Unmarshal([]byte(out), &order)
	if order["shipped"].(float64) != 15 || order["stock"].(float64) != 5 {
		t.Fatalf("unexpected remote order state: %+v", order)
	}
	code, out, errOut = run("order", "ship-stock", orderID, "--item", itemID)
	if code != 0 {
		t.Fatalf("remote ship-stock failed: %s", errOut)
	}
	_ = json.Unmarshal([]byte(out), &order)
	if order["shipped"].(float64) != 20 || order["stock"].(float64) != 0 {
		t.Fatalf("unexpected remote order after ship-stock: %+v", order)
	}
}
