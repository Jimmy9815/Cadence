package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"cadence/internal/domain"
	"github.com/egoist/mygo"
)

const (
	defaultReleaseRepo = "Jimmy9815/Cadence"
	currentAppVersion  = "2.0.0"
)

// UpdateCheckResult describes the outcome of checking for an application update.
type UpdateCheckResult struct {
	CurrentVersion string `json:"currentVersion"`
	AutoEnabled    bool   `json:"autoEnabled"`
	Available      bool   `json:"available"`
	CanAutoInstall bool   `json:"canAutoInstall"`
	LatestVersion  string `json:"latestVersion,omitempty"`
	ReleaseNotes   string `json:"releaseNotes,omitempty"`
	PublishedAt    string `json:"publishedAt,omitempty"`
	DownloadURL    string `json:"downloadURL,omitempty"`
	RolledBack     string `json:"rolledBack,omitempty"`
	Message        string `json:"message"`
}

// UpdateProgressPayload is emitted over IPC while downloading a signed update.
type UpdateProgressPayload struct {
	Downloaded int64 `json:"downloaded"`
	Total      int64 `json:"total"`
	Percent    int   `json:"percent"`
}

type githubRelease struct {
	TagName     string `json:"tag_name"`
	Name        string `json:"name"`
	Body        string `json:"body"`
	HTMLURL     string `json:"html_url"`
	Draft       bool   `json:"draft"`
	Prerelease  bool   `json:"prerelease"`
	PublishedAt string `json:"published_at"`
}

// DesktopUpdater wraps MyGo's signed native Updater and falls back to checking GitHub Releases
// for unsigned/dev builds so users always have a working version check UI.
type DesktopUpdater struct {
	mu          sync.Mutex
	pending     *mygo.Update
	rolledBack  string
	releaseAPI  string // injectable for tests; defaults to GitHub releases/latest
	httpClient  *http.Client
	currentVer  string
}

func NewDesktopUpdater() *DesktopUpdater {
	repo := strings.TrimSpace(os.Getenv("CADENCE_RELEASE_REPO"))
	if repo == "" {
		repo = defaultReleaseRepo
	}
	ver := strings.TrimSpace(mygo.App.Version())
	if ver == "" {
		ver = currentAppVersion
	}
	return &DesktopUpdater{
		rolledBack: mygo.Updater.RolledBack(),
		releaseAPI: fmt.Sprintf("https://api.github.com/repos/%s/releases/latest", repo),
		httpClient: &http.Client{Timeout: 10 * time.Second},
		currentVer: ver,
	}
}

func (u *DesktopUpdater) Status() UpdateCheckResult {
	u.mu.Lock()
	defer u.mu.Unlock()
	msg := "点击「检查更新」获取最新版本"
	if u.rolledBack != "" {
		msg = fmt.Sprintf("上次尝试升级到 %s 启动失败，已自动回退到当前版本。", u.rolledBack)
	}
	return UpdateCheckResult{
		CurrentVersion: u.currentVer,
		AutoEnabled:    mygo.Updater.Enabled(),
		RolledBack:     u.rolledBack,
		Message:        msg,
	}
}

func (u *DesktopUpdater) Check(ctx context.Context) (UpdateCheckResult, error) {
	if ctx == nil {
		ctx = context.Background()
	}
	u.mu.Lock()
	curVer := u.currentVer
	rolledBack := u.rolledBack
	u.mu.Unlock()

	if mygo.Updater.Enabled() {
		up, err := mygo.Updater.Check(ctx)
		if err != nil {
			return UpdateCheckResult{
				CurrentVersion: curVer,
				AutoEnabled:    true,
				RolledBack:     rolledBack,
				Message:        "检查更新失败",
			}, domain.Errf("检查更新失败：%v", err)
		}
		u.mu.Lock()
		u.pending = up
		u.mu.Unlock()
		if up == nil {
			return UpdateCheckResult{
				CurrentVersion: curVer,
				AutoEnabled:    true,
				Available:      false,
				RolledBack:     rolledBack,
				Message:        fmt.Sprintf("当前已是最新版本（v%s）", curVer),
			}, nil
		}
		pub := ""
		if !up.Date.IsZero() {
			pub = up.Date.Local().Format("2006-01-02")
		}
		return UpdateCheckResult{
			CurrentVersion: curVer,
			AutoEnabled:    true,
			Available:      true,
			CanAutoInstall: true,
			LatestVersion:  up.Version,
			ReleaseNotes:   strings.TrimSpace(up.Notes),
			PublishedAt:    pub,
			RolledBack:     rolledBack,
			Message:        fmt.Sprintf("发现新版本 v%s，支持一键下载安装并重启", up.Version),
		}, nil
	}

	// Fallback: check latest GitHub Release tag so ad-hoc/local builds still get update notifications.
	return u.checkGitHubRelease(ctx, curVer, rolledBack)
}

