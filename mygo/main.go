package main

import (
	"context"
	_ "embed"
	"encoding/base64"
	"flag"
	"fmt"
	"io/fs"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"time"

	"cadence/internal/api"
	"cadence/internal/cli"
	"cadence/internal/domain"
	"cadence/internal/mcp"
	"cadence/internal/prefs"
	"cadence/internal/service"
	"cadence/internal/store"
	"github.com/egoist/mygo"
)

//go:embed resources/tray-icon.png
var trayIconPNG []byte

// Typed events pushed from Go to the webview frontend.
var (
	DataChanged       = mygo.NewEvent[int]("dataChanged")
	OpenQuickCapture  = mygo.NewEvent[bool]("openQuickCapture")
	OpenSettingsEvent = mygo.NewEvent[string]("openSettings")
	OpenCardEvent     = mygo.NewEvent[string]("openCard")
	UpdateProgress    = mygo.NewEvent[UpdateProgressPayload]("updateProgress")
)

type DesktopInfo struct {
	OS              string `json:"os"`
	Arch            string `json:"arch"`
	Version         string `json:"version"`
	IsDesktop       bool   `json:"isDesktop"`
	HotkeyAvailable bool   `json:"hotkeyAvailable"`
	OpenAtLogin     bool   `json:"openAtLogin"`
	DBPath          string `json:"dbPath"`
	RemoteURL       string `json:"remoteURL"`
	SecretsSecured  bool   `json:"secretsSecured"`
}

type PickedAttachment struct {
	ID        string    `json:"id"`
	Name      string    `json:"name"`
	Path      string    `json:"path"`
	Directory bool      `json:"directory"`
	Created   time.Time `json:"created"`
}

type Desktop struct {
	svc             *service.CadenceService
	source          *DesktopDataSource
	updater         *DesktopUpdater
	mu              sync.Mutex
	trayMu          sync.Mutex
	trayUpdating    bool
	trayDirty       bool
	mainWin         *mygo.Window
	tray            *mygo.Tray
	hotkeyAvailable bool
	notifiedDay     string
	notifiedKeys    map[string]bool
}

func (d *Desktop) Info() DesktopInfo {
	d.mu.Lock()
	hotkey := d.hotkeyAvailable
	d.mu.Unlock()
	remoteURL := ""
	if d.source != nil {
		remoteURL = d.source.Config().URL
	}
	return DesktopInfo{
		OS:              runtime.GOOS,
		Arch:            runtime.GOARCH,
		Version:         "2.0.0",
		IsDesktop:       true,
		HotkeyAvailable: hotkey,
		OpenAtLogin:     mygo.App.OpenAtLogin(),
		DBPath:          d.svc.DB.Path(),
		RemoteURL:       remoteURL,
		SecretsSecured:  d.svc.Prefs.HasSecretStore(),
	}
}

func (d *Desktop) GetRemoteConfig() RemoteConfig {
	if d.source == nil {
		return RemoteConfig{}
	}
	return d.source.Config()
}

func (d *Desktop) ConfigureRemote(url, token string) (RemoteConfig, error) {
	if d.source == nil {
		return RemoteConfig{}, domain.Err("数据源未初始化")
	}
	cfg, err := d.source.Configure(url, token)
	if err != nil {
		return cfg, err
	}
	go func() {
		d.refreshTrayMenu()
		d.checkDueReminders()
	}()
	return cfg, nil
}

func (d *Desktop) NotifyRemoteChanged() {
	if d.source == nil || !d.source.IsRemote() {
		return
	}
	go d.refreshTrayMenu()
}

func (d *Desktop) GetUpdateStatus() UpdateCheckResult {
	if d.updater == nil {
		return UpdateCheckResult{CurrentVersion: currentAppVersion, Message: "更新模块未初始化"}
	}
	return d.updater.Status()
}

func (d *Desktop) CheckForUpdates(ctx context.Context) (UpdateCheckResult, error) {
	if d.updater == nil {
		return UpdateCheckResult{CurrentVersion: currentAppVersion}, domain.Err("更新模块未初始化")
	}
	return d.updater.Check(ctx)
}

