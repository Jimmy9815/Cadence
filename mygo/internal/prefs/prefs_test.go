package prefs

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

type memSecretStore struct {
	data        map[string]string
	unsupported bool
}

func (m *memSecretStore) Get(key string) (string, error) {
	if m.unsupported {
		return "", errors.ErrUnsupported
	}
	v, ok := m.data[key]
	if !ok {
		return "", ErrSecretNotFound
	}
	return v, nil
}

func (m *memSecretStore) Set(key, value string) error {
	if m.unsupported {
		return errors.ErrUnsupported
	}
	if m.data == nil {
		m.data = map[string]string{}
	}
	m.data[key] = value
	return nil
}

func (m *memSecretStore) Delete(key string) error {
	if m.unsupported {
		return errors.ErrUnsupported
	}
	delete(m.data, key)
	return nil
}

func TestPreferencesDefaultAndNormalizeHomeSection(t *testing.T) {
	p := Default()
	if p.DefaultSection != "home" {
		t.Fatalf("expected defaultSection 'home', got %q", p.DefaultSection)
	}

	for _, valid := range []string{"home", "boards", "orders"} {
		cp := Default()
		cp.DefaultSection = valid
		cp.Normalize()
		if cp.DefaultSection != valid {
			t.Fatalf("expected valid defaultSection %q to be preserved, got %q", valid, cp.DefaultSection)
		}
	}

	invalid := Default()
	invalid.DefaultSection = "unknown"
	invalid.Normalize()
	if invalid.DefaultSection != "home" {
		t.Fatalf("expected invalid defaultSection to fallback to 'home', got %q", invalid.DefaultSection)
	}
}

func TestPreferencesStorePersistsDefaultSection(t *testing.T) {
	dir := t.TempDir()
	st, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	if got := st.Get().DefaultSection; got != "home" {
		t.Fatalf("expected initial store defaultSection 'home', got %q", got)
	}

	next := st.Get()
	next.DefaultSection = "orders"
	saved, err := st.Save(next)
	if err != nil {
		t.Fatal(err)
	}
	if saved.DefaultSection != "orders" {
		t.Fatalf("expected saved defaultSection 'orders', got %q", saved.DefaultSection)
	}

	reopened, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	if got := reopened.Get().DefaultSection; got != "orders" {
		t.Fatalf("expected persisted defaultSection 'orders', got %q", got)
	}
}

func TestSecretStoreMigrationAndFallback(t *testing.T) {
	dir := t.TempDir()
	// Pre-populate legacy plaintext file.
	legacyPath := filepath.Join(dir, "deepseek_key.secret")
	if err := os.WriteFile(legacyPath, []byte("sk-legacy-123456"), 0o600); err != nil {
		t.Fatal(err)
	}

	st, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	sec := &memSecretStore{data: map[string]string{}}
	st.SetSecretStore(sec)

	// Reading must migrate legacy key into secret store and delete plaintext file.
	if got := st.ReadCustomKey(); got != "sk-legacy-123456" {
		t.Fatalf("expected migrated key, got %q", got)
	}
	if sec.data[SecretKeyDeepSeek] != "sk-legacy-123456" {
		t.Fatalf("expected secret store to receive migrated key, got %+v", sec.data)
	}
	if _, err := os.Stat(legacyPath); !os.IsNotExist(err) {
		t.Fatalf("expected legacy plaintext file to be removed after migration, err=%v", err)
	}

	// Remote token roundtrip through secret store (no plaintext file written).
	if err := st.SaveRemoteToken("tok-abc-999"); err != nil {
		t.Fatal(err)
	}
	if got := st.ReadRemoteToken(); got != "tok-abc-999" {
		t.Fatalf("expected remote token from secret store, got %q", got)
	}
	if _, err := os.Stat(filepath.Join(dir, "remote_token.secret")); !os.IsNotExist(err) {
		t.Fatalf("expected no plaintext remote token file when secret store succeeds")
	}
	if err := st.SaveRemoteToken(""); err != nil {
		t.Fatal(err)
	}
	if got := st.ReadRemoteToken(); got != "" {
		t.Fatalf("expected empty remote token after delete, got %q", got)
	}

	// Unsupported secret store falls back to 0600 file cleanly.
	st.SetSecretStore(&memSecretStore{unsupported: true})
	if err := st.SaveRemoteToken("tok-fallback"); err != nil {
		t.Fatal(err)
	}
	if got := st.ReadRemoteToken(); got != "tok-fallback" {
		t.Fatalf("expected fallback token, got %q", got)
	}
}
