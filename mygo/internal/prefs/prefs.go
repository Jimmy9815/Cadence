package prefs

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

const (
	DefaultDeepSeekURL   = "https://api.deepseek.com"
	DefaultDeepSeekModel = "deepseek-chat"

	SecretKeyDeepSeek    = "deepseek-api-key"
	SecretKeyRemoteToken = "remote-server-token"
)

// ErrSecretNotFound indicates no secret is stored under the requested key.
var ErrSecretNotFound = errors.New("secret not found")

// SecretStore abstracts OS credential storage (e.g. macOS Keychain, Windows Credential Manager)
// while keeping internal/prefs decoupled from GUI runtime packages.
type SecretStore interface {
	Get(key string) (string, error)
	Set(key, value string) error
	Delete(key string) error
}

var (
	LeadOptions     = []int{0, 1, 3, 7}
	UpcomingOptions = []int{3, 7, 14}
)

type Preferences struct {
	AIImportEnabled     bool              `json:"aiImportEnabled"`
	DeepSeekBaseURL     string            `json:"deepSeekBaseURL"`
	DeepSeekModel       string            `json:"deepSeekModel"`
	Appearance          string            `json:"appearance"`     // system | light | dark
	DefaultSection      string            `json:"defaultSection"` // home | boards | orders
	GlobalHotkeyEnabled bool              `json:"globalHotkeyEnabled"`
	ShowMenuBarExtra    bool              `json:"showMenuBarExtra"`
	NotificationsEnable bool              `json:"notificationsEnabled"`
	ReminderLeadDays    int               `json:"reminderLeadDays"`
	MenuBarUpcomingDays int               `json:"menuBarUpcomingDays"`
	SidebarVisible      bool              `json:"sidebarVisible"`
	StageSorts          map[string]string `json:"stageSorts"`
	ServerURL           string            `json:"serverURL"` // optional remote server URL for online mode
}

func Default() Preferences {
	return Preferences{
		AIImportEnabled:     true,
		DeepSeekBaseURL:     DefaultDeepSeekURL,
		DeepSeekModel:       DefaultDeepSeekModel,
		Appearance:          "system",
		DefaultSection:      "home",
		GlobalHotkeyEnabled: true,
		ShowMenuBarExtra:    true,
		NotificationsEnable: true,
		ReminderLeadDays:    0,
		MenuBarUpcomingDays: 7,
		SidebarVisible:      true,
		StageSorts:          map[string]string{},
		ServerURL:           "",
	}
}

func (p *Preferences) Normalize() {
	if strings.TrimSpace(p.DeepSeekBaseURL) == "" {
		p.DeepSeekBaseURL = DefaultDeepSeekURL
	}
	if strings.TrimSpace(p.DeepSeekModel) == "" {
		p.DeepSeekModel = DefaultDeepSeekModel
	}
	switch p.Appearance {
	case "system", "light", "dark":
	default:
		p.Appearance = "system"
	}
	switch p.DefaultSection {
	case "home", "products", "boards", "orders":
	default:
		p.DefaultSection = "home"
	}
	if !containsInt(LeadOptions, p.ReminderLeadDays) {
		p.ReminderLeadDays = 0
	}
	if !containsInt(UpcomingOptions, p.MenuBarUpcomingDays) {
		p.MenuBarUpcomingDays = 7
	}
	if p.StageSorts == nil {
		p.StageSorts = map[string]string{}
	}
}

func containsInt(list []int, v int) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

type Store struct {
	mu          sync.Mutex
	path        string
	keyPath     string
	tokenPath   string
	secretStore SecretStore
	prefs       Preferences
}

func DefaultConfigDir() (string, error) {
	if env := strings.TrimSpace(os.Getenv("CADENCE_CONFIG_DIR")); env != "" {
		return env, nil
	}
	if runtime.GOOS == "darwin" {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(home, "Library", "Application Support", "Cadence"), nil
	}
	dir, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "Cadence"), nil
}

func Open(dir string) (*Store, error) {
	if dir == "" {
		var err error
		dir, err = DefaultConfigDir()
		if err != nil {
			return nil, err
		}
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	s := &Store{
		path:      filepath.Join(dir, "preferences.json"),
		keyPath:   filepath.Join(dir, "deepseek_key.secret"),
		tokenPath: filepath.Join(dir, "remote_token.secret"),
		prefs:     Default(),
	}
	if raw, err := os.ReadFile(s.path); err == nil {
		var loaded Preferences
		if json.Unmarshal(raw, &loaded) == nil {
			loaded.Normalize()
			s.prefs = loaded
		}
	}
	return s, nil
}

func (s *Store) Get() Preferences {
	s.mu.Lock()
	defer s.mu.Unlock()
	cp := s.prefs
	cp.StageSorts = make(map[string]string, len(s.prefs.StageSorts))
	for k, v := range s.prefs.StageSorts {
		cp.StageSorts[k] = v
	}
	return cp
}

func (s *Store) Save(p Preferences) (Preferences, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	p.Normalize()
	data, err := json.MarshalIndent(p, "", "  ")
	if err != nil {
		return s.prefs, err
	}
	tmp := s.path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return s.prefs, err
	}
	if err := os.Rename(tmp, s.path); err != nil {
		_ = os.Remove(tmp)
		return s.prefs, err
	}
	s.prefs = p
	return s.GetLocked(), nil
}

func (s *Store) GetLocked() Preferences {
	cp := s.prefs
	cp.StageSorts = make(map[string]string, len(s.prefs.StageSorts))
	for k, v := range s.prefs.StageSorts {
		cp.StageSorts[k] = v
	}
	return cp
}

// Custom DeepSeek key persistence (stored in local 0600 file; also compatible with ~/.config/codexquota/deepseek.json and DEEPSEEK_API_KEY).