func (d *Desktop) InstallUpdate(ctx context.Context) error {
	if d.updater == nil {
		return domain.Err("更新模块未初始化")
	}
	d.mu.Lock()
	win := d.mainWin
	d.mu.Unlock()
	return d.updater.Install(ctx, func(downloaded, total int64) {
		if win == nil {
			return
		}
		pct := 0
		if total > 0 {
			pct = int(downloaded * 100 / total)
			if pct > 100 {
				pct = 100
			}
		}
		_ = UpdateProgress.Emit(win, UpdateProgressPayload{
			Downloaded: downloaded,
			Total:      total,
			Percent:    pct,
		})
	})
}

func (d *Desktop) RelaunchApp() {
	mygo.App.Relaunch()
}

func (d *Desktop) SetOpenAtLogin(enabled bool) (bool, error) {
	if err := mygo.App.SetOpenAtLogin(enabled); err != nil {
		return mygo.App.OpenAtLogin(), domain.Errf("无法更改开机启动设置：%v", err)
	}
	return mygo.App.OpenAtLogin(), nil
}

func (d *Desktop) ApplyDesktopSettings(p prefs.Preferences) DesktopInfo {
	d.configureHotkey(p.GlobalHotkeyEnabled)
	d.configureTray(p.ShowMenuBarExtra)
	d.refreshTrayMenu()
	return d.Info()
}

func (d *Desktop) PickAttachments(ctx context.Context, directories bool) ([]PickedAttachment, error) {
	paths, err := mygo.Dialog.Open(mygo.OpenDialogOptions{
		Parent:    mygo.CallerWindow(ctx),
		Title:     "选择关联文件或文件夹",
		Directory: directories,
		Multiple:  true,
	})
	if err != nil {
		return nil, domain.Err(err.Error())
	}
	out := make([]PickedAttachment, 0, len(paths))
	for _, p := range paths {
		info, err := os.Stat(p)
		if err != nil {
			continue
		}
		out = append(out, PickedAttachment{
			ID:        domain.NewID(),
			Name:      filepath.Base(p),
			Path:      p,
			Directory: info.IsDir(),
			Created:   time.Now(),
		})
	}
	return out, nil
}

type PickedImage struct {
	FileName      string `json:"fileName"`
	ContentBase64 string `json:"contentBase64"`
}

func (d *Desktop) PickImage(ctx context.Context) (PickedImage, error) {
	paths, err := mygo.Dialog.Open(mygo.OpenDialogOptions{
		Parent: mygo.CallerWindow(ctx),
		Title:  "选择单据或聊天截图",
		Filters: []mygo.FileFilter{
			{Name: "图片文件", Extensions: []string{"png", "jpg", "jpeg", "webp", "heic", "heif"}},
		},
	})
	if err != nil {
		return PickedImage{}, domain.Err(err.Error())
	}
	if len(paths) == 0 {
		return PickedImage{}, nil
	}
	raw, err := os.ReadFile(paths[0])
	if err != nil {
		return PickedImage{}, domain.Errf("读取图片失败：%v", err)
	}
	return PickedImage{
		FileName:      filepath.Base(paths[0]),
		ContentBase64: base64.StdEncoding.EncodeToString(raw),
	}, nil
}

func (d *Desktop) PickImages(ctx context.Context) ([]PickedImage, error) {
	paths, err := mygo.Dialog.Open(mygo.OpenDialogOptions{
		Parent:   mygo.CallerWindow(ctx),
		Title:    "选择产品图片",
		Multiple: true,
		Filters: []mygo.FileFilter{
			{Name: "图片文件", Extensions: []string{"png", "jpg", "jpeg", "webp", "heic", "heif"}},
		},
	})
	if err != nil {
		return nil, domain.Err(err.Error())
	}
	out := make([]PickedImage, 0, len(paths))
	for _, p := range paths {
		raw, err := os.ReadFile(p)
		if err != nil {
			continue
		}
		out = append(out, PickedImage{
			FileName:      filepath.Base(p),
			ContentBase64: base64.StdEncoding.EncodeToString(raw),
		})
	}
	return out, nil
}

