package main

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"

	"cadence/internal/domain"
	"cadence/internal/prefs"
	"cadence/internal/remote"
	"cadence/internal/store"
)

// RemoteConfig holds the persisted desktop remote connection state exposed to the frontend.
type RemoteConfig struct {
	URL       string `json:"url"`
	Token     string `json:"token"`
	Connected bool   `json:"connected"`
	LastError string `json:"lastError,omitempty"`
}

// DesktopDataSource unifies local SQLite and remote cadence-server reads for
// desktop-only features (menu bar tray and 09:00 due reminders).
// When remote mode is active, it NEVER silently falls back to local SQLite.
type DesktopDataSource struct {
	localDB   *store.DB
	prefStore *prefs.Store

	mu            sync.RWMutex
	remoteURL     string
	remoteToken   string
	remoteClient  *remote.Client
	lastRemoteErr string
}

func NewDesktopDataSource(localDB *store.DB, prefStore *prefs.Store) *DesktopDataSource {
	ds := &DesktopDataSource{
		localDB:   localDB,
		prefStore: prefStore,
	}
	ds.LoadFromPrefs()
	return ds
}

// LoadFromPrefs initializes remote mode from persisted preferences and secret store.
// In local mode (empty ServerURL), it avoids touching the OS keychain at startup.
func (ds *DesktopDataSource) LoadFromPrefs() {
	if ds.prefStore == nil {
		return
	}
	p := ds.prefStore.Get()
	rawURL := strings.TrimSpace(p.ServerURL)
	if rawURL == "" {
		ds.mu.Lock()
		ds.remoteURL = ""
		ds.remoteToken = ""
		ds.remoteClient = nil
		ds.lastRemoteErr = ""
		ds.mu.Unlock()
		return
	}
	token := ds.prefStore.ReadRemoteToken()
	cl, err := remote.New(rawURL, token)
	ds.mu.Lock()
	defer ds.mu.Unlock()
	if err != nil {
		ds.remoteURL = rawURL
		ds.remoteToken = token
		ds.remoteClient = nil
		ds.lastRemoteErr = err.Error()
		return
	}
	ds.remoteURL = cl.BaseURL()
	ds.remoteToken = token
	ds.remoteClient = cl
	ds.lastRemoteErr = ""
}

// Config returns the current persisted remote configuration.
func (ds *DesktopDataSource) Config() RemoteConfig {
	ds.mu.RLock()
	defer ds.mu.RUnlock()
	return RemoteConfig{
		URL:       ds.remoteURL,
		Token:     ds.remoteToken,
		Connected: ds.remoteClient != nil && ds.lastRemoteErr == "",
		LastError: ds.lastRemoteErr,
	}
}

func (ds *DesktopDataSource) IsRemote() bool {
	ds.mu.RLock()
	defer ds.mu.RUnlock()
	return ds.remoteURL != ""
}

func (ds *DesktopDataSource) SourceKey() string {
	ds.mu.RLock()
	defer ds.mu.RUnlock()
	if ds.remoteURL != "" {
		return "remote:" + ds.remoteURL
	}
	return "local"
}

// Configure switches between local SQLite (empty url) and remote HTTP server mode,
// persisting the server URL in preferences and the bearer token in the secret store.
func (ds *DesktopDataSource) Configure(rawURL, token string) (RemoteConfig, error) {
	trimmedURL := strings.TrimSpace(rawURL)
	trimmedToken := strings.TrimSpace(token)

	if trimmedURL == "" {
		if ds.prefStore != nil {
			p := ds.prefStore.Get()
			if p.ServerURL != "" {
				p.ServerURL = ""
				if _, err := ds.prefStore.Save(p); err != nil {
					return ds.Config(), domain.Errf("保存数据源设置失败：%v", err)
				}
			}
			if err := ds.prefStore.SaveRemoteToken(""); err != nil {
				return ds.Config(), domain.Errf("清理远端令牌失败：%v", err)
			}
		}
		ds.mu.Lock()
		ds.remoteURL = ""
		ds.remoteToken = ""
		ds.remoteClient = nil
		ds.lastRemoteErr = ""
		ds.mu.Unlock()
		return RemoteConfig{}, nil
	}

	cl, err := remote.New(trimmedURL, trimmedToken)
	if err != nil {
		return ds.Config(), err
	}
	if ds.prefStore != nil {
		p := ds.prefStore.Get()
		p.ServerURL = cl.BaseURL()
		if _, err := ds.prefStore.Save(p); err != nil {
			return ds.Config(), domain.Errf("保存服务端地址失败：%v", err)
		}
		if err := ds.prefStore.SaveRemoteToken(trimmedToken); err != nil {
			return ds.Config(), domain.Errf("保存远端令牌失败：%v", err)
		}
	}

	ds.mu.Lock()
	ds.remoteURL = cl.BaseURL()
	ds.remoteToken = trimmedToken
	ds.remoteClient = cl
	ds.lastRemoteErr = ""
	ds.mu.Unlock()

	return RemoteConfig{
		URL:       cl.BaseURL(),
		Token:     trimmedToken,
		Connected: true,
	}, nil
}