func (u *DesktopUpdater) checkGitHubRelease(ctx context.Context, curVer, rolledBack string) (UpdateCheckResult, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u.releaseAPI, nil)
	if err != nil {
		return UpdateCheckResult{}, domain.Errf("构造更新请求失败：%v", err)
	}
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("User-Agent", "Cadence/"+curVer)

	client := u.httpClient
	if client == nil {
		client = &http.Client{Timeout: 10 * time.Second}
	}
	resp, err := client.Do(req)
	if err != nil {
		return UpdateCheckResult{}, domain.Errf("无法连接更新服务：%v", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode == http.StatusNotFound {
		return UpdateCheckResult{
			CurrentVersion: curVer,
			AutoEnabled:    false,
			Available:      false,
			RolledBack:     rolledBack,
			Message:        fmt.Sprintf("当前已是最新版本（v%s，尚无正式发布包）", curVer),
		}, nil
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return UpdateCheckResult{}, domain.Errf("检查更新失败（HTTP %d）", resp.StatusCode)
	}
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 2<<20))
	if err != nil {
		return UpdateCheckResult{}, domain.Errf("读取更新信息失败：%v", err)
	}
	var rel githubRelease
	if err := json.Unmarshal(raw, &rel); err != nil {
		return UpdateCheckResult{}, domain.Errf("解析更新信息失败：%v", err)
	}
	latest := strings.TrimPrefix(strings.TrimSpace(rel.TagName), "v")
	if latest == "" || rel.Draft || rel.Prerelease || mygo.CompareUpdateVersions(latest, curVer) <= 0 {
		return UpdateCheckResult{
			CurrentVersion: curVer,
			AutoEnabled:    false,
			Available:      false,
			LatestVersion:  latest,
			RolledBack:     rolledBack,
			Message:        fmt.Sprintf("当前已是最新版本（v%s）", curVer),
		}, nil
	}
	pub := ""
	if t, err := time.Parse(time.RFC3339, rel.PublishedAt); err == nil {
		pub = t.Local().Format("2006-01-02")
	}
	return UpdateCheckResult{
		CurrentVersion: curVer,
		AutoEnabled:    false,
		Available:      true,
		CanAutoInstall: false,
		LatestVersion:  latest,
		ReleaseNotes:   strings.TrimSpace(rel.Body),
		PublishedAt:    pub,
		DownloadURL:    rel.HTMLURL,
		RolledBack:     rolledBack,
		Message:        fmt.Sprintf("发现新版本 v%s（当前构建未启用签名自动更新，可前往 Release 页面下载）", latest),
	}, nil
}

func (u *DesktopUpdater) Install(ctx context.Context, onProgress func(downloaded, total int64)) error {
	u.mu.Lock()
	up := u.pending
	u.mu.Unlock()
	if up == nil {
		if !mygo.Updater.Enabled() {
			return domain.Err("当前构建未启用签名自动更新（需在 mygo.config.ts 配置 updates 公钥后发布）")
		}
		var err error
		up, err = mygo.Updater.Check(ctx)
		if err != nil {
			if errors.Is(err, mygo.ErrUpdatesDisabled) {
				return domain.Err("当前构建未启用自动更新")
			}
			return domain.Errf("检查更新失败：%v", err)
		}
		if up == nil {
			return domain.Err("当前已是最新版本")
		}
	}
	if err := up.Install(ctx, onProgress); err != nil {
		return domain.Errf("安装更新失败：%v", err)
	}
	u.mu.Lock()
	u.pending = nil
	u.mu.Unlock()
	return nil
}
