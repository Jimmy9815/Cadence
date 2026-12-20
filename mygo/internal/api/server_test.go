package api_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"cadence/internal/api"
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
		t.Fatalf("backup export failed: %v", err)
	}
	resp.Body.Close()
}