type KeySource string

const (
	KeySourceCustom      KeySource = "custom"
	KeySourceLocalFile   KeySource = "localFile"
	KeySourceEnvironment KeySource = "environment"
	KeySourceNone        KeySource = "none"
)

type ResolvedKey struct {
	Value  string    `json:"-"`
	Source KeySource `json:"source"`
	Masked string    `json:"masked"`
	Status string    `json:"status"`
}

func MaskKey(key string) string {
	k := strings.TrimSpace(key)
	if k == "" {
		return ""
	}
	if len(k) > 7 {
		return "sk-****" + k[len(k)-4:]
	}
	return "sk-****"
}

// SetSecretStore attaches an OS-backed credential store for API keys and remote tokens.
func (s *Store) SetSecretStore(ss SecretStore) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.secretStore = ss
}

// HasSecretStore reports whether an OS credential store is attached.
func (s *Store) HasSecretStore() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.secretStore != nil
}

func (s *Store) readSecretLocked(secretKey, fallbackPath string) string {
	if s.secretStore != nil {
		if val, err := s.secretStore.Get(secretKey); err == nil {
			if trimmed := strings.TrimSpace(val); trimmed != "" {
				return trimmed
			}
		}
	}
	b, err := os.ReadFile(fallbackPath)
	if err != nil {
		return ""
	}
	trimmed := strings.TrimSpace(string(b))
	if trimmed == "" {
		return ""
	}
	// Transparent one-time migration from legacy plaintext 0600 file into OS secret store.
	if s.secretStore != nil {
		if err := s.secretStore.Set(secretKey, trimmed); err == nil {
			_ = os.Remove(fallbackPath)
		}
	}
	return trimmed
}

func (s *Store) saveSecretLocked(secretKey, fallbackPath, value string) error {
	trimmed := strings.TrimSpace(value)
	if trimmed == "" {
		if s.secretStore != nil {
			err := s.secretStore.Delete(secretKey)
			if err != nil && !errors.Is(err, ErrSecretNotFound) && !errors.Is(err, errors.ErrUnsupported) {
				return err
			}
		}
		if err := os.Remove(fallbackPath); err != nil && !os.IsNotExist(err) {
			return err
		}
		return nil
	}
	if s.secretStore != nil {
		err := s.secretStore.Set(secretKey, trimmed)
		if err == nil {
			_ = os.Remove(fallbackPath)
			return nil
		}
		if !errors.Is(err, errors.ErrUnsupported) {
			return err
		}
	}
	return os.WriteFile(fallbackPath, []byte(trimmed), 0o600)
}

func (s *Store) ReadCustomKey() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.readSecretLocked(SecretKeyDeepSeek, s.keyPath)
}

func (s *Store) SaveCustomKey(key string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.saveSecretLocked(SecretKeyDeepSeek, s.keyPath, key)
}

func (s *Store) ReadRemoteToken() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.readSecretLocked(SecretKeyRemoteToken, s.tokenPath)
}

func (s *Store) SaveRemoteToken(token string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.saveSecretLocked(SecretKeyRemoteToken, s.tokenPath, token)
}

func ResolveDeepSeekKey(customKey, localFile string, env map[string]string) ResolvedKey {
	if k := strings.TrimSpace(customKey); k != "" {
		m := MaskKey(k)
		return ResolvedKey{Value: k, Source: KeySourceCustom, Masked: m, Status: "已使用自定义 Key · " + m}
	}
	if localFile == "" {
		if home, err := os.UserHomeDir(); err == nil {
			localFile = filepath.Join(home, ".config", "codexquota", "deepseek.json")
		}
	}
	if localFile != "" {
		if data, err := os.ReadFile(localFile); err == nil {
			var obj map[string]any
			if json.Unmarshal(data, &obj) == nil {
				for _, field := range []string{"apiKey", "api_key"} {
					if raw, ok := obj[field].(string); ok && strings.TrimSpace(raw) != "" {
						k := strings.TrimSpace(raw)
						m := MaskKey(k)
						return ResolvedKey{
							Value:  k,
							Source: KeySourceLocalFile,
							Masked: m,
							Status: "已复用本机配置 (~/.config/codexquota/deepseek.json) · " + m,
						}
					}
				}
			}
		}
	}
	var envKey string
	if env != nil {
		envKey = strings.TrimSpace(env["DEEPSEEK_API_KEY"])
	} else {
		envKey = strings.TrimSpace(os.Getenv("DEEPSEEK_API_KEY"))
	}
	if envKey != "" {
		m := MaskKey(envKey)
		return ResolvedKey{Value: envKey, Source: KeySourceEnvironment, Masked: m, Status: "已使用环境变量 DEEPSEEK_API_KEY · " + m}
	}
	return ResolvedKey{Source: KeySourceNone, Status: "未配置 API Key"}
}

func (s *Store) ResolveDeepSeekKey() ResolvedKey {
	return ResolveDeepSeekKey(s.ReadCustomKey(), "", nil)
}

type ReminderPlan struct {
	Date  time.Time
	Title string
}

func PlanReminder(due time.Time, leadDays int, now time.Time) *ReminderPlan {
	loc := now.Location()
	d := due.In(loc)
	morning := time.Date(d.Year(), d.Month(), d.Day(), 9, 0, 0, 0, loc)
	if !morning.After(now) {
		return nil
	}
	if leadDays > 0 {
		earlier := morning.AddDate(0, 0, -leadDays)
		if earlier.After(now) {
			return &ReminderPlan{Date: earlier, Title: fmt.Sprintf("订单还有 %d 天到期", leadDays)}
		}
	}
	return &ReminderPlan{Date: morning, Title: "订单今日到期"}
}
