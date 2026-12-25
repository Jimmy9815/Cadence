package main

import (
	"context"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"

	"cadence/internal/api"
	"cadence/internal/domain"
	"cadence/internal/prefs"
	"cadence/internal/service"
	"cadence/internal/store"
)

func TestDesktopDataSourceSwitchesBetweenLocalAndRemoteWithoutLeakage(t *testing.T) {
	localDir := t.TempDir()
	localDB, err := store.Open(filepath.Join(localDir, "local.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer localDB.Close()
	localPrefs, err := prefs.Open(localDir)
	if err != nil {
		t.Fatal(err)
	}

	// Seed a local-only due card.
	localSnap, err := localDB.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	dueToday := time.Date(2026, 12, 25, 0, 0, 0, 0, time.Local)
	localCard := domain.NewCard(localSnap.Boards[0].ID, localSnap.Stages[0].ID, "本地旧提醒卡片")
	localCard.Due = &dueToday
	if err := localDB.SaveCard(localCard); err != nil {
		t.Fatal(err)
	}

	// Start a separate remote server with a distinct due card.
	remoteDir := t.TempDir()
	remoteDB, err := store.Open(filepath.Join(remoteDir, "remote.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer remoteDB.Close()
	remotePrefs, err := prefs.Open(remoteDir)
	if err != nil {
		t.Fatal(err)
	}
	remoteSnapInit, err := remoteDB.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	remoteCard := domain.NewCard(remoteSnapInit.Boards[0].ID, remoteSnapInit.Stages[0].ID, "远端协作卡片")
	remoteCard.Due = &dueToday
	if err := remoteDB.SaveCard(remoteCard); err != nil {
		t.Fatal(err)
	}
	remoteSvc := service.New(remoteDB, remotePrefs)
	ts := httptest.NewServer(api.NewServerWithOptions(remoteSvc, nil, api.ServerOptions{
		Token: "team-secret",
	}))
	defer ts.Close()

	ds := NewDesktopDataSource(localDB, localPrefs)

	// 1. Local mode reads local card.
	snap, isRemote, err := ds.ActiveSnapshot(context.Background())
	if err != nil || isRemote {
		t.Fatalf("expected local snapshot, isRemote=%v err=%v", isRemote, err)
	}
	now := time.Date(2026, 12, 25, 9, 30, 0, 0, time.Local)
	upcoming := collectUpcomingCards(snap, 7, now)
	if len(upcoming) != 1 || upcoming[0].Title != "本地旧提醒卡片" {
		t.Fatalf("expected local card, got %+v", upcoming)
	}

	// 2. Switch to remote mode -> reads ONLY remote card, persists URL + token.
	cfg, err := ds.Configure(ts.URL, "team-secret")
	if err != nil || !cfg.Connected || cfg.URL != ts.URL {
		t.Fatalf("configure remote failed: cfg=%+v err=%v", cfg, err)
	}
	snap, isRemote, err = ds.ActiveSnapshot(context.Background())
	if err != nil || !isRemote {
		t.Fatalf("expected remote snapshot, isRemote=%v err=%v", isRemote, err)
	}
	upcoming = collectUpcomingCards(snap, 7, now)
	if len(upcoming) != 1 || upcoming[0].Title != "远端协作卡片" {
		t.Fatalf("expected remote card in tray/reminders, got %+v", upcoming)
	}
	notices := collectDueNotifications(snap, ds.SourceKey(), 0, now)
	if len(notices) != 1 || notices[0].Body != "远端协作卡片" {
		t.Fatalf("expected remote due notification, got %+v", notices)
	}

	// 3. Reopening DesktopDataSource restores remote config from prefs + secret store.
	reopened := NewDesktopDataSource(localDB, localPrefs)
	if !reopened.IsRemote() || reopened.Config().Token != "team-secret" {
		t.Fatalf("expected restored remote config, got %+v", reopened.Config())
	}

	// 4. When remote server shuts down, ActiveSnapshot MUST error and MUST NOT leak local DB data.
	ts.Close()
	if _, isRemote, err := ds.ActiveSnapshot(context.Background()); err == nil || !isRemote {
		t.Fatalf("expected error without local fallback when remote unreachable, isRemote=%v err=%v", isRemote, err)
	}

	// 5. Switch back to local clears persisted URL and token.
	if _, err := ds.Configure("", ""); err != nil {
		t.Fatal(err)
	}
	if ds.IsRemote() || localPrefs.Get().ServerURL != "" || localPrefs.ReadRemoteToken() != "" {
		t.Fatalf("expected clean local reset, url=%q token=%q", localPrefs.Get().ServerURL, localPrefs.ReadRemoteToken())
	}
}
