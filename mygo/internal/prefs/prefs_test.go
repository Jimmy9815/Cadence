package prefs

import "testing"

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