// ActiveSnapshot fetches the snapshot from the active data source (remote or local).
// When remote mode is active and unreachable, it returns an error and NEVER falls back to localDB.
func (ds *DesktopDataSource) ActiveSnapshot(ctx context.Context) (domain.Snapshot, bool, error) {
	ds.mu.RLock()
	url := ds.remoteURL
	cl := ds.remoteClient
	ds.mu.RUnlock()

	if url == "" {
		snap, err := ds.localDB.Snapshot()
		return snap, false, err
	}
	if cl == nil {
		err := domain.Err("远端服务地址配置无效")
		ds.setRemoteErr(err.Error())
		return domain.Snapshot{}, true, err
	}
	if ctx == nil {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
	}
	snap, err := cl.Snapshot(ctx)
	if err != nil {
		ds.setRemoteErr(err.Error())
		return domain.Snapshot{}, true, err
	}
	ds.setRemoteErr("")
	return snap, true, nil
}

// ActiveDataVersion fetches the version number from the active data source.
func (ds *DesktopDataSource) ActiveDataVersion(ctx context.Context) (int, bool, error) {
	ds.mu.RLock()
	url := ds.remoteURL
	cl := ds.remoteClient
	ds.mu.RUnlock()

	if url == "" {
		ver, err := ds.localDB.DataVersion()
		return ver, false, err
	}
	if cl == nil {
		err := domain.Err("远端服务地址配置无效")
		ds.setRemoteErr(err.Error())
		return 0, true, err
	}
	if ctx == nil {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
	}
	ver, err := cl.DataVersion(ctx)
	if err != nil {
		ds.setRemoteErr(err.Error())
		return 0, true, err
	}
	ds.setRemoteErr("")
	return ver, true, nil
}

func (ds *DesktopDataSource) setRemoteErr(msg string) {
	ds.mu.Lock()
	ds.lastRemoteErr = msg
	ds.mu.Unlock()
}

type dueNotificationItem struct {
	Key   string
	ID    string
	Title string
	Body  string
}

func collectUpcomingCards(snap domain.Snapshot, upcomingDays int, now time.Time) []domain.Card {
	doneStages := map[string]bool{}
	for _, st := range snap.Stages {
		if st.Done {
			doneStages[st.ID] = true
		}
	}
	var upcoming []domain.Card
	for _, c := range snap.Cards {
		if c.Archived || doneStages[c.StageID] || c.Due == nil {
			continue
		}
		if domain.DaysLeft(*c.Due, now) <= upcomingDays {
			upcoming = append(upcoming, c)
		}
	}
	sort.Slice(upcoming, func(i, j int) bool {
		return upcoming[i].Due.Before(*upcoming[j].Due)
	})
	return upcoming
}

func collectDueNotifications(snap domain.Snapshot, sourceKey string, leadDays int, now time.Time) []dueNotificationItem {
	if now.Hour() < 9 {
		return nil
	}
	doneStages := map[string]bool{}
	for _, st := range snap.Stages {
		if st.Done {
			doneStages[st.ID] = true
		}
	}
	dayStamp := now.Format("2006-01-02")
	var items []dueNotificationItem

	for _, c := range snap.Cards {
		if c.Archived || doneStages[c.StageID] || c.Due == nil {
			continue
		}
		days := domain.DaysLeft(*c.Due, now)
		if days != 0 && (leadDays <= 0 || days != leadDays) {
			continue
		}
		title := "卡片今日到期"
		if days > 0 {
			title = fmt.Sprintf("卡片还有 %d 天到期", days)
		}
		items = append(items, dueNotificationItem{
			Key:   fmt.Sprintf("%s|card|%s|%s|%d", sourceKey, c.ID, dayStamp, days),
			ID:    "due-" + c.ID,
			Title: title,
			Body:  c.Title,
		})
	}
	for _, o := range snap.Orders {
		if o.Archived || o.Due == nil || o.Total() <= 0 || o.IsFullyShipped() {
			continue
		}
		days := domain.DaysLeft(*o.Due, now)
		if days != 0 && (leadDays <= 0 || days != leadDays) {
			continue
		}
		title := "订单今日到期"
		if days > 0 {
			title = fmt.Sprintf("订单还有 %d 天到期", days)
		}
		items = append(items, dueNotificationItem{
			Key:   fmt.Sprintf("%s|order|%s|%s|%d", sourceKey, o.ID, dayStamp, days),
			ID:    "due-order-" + o.ID,
			Title: title,
			Body:  o.PO,
		})
	}
	return items
}

// mygoSecretStore adapts mygo.Secrets to prefs.SecretStore.
type mygoSecretStore struct {
	getFn    func(key string) ([]byte, error)
	setFn    func(key string, val []byte) error
	deleteFn func(key string) error
	notFound error
}

func (m mygoSecretStore) Get(key string) (string, error) {
	b, err := m.getFn(key)
	if err != nil {
		if m.notFound != nil && errors.Is(err, m.notFound) {
			return "", prefs.ErrSecretNotFound
		}
		return "", err
	}
	return string(b), nil
}

func (m mygoSecretStore) Set(key, value string) error {
	return m.setFn(key, []byte(value))
}

func (m mygoSecretStore) Delete(key string) error {
	err := m.deleteFn(key)
	if err != nil && m.notFound != nil && errors.Is(err, m.notFound) {
		return prefs.ErrSecretNotFound
	}
	return err
}
