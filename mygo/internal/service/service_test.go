package service_test

import (
	"path/filepath"
	"testing"

	"cadence/internal/domain"
	"cadence/internal/prefs"
	"cadence/internal/service"
	"cadence/internal/store"
)

func TestCommitImportedOrdersIsAtomic(t *testing.T) {
	dir := t.TempDir()
	db, err := store.Open(filepath.Join(dir, "svc.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ps, err := prefs.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	svc := service.New(db, ps)

	it := domain.NewOrderItem()
	it.Model = "PX6"
	it.Ordered = 50
	okOrder := domain.NewProductionOrder("PO-FIRST")
	okOrder.Items = []domain.OrderItem{it}

	badOrder := domain.NewProductionOrder("PO-EMPTY")

	if _, err := svc.CommitImportedOrders(service.CommitImportedOrdersRequest{
		Entries: []service.CommitOrderEntry{
			{Draft: okOrder, Mode: store.ImportModeCreate},
			{Draft: badOrder, Mode: store.ImportModeCreate},
		},
		Generate: true,
	}); err == nil {
		t.Fatalf("expected error on invalid second entry")
	}

	snapRes, err := svc.GetSnapshot()
	if err != nil {
		t.Fatal(err)
	}
	if len(snapRes.Snapshot.Orders) != 0 {
		t.Fatalf("expected 0 orders after rollback, got %d", len(snapRes.Snapshot.Orders))
	}
	if len(snapRes.Snapshot.Cards) != 0 {
		t.Fatalf("expected 0 generated cards after rollback, got %d", len(snapRes.Snapshot.Cards))
	}
}
