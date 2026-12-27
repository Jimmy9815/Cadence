package store

import (
	"database/sql"
	"encoding/base64"
	"path/filepath"
	"testing"

	"cadence/internal/domain"
)

func openTestDBForProducts(t *testing.T) *DB {
	t.Helper()
	db, err := Open(filepath.Join(t.TempDir(), "cadence.sqlite"))
	if err != nil {
		t.Fatalf("Open failed: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })
	return db
}

func TestProductLibraryLifecycleAndLinkages(t *testing.T) {
	db := openTestDBForProducts(t)
	snap, err := db.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot: %v", err)
	}
	if len(snap.Boards) == 0 || len(snap.Stages) == 0 {
		t.Fatalf("expected seeded default board and stages")
	}
	sampleBoardID := snap.Boards[0].ID
	sampleStageID := snap.Stages[0].ID

	// 1. Create Product Series (Link 3.0) with 2 colorways
	p := domain.NewProduct("Link 3.0")
	p.ModelPrefix = "LK3"
	p.Client = "NovaTech"
	p.Brand = "Link Audio"
	p.Category = "智能硬件外壳"
	p.Material = "6063 铝合金阳极"
	p.PackingInfo = "50 PCS/箱"
	vBlk := domain.NewProductVariant(p.ID, "曜石黑")
	vBlk.ColorHex = "#1f2937"
	vBlk.SKU = "LK3-BLK-01"
	vBlk.Status = domain.ProductStatusProduction
	vGld := domain.NewProductVariant(p.ID, "沙漠金")
	vGld.ColorHex = "#d4a373"
	vGld.SKU = "LK3-GLD-03"
	vGld.Status = domain.ProductStatusSampled
	p.Variants = []domain.ProductVariant{vBlk, vGld}

	saved, err := db.SaveProduct(p, true)
	if err != nil {
		t.Fatalf("SaveProduct: %v", err)
	}
	if len(saved.Variants) != 2 {
		t.Fatalf("expected 2 variants, got %d", len(saved.Variants))
	}

	// 2. Upload images to colorway & verify cover promotion on delete
	rawImg1 := []byte("fake-jpeg-bytes-1")
	rawImg2 := []byte("fake-jpeg-bytes-2")
	img1, err := db.UploadProductImage(domain.ProductImage{
		ProductID:    saved.ID,
		VariantID:    &saved.Variants[0].ID,
		FileName:     "black-front.jpg",
		MimeType:     "image/jpeg",
		Caption:      "曜石黑正面",
		ThumbDataURL: "data:image/jpeg;base64,thumb1",
	}, rawImg1)
	if err != nil {
		t.Fatalf("UploadProductImage 1: %v", err)
	}
	if !img1.IsCover {
		t.Fatalf("first image in scope must become cover")
	}
	img2, err := db.UploadProductImage(domain.ProductImage{
		ProductID:    saved.ID,
		VariantID:    &saved.Variants[0].ID,
		FileName:     "black-detail.jpg",
		MimeType:     "image/jpeg",
		Caption:      "曜石黑细节",
		ThumbDataURL: "data:image/jpeg;base64,thumb2",
	}, rawImg2)
	if err != nil {
		t.Fatalf("UploadProductImage 2: %v", err)
	}
	if img2.IsCover {
		t.Fatalf("second image should not override cover unless requested")
	}
	payload, err := db.GetProductImage(img1.ID)
	if err != nil {
		t.Fatalf("GetProductImage: %v", err)
	}
	wantDataURL := "data:image/jpeg;base64," + base64.StdEncoding.EncodeToString(rawImg1)
	if payload.DataURL != wantDataURL {
		t.Fatalf("unexpected image payload: got %s, want %s", payload.DataURL, wantDataURL)
	}

	// Delete cover image -> img2 must become cover automatically
	if err := db.UpdateProductImage(img1.ID, nil, nil, true); err != nil {
		t.Fatalf("delete cover image: %v", err)
	}

	// 3. Link sample card (series-level and colorway-level)
	card := domain.NewCard(sampleBoardID, sampleStageID, "Link 3.0 沙漠金确认样")
	card.Client = "NovaTech"
	if err := db.SaveCard(card); err != nil {
		t.Fatalf("SaveCard: %v", err)
	}
	if err := db.LinkProductCard(saved.ID, &saved.Variants[1].ID, card.ID, false); err != nil {
		t.Fatalf("LinkProductCard: %v", err)
	}

	// 4. Import production order -> auto-matches SKU LK3-BLK-01 to Link 3.0 / 曜石黑
	ord := domain.NewProductionOrder("PO-2026-102")
	ord.Client = "NovaTech"
	item1 := domain.NewOrderItem()
	item1.Model = "Link 3.0"
	item1.Code = "LK3-BLK-01"
	item1.Size = "曜石黑"
	item1.Ordered = 500
	item1.Unit = "PCS"
	item2 := domain.NewOrderItem()
	item2.Model = "Aero Pack Pro"
	item2.Code = "AP2-GRY-01"
	item2.Size = "碳纤灰"
	item2.Ordered = 200
	item2.Unit = "PCS"
	ord.Items = []domain.OrderItem{item1, item2}

	if _, err := db.ImportOrders([]OrderImportEntry{{Draft: ord, Mode: ImportModeCreate}}, false); err != nil {
		t.Fatalf("ImportOrders: %v", err)
	}

	snap, err = db.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot after import: %v", err)
	}
	if len(snap.Products) != 1 || len(snap.Products[0].Images) != 1 || !snap.Products[0].Images[0].IsCover {
		t.Fatalf("expected 1 product with 1 promoted cover image, got %+v", snap.Products)
	}
	if snap.Products[0].Images[0].DataBase64 != "" {
		t.Fatalf("normal Snapshot should not carry full DataBase64 blobs")
	}
	if len(snap.Orders) != 1 || len(snap.Orders[0].Items) != 2 {
		t.Fatalf("expected 1 order with 2 items")
	}
	gotItem1 := snap.Orders[0].Items[0]
	if gotItem1.ProductID == nil || *gotItem1.ProductID != saved.ID || gotItem1.VariantID == nil || *gotItem1.VariantID != saved.Variants[0].ID {
		t.Fatalf("expected item1 auto-matched to Link 3.0 / 曜石黑, got product=%v variant=%v", gotItem1.ProductID, gotItem1.VariantID)
	}
	if snap.Orders[0].Items[1].ProductID != nil {
		t.Fatalf("expected item2 unmatched before extraction")
	}

	// 5. ExtractProductsFromOrders should create Aero Pack Pro and bind item2
	cp, cv, bi, err := db.ExtractProductsFromOrders()
	if err != nil {
		t.Fatalf("ExtractProductsFromOrders: %v", err)
	}
	if cp != 1 || cv != 1 || bi != 1 {
		t.Fatalf("unexpected extraction counts: products=%d variants=%d bound=%d", cp, cv, bi)
	}

	// 6. BackupSnapshot -> Restore roundtrip preserves products, blobs, and links
	backupSnap, err := db.BackupSnapshot()
	if err != nil {
		t.Fatalf("BackupSnapshot: %v", err)
	}
	if err := backupSnap.ValidateBackup(); err != nil {
		t.Fatalf("ValidateBackup: %v", err)
	}
	db2 := openTestDBForProducts(t)
	if err := db2.Restore(backupSnap, false); err != nil {
		t.Fatalf("Restore into fresh DB: %v", err)
	}
	restoredPayload, err := db2.GetProductImage(img2.ID)
	if err != nil {
		t.Fatalf("GetProductImage after restore: %v", err)
	}
	wantDataURL2 := "data:image/jpeg;base64," + base64.StdEncoding.EncodeToString(rawImg2)
	if restoredPayload.DataURL != wantDataURL2 {
		t.Fatalf("image binary lost during backup/restore")
	}

	// 7. Deleting a colorway clears variant link safely without deleting product/order; cannot delete last colorway
	if _, err := db.SaveProductVariant(saved.Variants[1], true); err != nil {
		t.Fatalf("delete second variant: %v", err)
	}
	if _, err := db.SaveProductVariant(saved.Variants[0], true); err == nil {
		t.Fatalf("expected error when deleting the last variant of a product")
	}
}