func (d *Desktop) PickSpreadsheet(ctx context.Context) (string, error) {
	paths, err := mygo.Dialog.Open(mygo.OpenDialogOptions{
		Parent: mygo.CallerWindow(ctx),
		Title:  "选择订单或出货表格",
		Filters: []mygo.FileFilter{
			{Name: "表格文件", Extensions: []string{"xlsx", "csv", "xls"}},
		},
	})
	if err != nil {
		return "", domain.Err(err.Error())
	}
	if len(paths) == 0 {
		return "", nil
	}
	return paths[0], nil
}

func (d *Desktop) ExportBackupDialog(ctx context.Context) (string, error) {
	defaultName := "Cadence-" + time.Now().Format("20060102-150405") + ".json"
	target, err := mygo.Dialog.Save(mygo.SaveDialogOptions{
		Parent:      mygo.CallerWindow(ctx),
		Title:       "导出 Cadence 备份",
		DefaultPath: defaultName,
		Filters:     []mygo.FileFilter{{Name: "JSON 备份", Extensions: []string{"json"}}},
	})
	if err != nil {
		return "", domain.Err(err.Error())
	}
	if target == "" {
		return "", nil
	}
	raw, err := d.svc.ExportBackupJSON()
	if err != nil {
		return "", err
	}
	if err := os.WriteFile(target, []byte(raw), 0o644); err != nil {
		return "", domain.Errf("写入备份文件失败：%v", err)
	}
	return target, nil
}

func (d *Desktop) PickBackupJSON(ctx context.Context) (string, error) {
	paths, err := mygo.Dialog.Open(mygo.OpenDialogOptions{
		Parent:  mygo.CallerWindow(ctx),
		Title:   "选择 Cadence 备份文件",
		Filters: []mygo.FileFilter{{Name: "JSON 备份", Extensions: []string{"json"}}},
	})
	if err != nil {
		return "", domain.Err(err.Error())
	}
	if len(paths) == 0 {
		return "", nil
	}
	raw, err := os.ReadFile(paths[0])
	if err != nil {
		return "", domain.Errf("无法读取备份文件：%v", err)
	}
	return string(raw), nil
}

func (d *Desktop) OpenPath(path string) error {
	if _, err := os.Stat(path); err != nil {
		return domain.Err("原路径已移动或不存在")
	}
	if err := mygo.Shell.OpenPath(path); err != nil {
		return domain.Errf("无法打开路径：%v", err)
	}
	return nil
}

func (d *Desktop) RevealPath(path string) error {
	if _, err := os.Stat(path); err != nil {
		return domain.Err("原路径已移动或不存在")
	}
	if err := mygo.Shell.RevealItem(path); err != nil {
		mygo.Shell.ShowItemInFolder(path)
	}
	return nil
}

func (d *Desktop) PreviewPath(path string) error {
	if _, err := os.Stat(path); err != nil {
		return domain.Err("原文件不存在或已移动")
	}
	if err := mygo.Shell.PreviewItem(path); err != nil {
		return mygo.Shell.OpenPath(path)
	}
	return nil
}

func (d *Desktop) OpenExternal(url string) error {
	return mygo.Shell.OpenExternal(url)
}

func (d *Desktop) configureHotkey(enabled bool) {
	const accel = "CmdOrCtrl+Shift+Alt+N"
	mygo.GlobalShortcut.Unregister(accel)
	if !enabled {
		d.mu.Lock()
		d.hotkeyAvailable = false
		d.mu.Unlock()
		return
	}
	err := mygo.GlobalShortcut.Register(accel, func() {
		d.focusAndQuickCapture()
	})
	d.mu.Lock()
	d.hotkeyAvailable = err == nil
	d.mu.Unlock()
}

func (d *Desktop) focusAndQuickCapture() {
	d.mu.Lock()
	win := d.mainWin
	d.mu.Unlock()
	if win == nil {
		return
	}
	mygo.App.Show()
	win.Show()
	win.Focus()
	_ = OpenQuickCapture.Emit(win, true)
}

func (d *Desktop) configureTray(show bool) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if !show {
		if d.tray != nil {
			d.tray.SetVisible(false)
		}
		return
	}
	if d.tray != nil {
		d.tray.SetVisible(true)
		return
	}
	t, err := mygo.NewTray(mygo.TrayOptions{
		ID:             "cadence-tray",
		Icon:           trayIconPNG,
		IconIsTemplate: true,
		ToolTip:        "Cadence",
	})
	if err != nil {
		return
	}
	t.SetAccessibilityLabel("Cadence")
	d.tray = t
}

