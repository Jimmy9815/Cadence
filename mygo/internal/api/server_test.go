package api_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"cadence/internal/api"
	"cadence/internal/domain"
	"cadence/internal/prefs"
	"cadence/internal/service"
	"cadence/internal/store"
)

func TestHTTPServerEndpoints(t *testing.T) {
	dir := t.TempDir()
	db, err := store.Open(filepath.Join(dir, "api.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ps, err := prefs.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	svc := service.New(db, ps)
	srv := api.NewServer(svc, nil)
	ts := httptest.NewServer(srv)
	defer ts.Close()

	// Health
	resp, err := http.Get(ts.URL + "/api/v1/health")
	if err != nil || resp.StatusCode != 200 {
		t.Fatalf("health failed: %v %v", err, resp)
	}
	resp.Body.Close()

	// Snapshot
	resp, err = http.Get(ts.URL + "/api/v1/snapshot")
	if err != nil || resp.StatusCode != 200 {
		t.Fatalf("snapshot failed: %v", err)
	}
	var snapResp service.SnapshotResponse
	if err := json.NewDecoder(resp.Body).Decode(&snapResp); err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if len(snapResp.Snapshot.Boards) != 2 {
		t.Fatalf("expected 2 seed boards, got %d", len(snapResp.Snapshot.Boards))
	}

	// Quick create card over HTTP
	body, _ := json.Marshal(map[string]string{
		"boardID": snapResp.Snapshot.Stages[0].BoardID,
		"stageID": snapResp.Snapshot.Stages[0].ID,
		"title":   "线上测试卡",
	})
	resp, err = http.Post(ts.URL+"/api/v1/cards/quick-create", "application/json", bytes.NewReader(body))
	if err != nil || resp.StatusCode != 200 {
		t.Fatalf("quick-create failed: %v %d", err, resp.StatusCode)
	}
	resp.Body.Close()

	// Export backup over HTTP
	resp, err = http.Get(ts.URL + "/api/v1/backup/export")
	if err != nil || resp.StatusCode != 200 {
		t.Fatalf("backup export failed: %v %v", err, resp)
	}
	resp.Body.Close()

	// Cross-origin request from untrusted site must be rejected when no token is configured.
	req, _ := http.NewRequest(http.MethodGet, ts.URL+"/api/v1/backup/export", nil)
	req.Header.Set("Origin", "https://evil.example")
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 for untrusted cross-origin, got %d", resp.StatusCode)
	}
	if acao := resp.Header.Get("Access-Control-Allow-Origin"); acao != "" {
		t.Fatalf("expected empty ACAO header for untrusted origin, got %q", acao)
	}
	resp.Body.Close()

	// Loopback dev origin should be permitted against loopback server.
	req, _ = http.NewRequest(http.MethodGet, ts.URL+"/api/v1/version", nil)
	req.Header.Set("Origin", "http://localhost:5173")
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusOK || resp.Header.Get("Access-Control-Allow-Origin") != "http://localhost:5173" {
		t.Fatalf("expected 200 + loopback ACAO, got %d %q", resp.StatusCode, resp.Header.Get("Access-Control-Allow-Origin"))
	}
	resp.Body.Close()
}

func TestHTTPServerTokenAuthAndLoopbackCheck(t *testing.T) {
	if !api.IsLoopbackListenAddr("127.0.0.1:8787") || !api.IsLoopbackListenAddr("localhost:8787") || !api.IsLoopbackListenAddr("[::1]:8787") {
		t.Fatalf("expected loopback addresses to return true")
	}
	if api.IsLoopbackListenAddr("0.0.0.0:8787") || api.IsLoopbackListenAddr(":8787") {
		t.Fatalf("expected wildcard addresses to return false")
	}

	dir := t.TempDir()
	db, err := store.Open(filepath.Join(dir, "auth.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ps, err := prefs.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	srv := api.NewServerWithOptions(service.New(db, ps), nil, api.ServerOptions{
		Token: "top-secret-token",
	})
	ts := httptest.NewServer(srv)
	defer ts.Close()

	// Health stays accessible without token and advertises authRequired.
	resp, err := http.Get(ts.URL + "/api/v1/health")
	if err != nil || resp.StatusCode != http.StatusOK {
		t.Fatalf("health failed: %v %v", err, resp)
	}
	var health map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&health)
	resp.Body.Close()
	if health["authRequired"] != true {
		t.Fatalf("expected authRequired=true, got %+v", health)
	}

	// Missing token -> 401.
	resp, err = http.Get(ts.URL + "/api/v1/snapshot")
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 without token, got %d", resp.StatusCode)
	}
	resp.Body.Close()

	// Wrong token -> 401.
	req, _ := http.NewRequest(http.MethodGet, ts.URL+"/api/v1/snapshot", nil)
	req.Header.Set("Authorization", "Bearer wrong")
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 with wrong token, got %d", resp.StatusCode)
	}
	resp.Body.Close()

	// Correct token -> 200.
	req, _ = http.NewRequest(http.MethodGet, ts.URL+"/api/v1/snapshot", nil)
	req.Header.Set("Authorization", "Bearer top-secret-token")
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 with valid token, got %d", resp.StatusCode)
	}
	resp.Body.Close()
}

func TestProduceBatchHTTPReplay(t *testing.T) {
	dir := t.TempDir()
	db, err := store.Open(filepath.Join(dir, "batch.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ps, err := prefs.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	srv := api.NewServer(service.New(db, ps), nil)
	o := domain.NewProductionOrder("PO")
	it := domain.NewOrderItem()
	it.Code, it.Ordered = "SKU", 10
	o.Items = []domain.OrderItem{it}
	if err := db.SaveOrder(o, true, false); err != nil {
		t.Fatal(err)
	}
	body := []byte(`{"requestID":"req","entries":[{"orderID":"` + o.ID + `","quantities":{"` + it.ID + `":2}}]}`)
	for i := 0; i < 2; i++ {
		w := httptest.NewRecorder()
		srv.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/api/v1/orders/produce-batch", bytes.NewReader(body)))
		var snap domain.Snapshot
		if w.Code != http.StatusOK || json.Unmarshal(w.Body.Bytes(), &snap) != nil || len(snap.Orders) != 1 || snap.Orders[0].Produced() != 2 {
			t.Fatal(w.Body.String())
		}
	}
}
