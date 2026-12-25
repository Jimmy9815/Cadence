package store_test

import (
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"cadence/internal/domain"
	"cadence/internal/store"
)

func openTempDB(t *testing.T) (*store.DB, string) {
	t.Helper()
	p := filepath.Join(t.TempDir(), "test.sqlite")
	db, err := store.Open(p)
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })
	return db, p
}

func TestSeedReopenAndCardLifecycle(t *testing.T) {
	db, path := openTempDB(t)
	snap, err := db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	if len(snap.Boards) != 2 || snap.Boards[0].Name != "主看板" || snap.Boards[1].Name != "量产看板" {
		t.Fatalf("unexpected seed boards: %+v", snap.Boards)
	}
	if len(snap.Stages) != 8 {
		t.Fatalf("expected 8 seed stages, got %d", len(snap.Stages))
	}

	stage := snap.Stages[0]
	card := domain.NewCard(stage.BoardID, stage.ID, "样品 'A'")
	card.Client = "客户"
	card.Brand = "Kempa"
	card.Notes = "第一行\n第二行"
	card.Tags = []string{"金属", "蓝色"}
	card.Priority = domain.PriorityUrgent
	due := time.Unix(1800000000, 0).UTC()
	card.Due = &due
	card.Items = []domain.CheckItem{domain.NewCheckItem("确认", false)}
	if err := db.SaveCard(card); err != nil {
		t.Fatal(err)
	}

	db2, err := store.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db2.Close()
	snap2, err := db2.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	if len(snap2.Cards) != 1 {
		t.Fatalf("expected 1 card, got %d", len(snap2.Cards))
	}
	got := snap2.Cards[0]
	if got.ID != card.ID || got.Client != "客户" || got.Brand != "Kempa" || got.Priority != domain.PriorityUrgent {
		t.Fatalf("unexpected card: %+v", got)
	}
	if len(got.Items) != 1 || got.Items[0].Title != "确认" {
		t.Fatalf("unexpected items: %+v", got.Items)
	}
}

func TestStageRemovalProtectionAndAutoArchiveCount(t *testing.T) {
	db, _ := openTempDB(t)
	snap, _ := db.Snapshot()
	stage := snap.Stages[0]

	card := domain.NewCard(stage.BoardID, stage.ID, "A")
	if err := db.SaveCard(card); err != nil {
		t.Fatal(err)
	}
	if err := db.RemoveStage(stage); err == nil || !strings.Contains(err.Error(), "1 单进行中") {
		t.Fatalf("expected active count error, got: %v", err)
	}
	arch := domain.NewCard(stage.BoardID, stage.ID, "B")
	arch.Archived = true
	if err := db.SaveCard(arch); err != nil {
		t.Fatal(err)
	}
	if err := db.RemoveStage(stage); err == nil || !strings.Contains(err.Error(), "1 单进行中及 1 单归档") {
		t.Fatalf("expected mixed count error, got: %v", err)
	}

	// Done stage protection
	doneStage := snap.Stages[3]
	if err := db.RemoveStage(doneStage); err == nil || !strings.Contains(err.Error(), "至少保留一个完成阶段") {
		t.Fatalf("expected done stage protection, got: %v", err)
	}
}