func (d *Desktop) refreshTrayMenu() {
	d.trayMu.Lock()
	if d.trayUpdating {
		d.trayDirty = true
		d.trayMu.Unlock()
		return
	}
	d.trayUpdating = true
	d.trayMu.Unlock()

	for {
		d.refreshTrayMenuOnce()
		d.trayMu.Lock()
		if !d.trayDirty {
			d.trayUpdating = false
			d.trayMu.Unlock()
			return
		}
		d.trayDirty = false
		d.trayMu.Unlock()
	}
}

func (d *Desktop) refreshTrayMenuOnce() {
	d.mu.Lock()
	t := d.tray
	win := d.mainWin
	d.mu.Unlock()
	if t == nil {
		return
	}
	p := d.svc.GetPreferences()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	snap, isRemote, err := d.source.ActiveSnapshot(ctx)

	items := []*mygo.MenuItem{
		{
			Label:       "快速新建卡片",
			Accelerator: "CmdOrCtrl+Shift+Alt+N",
			Click: func(*mygo.MenuItem, *mygo.Window) {
				d.focusAndQuickCapture()
			},
		},
		mygo.Separator(),
	}

	if err != nil {
		label := "读取本机数据失败"
		if isRemote {
			label = "线上同步连接异常（点击打开查看）"
		}
		items = append(items, &mygo.MenuItem{Label: label, Disabled: true})
	} else {
		now := time.Now()
		upcoming := collectUpcomingCards(snap, p.MenuBarUpcomingDays, now)
		header := fmt.Sprintf("临期提醒 · %d 天内（%d）", p.MenuBarUpcomingDays, len(upcoming))
		if isRemote {
			header = fmt.Sprintf("线上同步 · 临期提醒 · %d 天内（%d）", p.MenuBarUpcomingDays, len(upcoming))
		}
		items = append(items, &mygo.MenuItem{Label: header, Disabled: true})
		if len(upcoming) == 0 {
			items = append(items, &mygo.MenuItem{Label: "暂无临期事项", Disabled: true})
		} else {
			limit := len(upcoming)
			if limit > 8 {
				limit = 8
			}
			for _, c := range upcoming[:limit] {
				cardID := c.ID
				days := domain.DaysLeft(*c.Due, now)
				badge := fmt.Sprintf("剩 %d 天", days)
				if days < 0 {
					badge = fmt.Sprintf("逾期 %d 天", -days)
				} else if days == 0 {
					badge = "今天到期"
				}
				items = append(items, &mygo.MenuItem{
					Label: c.Title,
					Badge: badge,
					Click: func(*mygo.MenuItem, *mygo.Window) {
						if win != nil {
							mygo.App.Show()
							win.Show()
							win.Focus()
							_ = OpenCardEvent.Emit(win, cardID)
						}
					},
				})
			}
		}
	}
	items = append(items,
		mygo.Separator(),
		&mygo.MenuItem{
			Label: "打开主窗口",
			Click: func(*mygo.MenuItem, *mygo.Window) {
				if win != nil {
					mygo.App.Show()
					win.Show()
					win.Focus()
				}
			},
		},
		&mygo.MenuItem{
			Label: "退出 Cadence",
			Click: func(*mygo.MenuItem, *mygo.Window) {
				mygo.App.Quit()
			},
		},
	)
	t.SetMenu(mygo.NewMenu(items))
}