func TestExtractProductsNormalizationMultiVariantsAndMerge(t *testing.T) {
	db := openTestDBForProducts(t)
	snap, err := db.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot: %v", err)
	}
	boardID := snap.Boards[0].ID
	stageID := snap.Stages[0].ID

	// Build a realistic CKS order with:
	// 1. PX6-JR (SM) & PX6-SR (XLG) -> must merge into 1 series with 2 variants ("JR · SM" & "SR · XLG")
	// 2. PX6 護肘下殼 SR / JR / SM -> must produce 3 distinct variants (never swallowed by first!)
	// 3. FX1 護肘下殼 vs 護肘下殼 FX1 (same SKU & different SKUs) -> must merge into 1 series
	// 4. 護肘側殼 (分左/右) FA30 vs FA30 護肘側殼（分左/右） -> fullwidth/halfwidth + token order merge
	// 5. 后胸殼- 側片左 FX1 vs 后胸殼-側片左 FX1 -> hyphen spacing merge
	mkItem := func(model, size, sku string) domain.OrderItem {
		it := domain.NewOrderItem()
		it.Model = model
		it.Size = size
		it.Code = sku
		it.Ordered = 100
		it.Unit = "PCS"
		return it
	}
	ord := domain.NewProductionOrder("S11-TEST-001")
	ord.Client = "CKS"
	ord.Items = []domain.OrderItem{
		mkItem("脛殼（護膝） PX6-JR", "SM", "SKU-PX6-JR"),
		mkItem("脛殼（護膝） PX6-SR", "XLG", "SKU-PX6-SR"),
		mkItem("PX6 護肘下殼", "SR", "SKU-ELBOW-SR"),
		mkItem("PX6 護肘下殼", "JR", "SKU-ELBOW-JR"),
		mkItem("PX6 護肘下殼", "SM", "SKU-ELBOW-SM"),
		mkItem("FX1 護肘下殼", "LG/XL", "SKU-FX1-L"),
		mkItem("護肘下殼 FX1", "SM/MD", "SKU-FX1-S"),
		mkItem("FX1 護肘下殼", "SM/MD", "SKU-FX1-S"),
		mkItem("FA30 護肘側殼（分左/右）", "MD/LG", "SKU-FA30-M"),
		mkItem("護肘側殼 (分左/右) FA30", "SM", "SKU-FA30-S"),
		mkItem("后胸殼- 側片左 FX1", "XXL/XXXL", "SKU-BACK-XXL"),
		mkItem("后胸殼-側片左 FX1", "SM/MD/LG/XL", "SKU-BACK-SM"),
	}

	if _, err := db.ImportOrders([]OrderImportEntry{{Draft: ord, Mode: ImportModeCreate}}, false); err != nil {
		t.Fatalf("ImportOrders: %v", err)
	}

	cp, cv, bi, err := db.ExtractProductsFromOrders()
	if err != nil {
		t.Fatalf("ExtractProductsFromOrders: %v", err)
	}
	if cp != 5 || cv != 11 || bi != 12 {
		t.Fatalf("expected 5 merged series, 11 distinct variants, 12 bound items; got products=%d variants=%d bound=%d", cp, cv, bi)
	}

	snap, err = db.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot: %v", err)
	}
	byName := make(map[string]domain.Product)
	for _, p := range snap.Products {
		byName[p.Name] = p
	}

	shin, ok := byName["PX6 脛殼(護膝)"]
	if !ok {
		t.Fatalf("expected merged product 'PX6 脛殼(護膝)', got keys: %v", func() []string {
			var ks []string
			for k := range byName {
				ks = append(ks, k)
			}
			return ks
		}())
	}
	if len(shin.Variants) != 2 {
		t.Fatalf("expected 2 variants under PX6 脛殼(護膝), got %d: %+v", len(shin.Variants), shin.Variants)
	}
	if shin.Variants[0].Name != "JR · SM" || shin.Variants[1].Name != "SR · XLG" {
		t.Fatalf("unexpected shin variant names: %q, %q", shin.Variants[0].Name, shin.Variants[1].Name)
	}

	elbow := byName["PX6 護肘下殼"]
	if len(elbow.Variants) != 3 {
		t.Fatalf("expected 3 variants under PX6 護肘下殼 (SR/JR/SM), got %d", len(elbow.Variants))
	}

	// Test lossless MergeProducts with image + card link + order items
	card := domain.NewCard(boardID, stageID, "测试关联卡片")
	if err := db.SaveCard(card); err != nil {
		t.Fatalf("SaveCard: %v", err)
	}
	if err := db.LinkProductCard(shin.ID, &shin.Variants[0].ID, card.ID, false); err != nil {
		t.Fatalf("LinkProductCard: %v", err)
	}
	if _, err := db.UploadProductImage(domain.ProductImage{
		ProductID:    shin.ID,
		VariantID:    &shin.Variants[0].ID,
		FileName:     "jr.jpg",
		MimeType:     "image/jpeg",
		ThumbDataURL: "data:image/jpeg;base64,jr",
	}, []byte("jr-bytes")); err != nil {
		t.Fatalf("UploadProductImage: %v", err)
	}
	if err := db.MergeProducts(shin.ID, elbow.ID); err != nil {
		t.Fatalf("MergeProducts: %v", err)
	}
	snap, err = db.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot after merge: %v", err)
	}
	if len(snap.Products) != 4 {
		t.Fatalf("expected 4 products after merge, got %d", len(snap.Products))
	}
	var merged domain.Product
	for _, p := range snap.Products {
		if p.ID == elbow.ID {
			merged = p
		}
	}
	if len(merged.Variants) != 5 || len(merged.Images) != 1 || len(merged.CardLinks) != 1 {
		t.Fatalf("merge did not preserve all assets: variants=%d images=%d links=%d", len(merged.Variants), len(merged.Images), len(merged.CardLinks))
	}
	// Verify order items previously on shin now point to elbow
	movedItems := 0
	for _, it := range snap.Orders[0].Items {
		if it.ProductID != nil && *it.ProductID == elbow.ID {
			movedItems++
		}
	}
	if movedItems != 5 {
		t.Fatalf("expected 5 order items pointing to merged target product, got %d", movedItems)
	}
}