func TestProductionOrderProduceShipUndoAndCompleteCards(t *testing.T) {
	db, _ := openTempDB(t)
	a := domain.NewOrderItem()
	a.Code = "FX1-A"
	a.Ordered = 200
	b := domain.NewOrderItem()
	b.Code = "FX1-B"
	b.Ordered = 80
	order := domain.NewProductionOrder("PO-100")
	order.Client = "甲"
	order.Items = []domain.OrderItem{a, b}

	if err := db.SaveOrder(order, true, true); err != nil {
		t.Fatal(err)
	}
	// Overflow must roll back atomically
	if err := db.Produce(order.ID, map[string]float64{a.ID: 10, b.ID: 81}); err == nil {
		t.Fatalf("expected overflow error")
	}
	snap, _ := db.Snapshot()
	if snap.Orders[0].Produced() != 0 {
		t.Fatalf("expected rollback to 0, got %v", snap.Orders[0].Produced())
	}
	if len(snap.Orders[0].Links) != 1 {
		t.Fatalf("expected generated production card link")
	}

	// Produce & undo
	if err := db.Produce(order.ID, map[string]float64{a.ID: 120, b.ID: 80}); err != nil {
		t.Fatal(err)
	}
	if err := db.Produce(order.ID, map[string]float64{a.ID: 25}); err != nil {
		t.Fatal(err)
	}
	snap, _ = db.Snapshot()
	if snap.Orders[0].Produced() != 225 {
		t.Fatalf("expected 225, got %v", snap.Orders[0].Produced())
	}
	latestLog := snap.Orders[0].Items[0].Logs[0]
	if err := db.UndoProduction(latestLog.ID); err != nil {
		t.Fatal(err)
	}
	snap, _ = db.Snapshot()
	if snap.Orders[0].Items[0].Produced != 120 {
		t.Fatalf("expected 120 after undo, got %v", snap.Orders[0].Items[0].Produced)
	}

	// Ship stock & complete linked cards
	if err := db.ShipStock(snap.Orders[0], a.ID); err != nil {
		t.Fatal(err)
	}
	if err := db.Produce(order.ID, map[string]float64{a.ID: 80}); err != nil {
		t.Fatal(err)
	}
	snap, _ = db.Snapshot()
	if err := db.ShipStock(snap.Orders[0], a.ID); err != nil {
		t.Fatal(err)
	}
	snap, _ = db.Snapshot()
	if err := db.ShipStock(snap.Orders[0], b.ID); err != nil {
		t.Fatal(err)
	}
	snap, _ = db.Snapshot()
	if !snap.Orders[0].IsFullyShipped() || snap.Orders[0].CompletedAt == nil {
		t.Fatalf("expected fully shipped and completed")
	}

	moved, err := db.CompleteLinkedCards(order.ID)
	if err != nil {
		t.Fatal(err)
	}
	if moved != 1 {
		t.Fatalf("expected 1 linked card moved to done, got %d", moved)
	}
}

func TestLegacySwiftBackupDecodeAndRestore(t *testing.T) {
	db, _ := openTempDB(t)
	snap, _ := db.Snapshot()
	raw, err := json.Marshal(snap)
	if err != nil {
		t.Fatal(err)
	}
	decoded, err := domain.DecodeBackupJSON(raw)
	if err != nil {
		t.Fatal(err)
	}
	if err := db.Restore(decoded, true); err != nil {
		t.Fatalf("restore failed: %v", err)
	}

	// Also verify Swift Apple Reference Date numeric timestamps decode cleanly
	swiftJSON := `{
		"boards": [{"id":"B1","name":"主看板","order":0,"created":790000000,"archiveDays":30,"kind":"sample"}],
		"defaultBoardID":"B1",
		"stages": [{"id":"S1","boardID":"B1","name":"已完成","order":0,"done":true}],
		"cards": [{"id":"C1","boardID":"B1","stageID":"S1","title":"旧备份卡片","client":"甲","brand":"","priority":"medium","tags":[],"notes":"","archived":false,"order":0,"created":790000000,"updated":790000001,"items":[],"files":[],"linkedSampleCardIDs":[]}]
	}`
	legacySnap, err := domain.DecodeBackupJSON([]byte(swiftJSON))
	if err != nil {
		t.Fatalf("legacy swift backup decode failed: %v", err)
	}
	if err := db.Restore(legacySnap, false); err != nil {
		t.Fatalf("legacy swift restore failed: %v", err)
	}
	after, _ := db.Snapshot()
	if len(after.Cards) != 1 || after.Cards[0].Title != "旧备份卡片" {
		t.Fatalf("unexpected restored cards: %+v", after.Cards)
	}

	// ISO-8601 backup with legacy linkedSampleCardIDs and omitted archiveDays/kind must still normalize cleanly.
	hybridJSON := `{
		"boards": [{"id":"B1","name":"主看板","order":0,"created":"2026-01-01T00:00:00Z"}],
		"defaultBoardID":"B1",
		"stages": [{"id":"S1","boardID":"B1","name":"已完成","order":0,"done":true}],
		"cards": [
			{"id":"C1","boardID":"B1","stageID":"S1","title":"卡片1","client":"","brand":"","priority":"medium","tags":[],"notes":"","archived":false,"order":0,"created":"2026-01-01T00:00:00Z","updated":"2026-01-01T00:00:00Z","items":[],"files":[],"linkedSampleCardIDs":["C2"]},
			{"id":"C2","boardID":"B1","stageID":"S1","title":"卡片2","client":"","brand":"","priority":"medium","tags":[],"notes":"","archived":false,"order":1,"created":"2026-01-01T00:00:00Z","updated":"2026-01-01T00:00:00Z","items":[],"files":[]}
		]
	}`
	hybridSnap, err := domain.DecodeBackupJSON([]byte(hybridJSON))
	if err != nil {
		t.Fatalf("hybrid backup decode failed: %v", err)
	}
	if hybridSnap.Boards[0].ArchiveDays != 7 || hybridSnap.Boards[0].Kind != domain.BoardKindSample {
		t.Fatalf("expected legacy defaults archiveDays=7 kind=sample, got %+v", hybridSnap.Boards[0])
	}
	if len(hybridSnap.Cards[0].LinkedCardIDs) != 1 || hybridSnap.Cards[0].LinkedCardIDs[0] != "C2" {
		t.Fatalf("expected linkedSampleCardIDs migrated to LinkedCardIDs, got %+v", hybridSnap.Cards[0].LinkedCardIDs)
	}
	if err := db.Restore(hybridSnap, false); err != nil {
		t.Fatalf("hybrid backup restore failed: %v", err)
	}
}

