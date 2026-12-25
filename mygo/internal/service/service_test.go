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

func TestProduceBatchRollbackRetryAndIdempotency(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "produce.sqlite")
	db, err := store.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	ps, err := prefs.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	svc := service.New(db, ps)
	req := service.ProduceBatchRequest{RequestID: "batch"}
	for _, po := range []string{"A", "B"} {
		o := domain.NewProductionOrder(po)
		it := domain.NewOrderItem()
		it.Code, it.Ordered = "SKU", 100
		o.Items = []domain.OrderItem{it}
		if err := db.SaveOrder(o, true, false); err != nil {
			t.Fatal(err)
		}
		req.Entries = append(req.Entries, store.ProductionEntry{OrderID: o.ID, Quantities: map[string]float64{it.ID: 10}})
	}
	valid := req.Entries[1].Quantities
	req.Entries[1].Quantities = map[string]float64{"missing": 1}
	if _, err := svc.ProduceBatch(req); err == nil {
		t.Fatal("accepted missing item")
	}
	snap, err := db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	for _, o := range snap.Orders {
		if o.Produced() != 0 || len(o.Items[0].Logs) != 0 {
			t.Fatal("partial batch committed")
		}
	}
	req.Entries[1].Quantities = valid
	if _, err := svc.ProduceBatch(req); err != nil {
		t.Fatal(err)
	}
	other, err := store.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer other.Close()
	snap, err = service.New(other, ps).ProduceBatch(req)
	if err != nil {
		t.Fatal(err)
	}
	for _, o := range snap.Orders {
		if o.Produced() != 10 || len(o.Items[0].Logs) != 1 {
			t.Fatal("batch applied twice")
		}
	}
	single := service.ProduceRequest{RequestID: "single", OrderID: req.Entries[0].OrderID, Quantities: req.Entries[0].Quantities}
	for i := 0; i < 2; i++ {
		snap, err = svc.Produce(single)
		if err != nil {
			t.Fatal(err)
		}
		if snap.Orders[0].Produced()+snap.Orders[1].Produced() != 30 {
			t.Fatal("single request counted twice")
		}
	}
	single.RequestID = req.RequestID
	if _, err := svc.Produce(single); err == nil {
		t.Fatal("request ID reused with different payload")
	}
}