func (d *Desktop) checkDueReminders() {
	p := d.svc.GetPreferences()
	if !p.NotificationsEnable {
		return
	}
	now := time.Now()
	// Deliver reminders at or after 09:00 local time for cards/orders due today or within leadDays.
	if now.Hour() < 9 {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	snap, _, err := d.source.ActiveSnapshot(ctx)
	if err != nil {
		// In remote mode, never fall back to local DB or emit stale local notifications.
		return
	}
	dayStamp := now.Format("2006-01-02")
	d.mu.Lock()
	if d.notifiedDay != dayStamp {
		d.notifiedDay = dayStamp
		d.notifiedKeys = map[string]bool{}
	}
	d.mu.Unlock()

	for _, item := range collectDueNotifications(snap, d.source.SourceKey(), p.ReminderLeadDays, now) {
		d.mu.Lock()
		if d.notifiedKeys == nil {
			d.notifiedKeys = map[string]bool{}
		}
		already := d.notifiedKeys[item.Key]
		if !already {
			d.notifiedKeys[item.Key] = true
		}
		d.mu.Unlock()
		if already {
			continue
		}
		n := mygo.NewNotification(mygo.NotificationOptions{
			ID:    item.ID,
			Title: item.Title,
			Body:  item.Body,
		})
		n.Show()
	}
}

func runHTTPServer(args []string) {
	fsFlags := flag.NewFlagSet("serve", flag.ExitOnError)
	addr := fsFlags.String("addr", "127.0.0.1:8787", "HTTP listen address")
	dbPath := fsFlags.String("db", "", "SQLite database path")
	webDir := fsFlags.String("web", "dist", "Static frontend directory (optional)")
	token := fsFlags.String("token", os.Getenv("CADENCE_API_TOKEN"), "Bearer token required for API requests (env: CADENCE_API_TOKEN)")
	corsOrigins := fsFlags.String("cors-origins", os.Getenv("CADENCE_CORS_ORIGINS"), "Comma-separated allowed CORS origins (env: CADENCE_CORS_ORIGINS)")
	allowInsecure := fsFlags.Bool("allow-insecure-no-auth", false, "Allow binding non-loopback address without --token")
	_ = fsFlags.Parse(args)

	if !api.IsLoopbackListenAddr(*addr) && strings.TrimSpace(*token) == "" && !*allowInsecure {
		log.Fatalf("refusing to listen on non-loopback address %q without --token (set CADENCE_API_TOKEN or pass --allow-insecure-no-auth)", *addr)
	}

	db, err := store.Open(*dbPath)
	if err != nil {
		log.Fatalf("open db: %v", err)
	}
	defer db.Close()
	prefStore, err := prefs.Open("")
	if err != nil {
		log.Fatalf("open prefs: %v", err)
	}
	svc := service.New(db, prefStore)
	var webFS fs.FS
	if _, err := os.Stat(filepath.Join(*webDir, "index.html")); err == nil {
		webFS = os.DirFS(*webDir)
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	srv := api.NewServerWithOptions(svc, webFS, api.ServerOptions{
		Token:          *token,
		AllowedOrigins: api.ParseOrigins(*corsOrigins),
	})
	srv.StartExternalWatcher(ctx)

	log.Printf("Cadence HTTP server listening on http://%s (db: %s, auth: %v)", *addr, db.Path(), strings.TrimSpace(*token) != "")
	if err := api.ListenAndServe(ctx, *addr, srv); err != nil {
		log.Fatal(err)
	}
}

func main() {
	if len(os.Args) > 1 {
		switch strings.ToLower(os.Args[1]) {
		case "cli":
			cli.RunOS(os.Args[2:])
			return
		case "mcp":
			ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
			defer stop()
			os.Exit(mcp.RunCLI(ctx, os.Args[2:], os.Stdin, os.Stdout, os.Stderr))
			return
		case "serve":
			runHTTPServer(os.Args[2:])
			return
		}
	}

	db, err := store.Open("")
	if err != nil {
		log.Fatalf("open db: %v", err)
	}
	defer db.Close()

	prefStore, err := prefs.Open("")
	if err != nil {
		log.Fatalf("open prefs: %v", err)
	}
	secretsSvc := mygo.Secrets.Service("com.jimmylau.Cadence")
	prefStore.SetSecretStore(mygoSecretStore{
		getFn:    secretsSvc.Get,
		setFn:    func(k string, v []byte) error { return secretsSvc.Set(k, v) },
		deleteFn: secretsSvc.Delete,
		notFound: mygo.ErrSecretNotFound,
	})

	svc := service.New(db, prefStore)
	source := NewDesktopDataSource(db, prefStore)
	desktop := &Desktop{
		svc:          svc,
		source:       source,
		updater:      NewDesktopUpdater(),
		notifiedKeys: map[string]bool{},
	}

	mygo.BindAs("Cadence", svc)
	mygo.BindAs("Desktop", desktop)

	mygo.App.WhenReady(func() {
		p := prefStore.Get()

		win := mygo.NewWindow(mygo.WindowOptions{
			Title:           "Cadence",
			Width:           1385,
			Height:          760,
			MinWidth:        1015,
			MinHeight:       540,
			TitleBarStyle:   mygo.TitleBarHidden,
			TitleBarHeight:  32,
			BackgroundColor: "light-dark(#f6f7f9, #1b1c20)",
			StateKey:        "cadence-main",
			URL:             "/",
		})
		desktop.mu.Lock()
		desktop.mainWin = win
		desktop.mu.Unlock()

		// Native application menu
		menu := mygo.NewMenu([]*mygo.MenuItem{
			{Role: mygo.RoleAppMenu},
			{Label: "文件", Submenu: []*mygo.MenuItem{
				{Label: "快速新建卡片", Accelerator: "CmdOrCtrl+Shift+Alt+N", Click: func(*mygo.MenuItem, *mygo.Window) {
					desktop.focusAndQuickCapture()
				}},
				mygo.Separator(),
				{Label: "设置…", Accelerator: "CmdOrCtrl+,", Click: func(*mygo.MenuItem, *mygo.Window) {
					_ = OpenSettingsEvent.Emit(win, "general")
				}},
				mygo.Separator(),
				{Role: mygo.RoleClose},
			}},
			{Role: mygo.RoleEditMenu},
			{Label: "视图", Submenu: []*mygo.MenuItem{
				{Role: mygo.RoleToggleDevTools},
				{Role: mygo.RoleToggleFullScreen},
			}},
			{Role: mygo.RoleWindowMenu},
		})
		mygo.App.SetMenu(menu)

		desktop.configureHotkey(p.GlobalHotkeyEnabled)
		desktop.configureTray(p.ShowMenuBarExtra)
		desktop.refreshTrayMenu()
		desktop.checkDueReminders()

		// React to internal local writes (ignore when desktop is connected to remote server)
		service.OnChange(svc, func() {
			if desktop.source.IsRemote() {
				return
			}
			ver, _ := db.DataVersion()
			_ = DataChanged.Emit(win, ver)
			desktop.refreshTrayMenu()
		})

		// Watch active data source (local SQLite every 1s, remote server every 10s) & due reminders every 60s
		go func() {
			lastSourceKey := desktop.source.SourceKey()
			lastVer, _, _ := desktop.source.ActiveDataVersion(nil)
			lastDay := time.Now().Format("2006-01-02")
			ticker := time.NewTicker(time.Second)
			defer ticker.Stop()
			tickCount := 0
			for range ticker.C {
				tickCount++
				curKey := desktop.source.SourceKey()
				isRemote := desktop.source.IsRemote()
				day := time.Now().Format("2006-01-02")
				if curKey != lastSourceKey {
					lastSourceKey = curKey
					lastVer, _, _ = desktop.source.ActiveDataVersion(nil)
					lastDay = day
					desktop.refreshTrayMenu()
					continue
				}
				if isRemote && tickCount%10 != 0 && day == lastDay {
					if tickCount%60 == 0 {
						desktop.checkDueReminders()
					}
					continue
				}
				ver, _, err := desktop.source.ActiveDataVersion(nil)
				if err == nil && (ver != lastVer || day != lastDay) {
					lastVer = ver
					lastDay = day
					if !isRemote {
						_ = DataChanged.Emit(win, ver)
					}
					desktop.refreshTrayMenu()
				}
				if tickCount%60 == 0 {
					desktop.checkDueReminders()
				}
			}
		}()

		mygo.App.OnActivate(func(hasVisible bool) {
			if !hasVisible {
				win.Show()
				win.Focus()
			}
		})
		mygo.App.OnDidBecomeActive(func() {
			if desktop.source.IsRemote() {
				go desktop.refreshTrayMenu()
				return
			}
			if ver, err := db.DataVersion(); err == nil {
				_ = DataChanged.Emit(win, ver)
			}
		})
	})

	if err := mygo.App.Run(); err != nil {
		log.Fatal(err)
	}
}