func TestImportOrdersAtomicRollbackAndBlankNameValidation(t *testing.T) {
	db, _ := openTempDB(t)
	snap, _ := db.Snapshot()
	if err := db.RenameBoard(snap.Boards[0].ID, "   "); err == nil {
		t.Fatalf("expected blank board rename error")
	}
	if err := db.RenameBoard("non-existent-board", "新名称"); err == nil {
		t.Fatalf("expected missing board rename error")
	}
	if err := db.SaveStage(domain.NewStage(snap.Boards[0].ID, "  ", 99, false)); err == nil {
		t.Fatalf("expected blank stage name error")
	}

	validItem := domain.NewOrderItem()
	validItem.Model = "FX1"
	validItem.Ordered = 100
	order1 := domain.NewProductionOrder("PO-OK")
	order1.Items = []domain.OrderItem{validItem}

	badOrder := domain.NewProductionOrder("PO-BAD")
	// Empty items triggers validation error on entry 2

	if _, err := db.ImportOrders([]store.OrderImportEntry{
		{Draft: order1, Mode: store.ImportModeCreate},
		{Draft: badOrder, Mode: store.ImportModeCreate},
	}, false); err == nil {
		t.Fatalf("expected second entry failure")
	}

	after, err := db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	if len(after.Orders) != 0 {
		t.Fatalf("expected atomic rollback leaving 0 orders, got %d", len(after.Orders))
	}
}

func TestDeleteUnarchivedOrderAndOrderNameBytes(t *testing.T) {
	if !domain.AllowsOrderName("  12345678901234567890  ") {
		t.Fatalf("expected trimmed 20-byte ASCII order name to be allowed")
	}
	if domain.AllowsOrderName("123456789012345678901") {
		t.Fatalf("expected 21-byte ASCII order name to be rejected")
	}

	db, _ := openTempDB(t)
	item := domain.NewOrderItem()
	item.Model = "FX1"
	item.Ordered = 10
	ord := domain.NewProductionOrder("PO-ACTIVE")
	ord.Items = []domain.OrderItem{item}
	if err := db.SaveOrder(ord, true, false); err != nil {
		t.Fatal(err)
	}
	snap, err := db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	saved := snap.Orders[0]
	if err := db.DeleteOrder(saved); err == nil || err.Error() != "请先归档订单后再删除。" {
		t.Fatalf("expected unarchived delete error, got %v", err)
	}
	snap2, err := db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	if len(snap2.Orders) != 1 {
		t.Fatalf("expected unarchived order to remain, got %d", len(snap2.Orders))
	}
	saved.Archived = true
	if err := db.SaveOrder(saved, false, false); err != nil {
		t.Fatal(err)
	}
	snap3, err := db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	if err := db.DeleteOrder(snap3.Orders[0]); err != nil {
		t.Fatalf("expected archived order delete to succeed, got %v", err)
	}
}