func TestProductStarredPersistenceAndBackup(t *testing.T) {
	db := openTestDBForProducts(t)
	p := domain.NewProduct("Star Series")
	p.Starred = true
	saved, err := db.SaveProduct(p, true)
	if err != nil {
		t.Fatalf("SaveProduct: %v", err)
	}
	if !saved.Starred {
		t.Fatalf("expected saved product starred=true")
	}

	snap, err := db.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot: %v", err)
	}
	if len(snap.Products) != 1 || !snap.Products[0].Starred {
		t.Fatalf("expected starred persisted, got %+v", snap.Products)
	}

	if err := db.SetProductStarred(saved.ID, false); err != nil {
		t.Fatalf("SetProductStarred false: %v", err)
	}
	snap, err = db.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot after unstar: %v", err)
	}
	if snap.Products[0].Starred {
		t.Fatalf("expected product unstarred")
	}
	if err := db.SetProductStarred(saved.ID, true); err != nil {
		t.Fatalf("SetProductStarred true: %v", err)
	}
	if err := db.SetProductStarred("missing", true); err == nil {
		t.Fatalf("expected error starring missing product")
	}

	backup, err := db.BackupSnapshot()
	if err != nil {
		t.Fatalf("BackupSnapshot: %v", err)
	}
	if len(backup.Products) != 1 || !backup.Products[0].Starred {
		t.Fatalf("expected backup snapshot to preserve starred, got %+v", backup.Products)
	}
	db2 := openTestDBForProducts(t)
	if err := db2.Restore(backup, false); err != nil {
		t.Fatalf("Restore: %v", err)
	}
	snap2, err := db2.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot after restore: %v", err)
	}
	if len(snap2.Products) != 1 || !snap2.Products[0].Starred {
		t.Fatalf("expected restored product starred=true, got %+v", snap2.Products)
	}
}

