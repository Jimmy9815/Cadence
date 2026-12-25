package remote_test

import (
	"context"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"cadence/internal/api"
	"cadence/internal/domain"
	"cadence/internal/prefs"
	"cadence/internal/remote"
	"cadence/internal/service"
	"cadence/internal/store"
)

func newTestServer(t *testing.T, token string) (*httptest.Server, *store.DB) {
	t.Helper()
	dir := t.TempDir()
	db, err := store.Open(filepath.Join(dir, "remote.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	ps, err := prefs.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	svc := service.New(db, ps)
	srv := api.NewServerWithOptions(svc, nil, api.ServerOptions{Token: token})
	ts := httptest.NewServer(srv)
	t.Cleanup(ts.Close)
	return ts, db
}

func TestNormalizeBaseURL(t *testing.T) {
	got, err := remote.NormalizeBaseURL(" https://cadence.example.com/// ")
	if err != nil || got != "https://cadence.example.com" {
		t.Fatalf("unexpected result: got=%q err=%v", got, err)
	}
	if _, err := remote.NormalizeBaseURL("ftp://cadence.example.com"); err == nil {
		t.Fatal("expected unsupported scheme error")
	}
	if _, err := remote.NormalizeBaseURL(""); err == nil {
		t.Fatal("expected empty URL error")
	}
}

func TestClientAuthAndSnapshotRoundtrip(t *testing.T) {
	ts, _ := newTestServer(t, "secret-token")
	ctx := context.Background()

	// Missing token must fail on protected endpoints, but succeed on health.
	unauth, err := remote.New(ts.URL, "")
	if err != nil {
		t.Fatal(err)
	}
	health, err := unauth.Health(ctx)
	if err != nil || !health.OK || !health.AuthRequired {
		t.Fatalf("unexpected health: %+v err=%v", health, err)
	}
	if _, err := unauth.Snapshot(ctx); err == nil || !strings.Contains(err.Error(), "未授权") {
		t.Fatalf("expected unauthorized error, got %v", err)
	}

	// Authorized client reads snapshot and creates a card & order.
	cl, err := remote.New(ts.URL, "secret-token")
	if err != nil {
		t.Fatal(err)
	}
	snap, err := cl.Snapshot(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if len(snap.Boards) == 0 || len(snap.Stages) == 0 {
		t.Fatalf("expected default boards/stages, got %+v", snap)
	}
	v1, err := cl.DataVersion(ctx)
	if err != nil {
		t.Fatal(err)
	}

	card := domain.NewCard(snap.Boards[0].ID, snap.Stages[0].ID, "远端测试卡片")
	after, err := cl.ApplyCardDraft(ctx, card, true, false)
	if err != nil {
		t.Fatal(err)
	}
	if len(after.Cards) != 1 || after.Cards[0].Title != "远端测试卡片" {
		t.Fatalf("expected created card in snapshot, got %+v", after.Cards)
	}
	v2, err := cl.DataVersion(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if v2 == v1 {
		t.Fatalf("expected data version to advance (v1=%d v2=%d)", v1, v2)
	}
}