func TestImportRequiresTargetAndPreservesProductionByExactMatch(t *testing.T) {
	db, _ := openTempDB(t)
	item := domain.NewOrderItem()
	item.Model, item.Code, item.Size, item.Spec, item.Unit, item.Ordered = "M", "SKU", "40", "蓝", "双", 100
	order := domain.NewProductionOrder("PO")
	order.Items = []domain.OrderItem{item}
	for _, mode := range []store.OrderImportMode{store.ImportModeReplace, store.ImportModeAppend} {
		if _, err := db.ImportOrder(order, nil, mode, nil, false); err == nil {
			t.Fatalf("missing target accepted for %s", mode)
		}
	}
	if err := db.SaveOrder(order, true, false); err != nil {
		t.Fatal(err)
	}
	if err := db.Produce(order.ID, map[string]float64{item.ID: 5}); err != nil {
		t.Fatal(err)
	}
	snap, err := db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	old := snap.Orders[0]
	draft := domain.NewProductionOrder("PO")
	item.ID = domain.NewID()
	item.Size = "41"
	draft.Items = []domain.OrderItem{item}
	if _, err := db.ImportOrder(draft, &old, store.ImportModeReplace, nil, false); err == nil {
		t.Fatal("moved production to another size")
	}
	draft.Items[0].Size = "40"
	draft.Items[0].Ordered = 150
	if _, err := db.ImportOrder(draft, &old, store.ImportModeReplace, nil, false); err != nil {
		t.Fatal(err)
	}
	snap, err = db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	got := snap.Orders[0].Items[0]
	if got.ID != old.Items[0].ID || got.Produced != 5 || got.Ordered != 150 || len(got.Logs) != 1 {
		t.Fatalf("lost production: %+v", got)
	}
}

func TestLibraryRemovalInvalidatesDraft(t *testing.T) {
	db, _ := openTempDB(t)
	snap, err := db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	stage := snap.Stages[0]
	c := domain.NewCard(stage.BoardID, stage.ID, "卡片")
	c.Client, c.Brand, c.Tags = "甲", "甲", []string{"甲"}
	if err := db.SaveCardAt(c, time.Now().Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	for _, remove := range []func(string) error{db.RemoveTag, db.RemoveBrand, db.RemoveClient} {
		before, err := db.Snapshot()
		if err != nil {
			t.Fatal(err)
		}
		if err := remove("甲"); err != nil {
			t.Fatal(err)
		}
		after, err := db.Snapshot()
		if err != nil {
			t.Fatal(err)
		}
		if !after.Cards[0].Updated.After(before.Cards[0].Updated) {
			t.Fatal("version did not advance")
		}
		if err := db.ApplyCardDraft(before.Cards[0], false, false); err == nil {
			t.Fatal("stale draft accepted")
		}
	}
}

func TestStageReorderPersists(t *testing.T) {
	db, _ := openTempDB(t)
	before, err := db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	first, second := before.Stages[0], before.Stages[1]
	first.Order, second.Order = second.Order, first.Order
	for _, stage := range []domain.Stage{second, first} {
		if err := db.SaveStage(stage); err != nil {
			t.Fatal(err)
		}
	}
	after, err := db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	for i, want := range []domain.Stage{second, first} {
		if got := after.Stages[i]; got.ID != want.ID || got.Order != want.Order {
			t.Fatalf("stage %d: got %+v, want %+v", i, got, want)
		}
	}
}

func TestStageDoneToggleAndLastDoneProtection(t *testing.T) {
	db, _ := openTempDB(t)
	snap, err := db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	first, last := snap.Stages[0], snap.Stages[3]
	last.Done = false
	if err := db.SaveStage(last); err == nil || err.Error() != "请至少保留一个完成阶段。" {
		t.Fatalf("last done: %v", err)
	}
	first.Done = true
	if err := db.SaveStage(first); err != nil {
		t.Fatal(err)
	}
	if err := db.SaveStage(last); err != nil {
		t.Fatal(err)
	}
	snap, err = db.Snapshot()
	if err != nil {
		t.Fatal(err)
	}
	if !snap.Stages[0].Done || snap.Stages[3].Done {
		t.Fatal("done flags not persisted")
	}
}

func TestOrderQuantityLimit(t *testing.T) {
	item := domain.NewOrderItem()
	item.Code = "SKU"
	item.Ordered = domain.MaxOrderQty
	if err := item.Validate(); err != nil {
		t.Fatal(err)
	}
	item.Ordered++
	if err := item.Validate(); err == nil || !strings.Contains(err.Error(), "10 亿") {
		t.Fatalf("quantity limit: %v", err)
	}
}