func TestProductMigrationAddsStarredColumn(t *testing.T) {
	path := filepath.Join(t.TempDir(), "legacy.sqlite")
	rawDB, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatalf("open legacy sqlite: %v", err)
	}
	if _, err := rawDB.Exec(`CREATE TABLE products(
		id TEXT PRIMARY KEY,
		name TEXT NOT NULL,
		model_prefix TEXT NOT NULL DEFAULT '',
		client_name TEXT NOT NULL DEFAULT '',
		brand TEXT NOT NULL DEFAULT '',
		category TEXT NOT NULL DEFAULT '',
		unit TEXT NOT NULL DEFAULT 'PCS',
		material TEXT NOT NULL DEFAULT '',
		packing_info TEXT NOT NULL DEFAULT '',
		tags_json TEXT NOT NULL DEFAULT '[]',
		notes TEXT NOT NULL DEFAULT '',
		archived INTEGER NOT NULL DEFAULT 0,
		created_at REAL NOT NULL,
		updated_at REAL NOT NULL
	)`); err != nil {
		t.Fatalf("create legacy table: %v", err)
	}
	if _, err := rawDB.Exec(`INSERT INTO products(id,name,created_at,updated_at) VALUES('legacy-1','Legacy Series',1000,1000)`); err != nil {
		t.Fatalf("insert legacy row: %v", err)
	}
	if err := rawDB.Close(); err != nil {
		t.Fatalf("close legacy sqlite: %v", err)
	}

	db, err := Open(path)
	if err != nil {
		t.Fatalf("Open legacy db: %v", err)
	}
	cols, err := db.tableColumns("products")
	if err != nil {
		t.Fatalf("tableColumns: %v", err)
	}
	if !cols["starred"] {
		t.Fatalf("expected starred column added during migration")
	}
	snap, err := db.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot: %v", err)
	}
	if len(snap.Products) != 1 || snap.Products[0].ID != "legacy-1" || snap.Products[0].Starred {
		t.Fatalf("unexpected migrated product: %+v", snap.Products)
	}
	if err := db.SetProductStarred("legacy-1", true); err != nil {
		t.Fatalf("SetProductStarred on migrated db: %v", err)
	}
	if err := db.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}

	reopened, err := Open(path)
	if err != nil {
		t.Fatalf("Reopen migrated db: %v", err)
	}
	defer reopened.Close()
	snap, err = reopened.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot after reopen: %v", err)
	}
	if len(snap.Products) != 1 || !snap.Products[0].Starred {
		t.Fatalf("expected starred persisted after reopen, got %+v", snap.Products)
	}
}

