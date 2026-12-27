package store

import (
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