func TestBatchUpdateProducts(t *testing.T) {
	db := openTestDBForProducts(t)
	p1 := domain.NewProduct("Batch One")
	p1.Tags = []string{"Outdoor", "Retail"}
	p1.Category = "Old"
	p2 := domain.NewProduct("Batch Two")
	p2.Tags = []string{"Indoor"}
	s1, err := db.SaveProduct(p1, true)
	if err != nil {
		t.Fatalf("SaveProduct 1: %v", err)
	}
	s2, err := db.SaveProduct(p2, true)
	if err != nil {
		t.Fatalf("SaveProduct 2: %v", err)
	}

	category := "New Category"
	addTag := "outdoor"
	starred := true
	archived := true
	if err := db.BatchUpdateProducts(BatchUpdateProductsRequest{
		ProductIDs: []string{s1.ID, s2.ID, s1.ID, " "},
		Category:   &category,
		AddTag:     &addTag,
		Starred:    &starred,
		Archived:   &archived,
	}); err != nil {
		t.Fatalf("BatchUpdateProducts: %v", err)
	}
	snap, err := db.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot: %v", err)
	}
	byID := make(map[string]domain.Product)
	for _, p := range snap.Products {
		byID[p.ID] = p
	}
	got1 := byID[s1.ID]
	if got1.Category != category || !got1.Starred || !got1.Archived {
		t.Fatalf("unexpected p1 after batch: %+v", got1)
	}
	if len(got1.Tags) != 2 {
		t.Fatalf("expected case-insensitive tag dedupe preserving 2 tags, got %v", got1.Tags)
	}
	got2 := byID[s2.ID]
	if got2.Category != category || !got2.Starred || !got2.Archived {
		t.Fatalf("unexpected p2 after batch: %+v", got2)
	}
	if len(got2.Tags) != 2 || got2.Tags[0] != "Indoor" || got2.Tags[1] != "outdoor" {
		t.Fatalf("expected tag appended to p2, got %v", got2.Tags)
	}

	// Empty id list fails; unknown id rolls back whole batch.
	if err := db.BatchUpdateProducts(BatchUpdateProductsRequest{}); err == nil {
		t.Fatalf("expected error for empty product list")
	}
	newCategory := "Should Roll Back"
	if err := db.BatchUpdateProducts(BatchUpdateProductsRequest{
		ProductIDs: []string{s1.ID, "missing-id"},
		Category:   &newCategory,
	}); err == nil {
		t.Fatalf("expected error for unknown product id")
	}
	snap, err = db.Snapshot()
	if err != nil {
		t.Fatalf("Snapshot after failed batch: %v", err)
	}
	for _, p := range snap.Products {
		if p.ID == s1.ID && p.Category != category {
			t.Fatalf("expected transaction rollback to keep category %q, got %q", category, p.Category)
		}
	}
}
