package store

import (
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"cadence/internal/domain"
)

var productSchemaStatements = []string{
	`CREATE TABLE IF NOT EXISTS products(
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
	)`,
	`CREATE INDEX IF NOT EXISTS products_client ON products(client_name, archived)`,
	`CREATE TABLE IF NOT EXISTS product_variants(
		id TEXT PRIMARY KEY,
		product_id TEXT NOT NULL REFERENCES products(id) ON DELETE CASCADE,
		name TEXT NOT NULL,
		color_hex TEXT NOT NULL DEFAULT '#64748b',
		color_code TEXT NOT NULL DEFAULT '',
		sku TEXT NOT NULL DEFAULT '',
		size_spec TEXT NOT NULL DEFAULT '',
		status TEXT NOT NULL DEFAULT 'developing',
		ref_price TEXT NOT NULL DEFAULT '',
		notes TEXT NOT NULL DEFAULT '',
		sort_order INTEGER NOT NULL DEFAULT 0,
		created_at REAL NOT NULL,
		updated_at REAL NOT NULL
	)`,
	`CREATE INDEX IF NOT EXISTS product_variants_parent ON product_variants(product_id, sort_order)`,
	`CREATE INDEX IF NOT EXISTS product_variants_sku ON product_variants(sku)`,
	`CREATE TABLE IF NOT EXISTS product_images(
		id TEXT PRIMARY KEY,
		product_id TEXT NOT NULL REFERENCES products(id) ON DELETE CASCADE,
		variant_id TEXT REFERENCES product_variants(id) ON DELETE CASCADE,
		file_name TEXT NOT NULL DEFAULT '',
		mime_type TEXT NOT NULL DEFAULT 'image/jpeg',
		caption TEXT NOT NULL DEFAULT '',
		is_cover INTEGER NOT NULL DEFAULT 0,
		sort_order INTEGER NOT NULL DEFAULT 0,
		thumb_data_url TEXT NOT NULL DEFAULT '',
		data BLOB,
		created_at REAL NOT NULL
	)`,
	`CREATE INDEX IF NOT EXISTS product_images_parent ON product_images(product_id, variant_id, sort_order)`,
	`CREATE TABLE IF NOT EXISTS product_attachments(
		id TEXT PRIMARY KEY,
		product_id TEXT NOT NULL REFERENCES products(id) ON DELETE CASCADE,
		display_name TEXT,
		original_path TEXT,
		bookmark_data BLOB,
		is_directory INTEGER,
		is_project_folder INTEGER,
		created_at REAL
	)`,
	`CREATE INDEX IF NOT EXISTS product_attachments_parent ON product_attachments(product_id)`,
	`CREATE TABLE IF NOT EXISTS product_card_links(
		id TEXT PRIMARY KEY,
		product_id TEXT NOT NULL REFERENCES products(id) ON DELETE CASCADE,
		variant_id TEXT REFERENCES product_variants(id) ON DELETE SET NULL,
		card_id TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE,
		created_at REAL NOT NULL
	)`,
	`CREATE INDEX IF NOT EXISTS product_card_links_product ON product_card_links(product_id)`,
	`CREATE INDEX IF NOT EXISTS product_card_links_card ON product_card_links(card_id)`,
}

func (d *DB) initProductSchemaLocked() error {
	for _, stmt := range productSchemaStatements {
		if _, err := d.exec(stmt); err != nil {
			return domain.Err(err.Error())
		}
	}
	itemCols, err := d.tableColumns("production_order_items")
	if err != nil {
		return err
	}
	if !itemCols["product_id"] {
		if _, err := d.exec("ALTER TABLE production_order_items ADD COLUMN product_id TEXT"); err != nil {
			return domain.Err(err.Error())
		}
	}
	if !itemCols["variant_id"] {
		if _, err := d.exec("ALTER TABLE production_order_items ADD COLUMN variant_id TEXT"); err != nil {
			return domain.Err(err.Error())
		}
	}
	if _, err := d.exec("CREATE INDEX IF NOT EXISTS order_items_product ON production_order_items(product_id, variant_id)"); err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) BackupSnapshot() (domain.Snapshot, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	var snap domain.Snapshot
	err := d.inTx(false, func() error {
		var err error
		snap, err = d.readSnapshotLocked(time.Now(), true)
		return err
	})
	return snap, err
}

func (d *DB) readProductsLocked(snap *domain.Snapshot, includeImageBlobs bool) error {
	rows, err := d.query(`SELECT id,name,model_prefix,client_name,brand,category,unit,material,packing_info,tags_json,notes,archived,created_at,updated_at
		FROM products ORDER BY updated_at DESC, created_at DESC, rowid DESC`)
	if err != nil {
		return domain.Err(err.Error())
	}
	prodIdx := make(map[string]int)
	for rows.Next() {
		var p domain.Product
		var tagsRaw sql.NullString
		var archived int
		var created, updated float64
		if err := rows.Scan(&p.ID, &p.Name, &p.ModelPrefix, &p.Client, &p.Brand, &p.Category, &p.Unit,
			&p.Material, &p.PackingInfo, &tagsRaw, &p.Notes, &archived, &created, &updated); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		p.Archived = archived != 0
		p.Created = fromUnixFloat(created)
		p.Updated = fromUnixFloat(updated)
		if tagsRaw.Valid && tagsRaw.String != "" {
			_ = json.Unmarshal([]byte(tagsRaw.String), &p.Tags)
		}
		p.EnsureSlices()
		prodIdx[p.ID] = len(snap.Products)
		snap.Products = append(snap.Products, p)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()

	// Variants
	rows, err = d.query(`SELECT id,product_id,name,color_hex,color_code,sku,size_spec,status,ref_price,notes,sort_order,created_at,updated_at
		FROM product_variants ORDER BY sort_order, created_at, rowid`)
	if err != nil {
		return domain.Err(err.Error())
	}
	for rows.Next() {
		var v domain.ProductVariant
		var statusStr string
		var created, updated float64
		if err := rows.Scan(&v.ID, &v.ProductID, &v.Name, &v.ColorHex, &v.ColorCode, &v.SKU, &v.SizeSpec,
			&statusStr, &v.RefPrice, &v.Notes, &v.SortOrder, &created, &updated); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		v.Status = domain.ProductStatus(statusStr)
		v.Created = fromUnixFloat(created)
		v.Updated = fromUnixFloat(updated)
		v.Normalize()
		if idx, ok := prodIdx[v.ProductID]; ok {
			snap.Products[idx].Variants = append(snap.Products[idx].Variants, v)
		}
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()

	// Images
	imgQuery := `SELECT id,product_id,variant_id,file_name,mime_type,caption,is_cover,sort_order,thumb_data_url,created_at
		FROM product_images ORDER BY is_cover DESC, sort_order, created_at, rowid`
	if includeImageBlobs {
		imgQuery = `SELECT id,product_id,variant_id,file_name,mime_type,caption,is_cover,sort_order,thumb_data_url,created_at,data
			FROM product_images ORDER BY is_cover DESC, sort_order, created_at, rowid`
	}
	rows, err = d.query(imgQuery)
	if err != nil {
		return domain.Err(err.Error())
	}
	for rows.Next() {
		var img domain.ProductImage
		var variantID sql.NullString
		var isCover int
		var created float64
		var rawBlob []byte
		if includeImageBlobs {
			err = rows.Scan(&img.ID, &img.ProductID, &variantID, &img.FileName, &img.MimeType, &img.Caption,
				&isCover, &img.SortOrder, &img.ThumbDataURL, &created, &rawBlob)
		} else {
			err = rows.Scan(&img.ID, &img.ProductID, &variantID, &img.FileName, &img.MimeType, &img.Caption,
				&isCover, &img.SortOrder, &img.ThumbDataURL, &created)
		}
		if err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		if variantID.Valid && variantID.String != "" {
			s := variantID.String
			img.VariantID = &s
		}
		img.IsCover = isCover != 0
		img.Created = fromUnixFloat(created)
		if includeImageBlobs && len(rawBlob) > 0 {
			img.DataBase64 = base64.StdEncoding.EncodeToString(rawBlob)
		}
		if idx, ok := prodIdx[img.ProductID]; ok {
			snap.Products[idx].Images = append(snap.Products[idx].Images, img)
		}
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()

	// Attachments
	rows, err = d.query(`SELECT id,product_id,display_name,original_path,bookmark_data,is_directory,is_project_folder,created_at
		FROM product_attachments ORDER BY created_at, rowid`)
	if err != nil {
		return domain.Err(err.Error())
	}
	for rows.Next() {
		var f domain.Attachment
		var prodID string
		var name, origPath sql.NullString
		var dir, proj int
		var created float64
		if err := rows.Scan(&f.ID, &prodID, &name, &origPath, &f.Bookmark, &dir, &proj, &created); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		f.Name = name.String
		f.Path = origPath.String
		f.Directory = dir != 0
		f.Project = proj != 0
		f.Created = fromUnixFloat(created)
		if idx, ok := prodIdx[prodID]; ok {
			snap.Products[idx].Files = append(snap.Products[idx].Files, f)
		}
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()

	// Card Links
	rows, err = d.query(`SELECT id,product_id,variant_id,card_id,created_at FROM product_card_links ORDER BY created_at DESC, rowid DESC`)
	if err != nil {
		return domain.Err(err.Error())
	}
	for rows.Next() {
		var l domain.ProductCardLink
		var variantID sql.NullString
		var created float64
		if err := rows.Scan(&l.ID, &l.ProductID, &variantID, &l.CardID, &created); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		if variantID.Valid && variantID.String != "" {
			s := variantID.String
			l.VariantID = &s
		}
		l.Created = fromUnixFloat(created)
		if idx, ok := prodIdx[l.ProductID]; ok {
			snap.Products[idx].CardLinks = append(snap.Products[idx].CardLinks, l)
		}
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()
	return nil
}

func (d *DB) restoreProductsLocked(products []domain.Product) error {
	for _, p := range products {
		p.EnsureSlices()
		if err := d.writeProductRowLocked(p); err != nil {
			return err
		}
		for idx, v := range p.Variants {
			v.ProductID = p.ID
			v.SortOrder = idx
			if err := d.writeProductVariantRowLocked(v); err != nil {
				return err
			}
		}
		for idx, img := range p.Images {
			img.ProductID = p.ID
			img.SortOrder = idx
			var raw []byte
			if img.DataBase64 != "" {
				decoded, err := base64.StdEncoding.DecodeString(img.DataBase64)
				if err == nil {
					raw = decoded
				}
			}
			if _, err := d.exec(`INSERT INTO product_images(id,product_id,variant_id,file_name,mime_type,caption,is_cover,sort_order,thumb_data_url,data,created_at)
				VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
				img.ID, p.ID, nullableNonEmptyStr(img.VariantID), img.FileName, img.MimeType, img.Caption,
				boolToInt(img.IsCover), img.SortOrder, img.ThumbDataURL, raw, toUnixFloat(img.Created)); err != nil {
				return domain.Err(err.Error())
			}
		}
		if err := d.replaceProductAttachmentsLocked(p.ID, p.Files); err != nil {
			return err
		}
	}
	for _, p := range products {
		for _, l := range p.CardLinks {
			if l.ID == "" {
				l.ID = domain.NewID()
			}
			created := l.Created
			if created.IsZero() {
				created = time.Now()
			}
			if _, err := d.exec(`INSERT OR IGNORE INTO product_card_links(id,product_id,variant_id,card_id,created_at) VALUES(?,?,?,?,?)`,
				l.ID, p.ID, nullableNonEmptyStr(l.VariantID), l.CardID, toUnixFloat(created)); err != nil {
				return domain.Err(err.Error())
			}
		}
	}
	return nil
}

func nullableNonEmptyStr(s *string) any {
	if s == nil || strings.TrimSpace(*s) == "" {
		return nil
	}
	return strings.TrimSpace(*s)
}

func (d *DB) writeProductRowLocked(p domain.Product) error {
	if err := p.Validate(); err != nil {
		return err
	}
	if p.ID == "" {
		p.ID = domain.NewID()
	}
	now := time.Now()
	if p.Created.IsZero() {
		p.Created = now
	}
	if p.Updated.IsZero() {
		p.Updated = now
	}
	tagsRaw, err := json.Marshal(p.Tags)
	if err != nil {
		return domain.Err(err.Error())
	}
	unit := strings.TrimSpace(p.Unit)
	if unit == "" {
		unit = "PCS"
	}
	_, err = d.exec(`INSERT INTO products(id,name,model_prefix,client_name,brand,category,unit,material,packing_info,tags_json,notes,archived,created_at,updated_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)
		ON CONFLICT(id) DO UPDATE SET
			name=excluded.name,
			model_prefix=excluded.model_prefix,
			client_name=excluded.client_name,
			brand=excluded.brand,
			category=excluded.category,
			unit=excluded.unit,
			material=excluded.material,
			packing_info=excluded.packing_info,
			tags_json=excluded.tags_json,
			notes=excluded.notes,
			archived=excluded.archived,
			updated_at=excluded.updated_at`,
		p.ID, strings.TrimSpace(p.Name), strings.TrimSpace(p.ModelPrefix), strings.TrimSpace(p.Client),
		strings.TrimSpace(p.Brand), strings.TrimSpace(p.Category), unit, strings.TrimSpace(p.Material),
		strings.TrimSpace(p.PackingInfo), string(tagsRaw), p.Notes, boolToInt(p.Archived),
		toUnixFloat(p.Created), toUnixFloat(p.Updated))
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) writeProductVariantRowLocked(v domain.ProductVariant) error {
	v.Normalize()
	if err := v.Validate(); err != nil {
		return err
	}
	if v.ID == "" {
		v.ID = domain.NewID()
	}
	now := time.Now()
	if v.Created.IsZero() {
		v.Created = now
	}
	if v.Updated.IsZero() {
		v.Updated = now
	}
	_, err := d.exec(`INSERT INTO product_variants(id,product_id,name,color_hex,color_code,sku,size_spec,status,ref_price,notes,sort_order,created_at,updated_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
		ON CONFLICT(id) DO UPDATE SET
			name=excluded.name,
			color_hex=excluded.color_hex,
			color_code=excluded.color_code,
			sku=excluded.sku,
			size_spec=excluded.size_spec,
			status=excluded.status,
			ref_price=excluded.ref_price,
			notes=excluded.notes,
			sort_order=excluded.sort_order,
			updated_at=excluded.updated_at`,
		v.ID, v.ProductID, v.Name, v.ColorHex, v.ColorCode, v.SKU, v.SizeSpec,
		string(v.Status), v.RefPrice, v.Notes, v.SortOrder,
		toUnixFloat(v.Created), toUnixFloat(v.Updated))
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) replaceProductAttachmentsLocked(productID string, files []domain.Attachment) error {
	if _, err := d.exec("DELETE FROM product_attachments WHERE product_id=?", productID); err != nil {
		return domain.Err(err.Error())
	}
	for _, f := range files {
		if f.ID == "" {
			f.ID = domain.NewID()
		}
		created := f.Created
		if created.IsZero() {
			created = time.Now()
		}
		if _, err := d.exec(`INSERT INTO product_attachments(id,product_id,display_name,original_path,bookmark_data,is_directory,is_project_folder,created_at)
			VALUES(?,?,?,?,?,?,?,?)`,
			f.ID, productID, f.Name, f.Path, f.Bookmark, boolToInt(f.Directory), boolToInt(f.Project), toUnixFloat(created)); err != nil {
			return domain.Err(err.Error())
		}
	}
	return nil
}

func (d *DB) touchProductLocked(productID string) {
	_, _ = d.exec("UPDATE products SET updated_at=max(?,updated_at+0.001) WHERE id=?", toUnixFloat(time.Now()), productID)
}

func (d *DB) SaveProduct(p domain.Product, isNew bool) (domain.Product, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	p.EnsureSlices()
	if p.ID == "" {
		p.ID = domain.NewID()
	}
	now := time.Now()
	if isNew {
		p.Created = now
	}
	p.Updated = now
	if err := p.Validate(); err != nil {
		return p, err
	}
	err := d.inTx(true, func() error {
		if isNew {
			var existing string
			if err := d.queryRow("SELECT id FROM products WHERE id=?", p.ID).Scan(&existing); err == nil {
				return domain.Err("该产品已存在。")
			}
			if len(p.Variants) == 0 {
				v := domain.NewProductVariant(p.ID, "标准款")
				v.SKU = strings.TrimSpace(p.ModelPrefix)
				p.Variants = []domain.ProductVariant{v}
			}
		} else {
			var existing string
			if err := d.queryRow("SELECT id FROM products WHERE id=?", p.ID).Scan(&existing); err != nil {
				return domain.Err("产品不存在或已被删除。")
			}
		}
		if err := d.writeProductRowLocked(p); err != nil {
			return err
		}
		for idx := range p.Variants {
			p.Variants[idx].ProductID = p.ID
			p.Variants[idx].SortOrder = idx
			if p.Variants[idx].ID == "" {
				p.Variants[idx].ID = domain.NewID()
			}
			p.Variants[idx].Updated = now
			if p.Variants[idx].Created.IsZero() {
				p.Variants[idx].Created = now
			}
			if err := d.writeProductVariantRowLocked(p.Variants[idx]); err != nil {
				return err
			}
		}
		if err := d.replaceProductAttachmentsLocked(p.ID, p.Files); err != nil {
			return err
		}
		return nil
	})
	return p, err
}

func (d *DB) ArchiveProduct(productID string, archived bool) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		res, err := d.exec("UPDATE products SET archived=?,updated_at=max(?,updated_at+0.001) WHERE id=?",
			boolToInt(archived), toUnixFloat(time.Now()), productID)
		if err != nil {
			return domain.Err(err.Error())
		}
		return requireOneChange(res)
	})
}

func (d *DB) DeleteProduct(productID string) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		if _, err := d.exec("UPDATE production_order_items SET product_id=NULL, variant_id=NULL WHERE product_id=?", productID); err != nil {
			return domain.Err(err.Error())
		}
		res, err := d.exec("DELETE FROM products WHERE id=?", productID)
		if err != nil {
			return domain.Err(err.Error())
		}
		return requireOneChange(res)
	})
}

func (d *DB) SaveProductVariant(v domain.ProductVariant, deleting bool) (domain.ProductVariant, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	err := d.inTx(true, func() error {
		if deleting {
			var count int
			if err := d.queryRow("SELECT COUNT(*) FROM product_variants WHERE product_id=?", v.ProductID).Scan(&count); err != nil {
				return domain.Err(err.Error())
			}
			if count <= 1 {
				return domain.Err("每个产品系列至少保留一个配色或标准款。")
			}
			if _, err := d.exec("UPDATE production_order_items SET variant_id=NULL WHERE variant_id=?", v.ID); err != nil {
				return domain.Err(err.Error())
			}
			if _, err := d.exec("UPDATE product_card_links SET variant_id=NULL WHERE variant_id=?", v.ID); err != nil {
				return domain.Err(err.Error())
			}
			res, err := d.exec("DELETE FROM product_variants WHERE id=? AND product_id=?", v.ID, v.ProductID)
			if err != nil {
				return domain.Err(err.Error())
			}
			if err := requireOneChange(res); err != nil {
				return err
			}
			d.touchProductLocked(v.ProductID)
			return nil
		}

		var exists string
		if err := d.queryRow("SELECT id FROM products WHERE id=?", v.ProductID).Scan(&exists); err != nil {
			return domain.Err("所属产品系列不存在。")
		}
		v.Normalize()
		if err := v.Validate(); err != nil {
			return err
		}
		now := time.Now()
		if v.ID == "" {
			v.ID = domain.NewID()
			v.Created = now
			var maxSort sql.NullInt64
			_ = d.queryRow("SELECT MAX(sort_order) FROM product_variants WHERE product_id=?", v.ProductID).Scan(&maxSort)
			if maxSort.Valid {
				v.SortOrder = int(maxSort.Int64) + 1
			}
		} else {
			var existingCreated float64
			var existingSort int
			if err := d.queryRow("SELECT created_at, sort_order FROM product_variants WHERE id=? AND product_id=?", v.ID, v.ProductID).Scan(&existingCreated, &existingSort); err == nil {
				v.Created = fromUnixFloat(existingCreated)
				if v.SortOrder == 0 {
					v.SortOrder = existingSort
				}
			} else if v.Created.IsZero() {
				v.Created = now
			}
		}
		v.Updated = now
		if err := d.writeProductVariantRowLocked(v); err != nil {
			return err
		}
		d.touchProductLocked(v.ProductID)
		return nil
	})
	return v, err
}

func (d *DB) ReorderProductVariants(productID string, orderedIDs []string) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		for idx, id := range orderedIDs {
			if _, err := d.exec("UPDATE product_variants SET sort_order=? WHERE id=? AND product_id=?", idx, id, productID); err != nil {
				return domain.Err(err.Error())
			}
		}
		d.touchProductLocked(productID)
		return nil
	})
}

func (d *DB) UploadProductImage(img domain.ProductImage, rawBytes []byte) (domain.ProductImage, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if strings.TrimSpace(img.ProductID) == "" {
		return img, domain.Err("缺少所属产品 ID。")
	}
	if len(rawBytes) == 0 && strings.TrimSpace(img.ThumbDataURL) == "" {
		return img, domain.Err("图片内容不能为空。")
	}
	if img.ID == "" {
		img.ID = domain.NewID()
	}
	if img.Created.IsZero() {
		img.Created = time.Now()
	}
	if strings.TrimSpace(img.MimeType) == "" {
		img.MimeType = "image/jpeg"
	}
	err := d.inTx(true, func() error {
		var prodExists string
		if err := d.queryRow("SELECT id FROM products WHERE id=?", img.ProductID).Scan(&prodExists); err != nil {
			return domain.Err("所属产品不存在。")
		}
		varID := nullableNonEmptyStr(img.VariantID)
		if varID != nil {
			var vExists string
			if err := d.queryRow("SELECT id FROM product_variants WHERE id=? AND product_id=?", varID, img.ProductID).Scan(&vExists); err != nil {
				return domain.Err("所属配色不存在。")
			}
		}

		var scopeCount int
		var maxSort sql.NullInt64
		if varID == nil {
			_ = d.queryRow("SELECT COUNT(*), MAX(sort_order) FROM product_images WHERE product_id=? AND variant_id IS NULL", img.ProductID).Scan(&scopeCount, &maxSort)
		} else {
			_ = d.queryRow("SELECT COUNT(*), MAX(sort_order) FROM product_images WHERE product_id=? AND variant_id=?", img.ProductID, varID).Scan(&scopeCount, &maxSort)
		}
		if scopeCount == 0 {
			img.IsCover = true
		}
		if maxSort.Valid {
			img.SortOrder = int(maxSort.Int64) + 1
		}
		if img.IsCover {
			if varID == nil {
				if _, err := d.exec("UPDATE product_images SET is_cover=0 WHERE product_id=? AND variant_id IS NULL", img.ProductID); err != nil {
					return domain.Err(err.Error())
				}
			} else {
				if _, err := d.exec("UPDATE product_images SET is_cover=0 WHERE product_id=? AND variant_id=?", img.ProductID, varID); err != nil {
					return domain.Err(err.Error())
				}
			}
		}
		_, err := d.exec(`INSERT INTO product_images(id,product_id,variant_id,file_name,mime_type,caption,is_cover,sort_order,thumb_data_url,data,created_at)
			VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
			img.ID, img.ProductID, varID, strings.TrimSpace(img.FileName), img.MimeType, strings.TrimSpace(img.Caption),
			boolToInt(img.IsCover), img.SortOrder, img.ThumbDataURL, rawBytes, toUnixFloat(img.Created))
		if err != nil {
			return domain.Err(err.Error())
		}
		d.touchProductLocked(img.ProductID)
		return nil
	})
	return img, err
}

func (d *DB) UpdateProductImage(imageID string, caption *string, isCover *bool, deleting bool) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		var productID string
		var variantID sql.NullString
		var wasCover int
		if err := d.queryRow("SELECT product_id, variant_id, is_cover FROM product_images WHERE id=?", imageID).Scan(&productID, &variantID, &wasCover); err != nil {
			return domain.Err("图片不存在或已被删除。")
		}
		if deleting {
			if _, err := d.exec("DELETE FROM product_images WHERE id=?", imageID); err != nil {
				return domain.Err(err.Error())
			}
			if wasCover != 0 {
				var nextID string
				var qErr error
				if !variantID.Valid || variantID.String == "" {
					qErr = d.queryRow("SELECT id FROM product_images WHERE product_id=? AND variant_id IS NULL ORDER BY sort_order, created_at LIMIT 1", productID).Scan(&nextID)
				} else {
					qErr = d.queryRow("SELECT id FROM product_images WHERE product_id=? AND variant_id=? ORDER BY sort_order, created_at LIMIT 1", productID, variantID.String).Scan(&nextID)
				}
				if qErr == nil && nextID != "" {
					_, _ = d.exec("UPDATE product_images SET is_cover=1 WHERE id=?", nextID)
				}
			}
			d.touchProductLocked(productID)
			return nil
		}
		if caption != nil {
			if _, err := d.exec("UPDATE product_images SET caption=? WHERE id=?", strings.TrimSpace(*caption), imageID); err != nil {
				return domain.Err(err.Error())
			}
		}
		if isCover != nil && *isCover {
			if !variantID.Valid || variantID.String == "" {
				if _, err := d.exec("UPDATE product_images SET is_cover=0 WHERE product_id=? AND variant_id IS NULL", productID); err != nil {
					return domain.Err(err.Error())
				}
			} else {
				if _, err := d.exec("UPDATE product_images SET is_cover=0 WHERE product_id=? AND variant_id=?", productID, variantID.String); err != nil {
					return domain.Err(err.Error())
				}
			}
			if _, err := d.exec("UPDATE product_images SET is_cover=1 WHERE id=?", imageID); err != nil {
				return domain.Err(err.Error())
			}
		}
		d.touchProductLocked(productID)
		return nil
	})
}

func (d *DB) GetProductImage(imageID string) (domain.ProductImagePayload, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	var mimeType, thumb string
	var raw []byte
	err := d.queryRow("SELECT mime_type, thumb_data_url, data FROM product_images WHERE id=?", imageID).Scan(&mimeType, &thumb, &raw)
	if err != nil {
		return domain.ProductImagePayload{}, domain.Err("未找到该产品图片。")
	}
	if mimeType == "" {
		mimeType = "image/jpeg"
	}
	dataURL := thumb
	if len(raw) > 0 {
		dataURL = fmt.Sprintf("data:%s;base64,%s", mimeType, base64.StdEncoding.EncodeToString(raw))
	}
	return domain.ProductImagePayload{
		ID:       imageID,
		MimeType: mimeType,
		DataURL:  dataURL,
	}, nil
}

func (d *DB) LinkProductCard(productID string, variantID *string, cardID string, remove bool) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		if remove {
			if _, err := d.exec("DELETE FROM product_card_links WHERE product_id=? AND card_id=?", productID, cardID); err != nil {
				return domain.Err(err.Error())
			}
			d.touchProductLocked(productID)
			return nil
		}
		var pExists, cExists string
		if err := d.queryRow("SELECT id FROM products WHERE id=?", productID).Scan(&pExists); err != nil {
			return domain.Err("产品不存在。")
		}
		if err := d.queryRow("SELECT id FROM cards WHERE id=?", cardID).Scan(&cExists); err != nil {
			return domain.Err("卡片不存在。")
		}
		varID := nullableNonEmptyStr(variantID)
		if varID != nil {
			var vExists string
			if err := d.queryRow("SELECT id FROM product_variants WHERE id=? AND product_id=?", varID, productID).Scan(&vExists); err != nil {
				return domain.Err("指定配色不属于该产品系列。")
			}
		}
		var existingID string
		err := d.queryRow("SELECT id FROM product_card_links WHERE product_id=? AND card_id=?", productID, cardID).Scan(&existingID)
		if err == nil {
			if _, err := d.exec("UPDATE product_card_links SET variant_id=? WHERE id=?", varID, existingID); err != nil {
				return domain.Err(err.Error())
			}
		} else {
			if _, err := d.exec("INSERT INTO product_card_links(id,product_id,variant_id,card_id,created_at) VALUES(?,?,?,?,?)",
				domain.NewID(), productID, varID, cardID, toUnixFloat(time.Now())); err != nil {
				return domain.Err(err.Error())
			}
		}
		d.touchProductLocked(productID)
		return nil
	})
}

func (d *DB) BindOrderItemProduct(orderID, itemID string, productID, variantID *string) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		pID := nullableNonEmptyStr(productID)
		vID := nullableNonEmptyStr(variantID)
		if pID == nil {
			vID = nil
		} else {
			var exists string
			if err := d.queryRow("SELECT id FROM products WHERE id=?", pID).Scan(&exists); err != nil {
				return domain.Err("目标产品系列不存在。")
			}
			if vID != nil {
				var vExists string
				if err := d.queryRow("SELECT id FROM product_variants WHERE id=? AND product_id=?", vID, pID).Scan(&vExists); err != nil {
					return domain.Err("目标配色不属于该产品系列。")
				}
			}
		}
		res, err := d.exec("UPDATE production_order_items SET product_id=?, variant_id=? WHERE id=? AND order_id=?",
			pID, vID, itemID, orderID)
		if err != nil {
			return domain.Err(err.Error())
		}
		if err := requireOneChange(res); err != nil {
			return err
		}
		return d.touchOrderLocked(orderID)
	})
}

// autoMatchOrderItemProductLocked binds an unlinked OrderItem to an existing Product/Variant by SKU or model name.
func (d *DB) autoMatchOrderItemProductLocked(item *domain.OrderItem) {
	if item.ProductID != nil && strings.TrimSpace(*item.ProductID) != "" {
		return
	}
	code := strings.TrimSpace(item.Code)
	if code != "" {
		var pID, vID string
		err := d.queryRow(`SELECT product_id, id FROM product_variants WHERE lower(trim(sku))=lower(?) LIMIT 1`, code).Scan(&pID, &vID)
		if err == nil && pID != "" {
			item.ProductID = &pID
			item.VariantID = &vID
			return
		}
	}
	model := strings.TrimSpace(item.Model)
	if model == "" {
		return
	}
	var pID string
	err := d.queryRow(`SELECT id FROM products WHERE archived=0 AND (lower(trim(name))=lower(?) OR (trim(model_prefix)!='' AND lower(trim(model_prefix))=lower(?))) LIMIT 1`, model, model).Scan(&pID)
	if err != nil || pID == "" {
		return
	}
	item.ProductID = &pID
	sizeOrSpec := strings.TrimSpace(item.Size)
	if sizeOrSpec == "" {
		sizeOrSpec = strings.TrimSpace(item.Spec)
	}
	if sizeOrSpec != "" {
		var vID string
		if err := d.queryRow(`SELECT id FROM product_variants WHERE product_id=? AND (lower(trim(name))=lower(?) OR lower(trim(size_spec))=lower(?)) LIMIT 1`, pID, sizeOrSpec, sizeOrSpec).Scan(&vID); err == nil && vID != "" {
			item.VariantID = &vID
			return
		}
	}
	// If the series only has 1 default variant, bind directly to it.
	var vCount int
	var onlyVID string
	if err := d.queryRow(`SELECT COUNT(*), COALESCE(MIN(id),'') FROM product_variants WHERE product_id=?`, pID).Scan(&vCount, &onlyVID); err == nil && vCount == 1 && onlyVID != "" {
		item.VariantID = &onlyVID
	}
}

func (d *DB) ExtractProductsFromOrders() (createdProducts int, createdVariants int, boundItems int, err error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	err = d.inTx(true, func() error {
		type rowRec struct {
			itemID, orderID, client, brand, model, code, size, spec, unit string
		}
		rows, err := d.query(`SELECT i.id, i.order_id, o.client_name, COALESCE(o.brand,''), i.model_name, COALESCE(i.sku,''), i.size_spec, COALESCE(i.item_name,''), COALESCE(i.unit,'')
			FROM production_order_items i
			JOIN production_orders o ON o.id = i.order_id
			WHERE i.product_id IS NULL OR trim(i.product_id) = ''
			ORDER BY o.created_at DESC, i.sort_order`)
		if err != nil {
			return domain.Err(err.Error())
		}
		var pending []rowRec
		for rows.Next() {
			var r rowRec
			if err := rows.Scan(&r.itemID, &r.orderID, &r.client, &r.brand, &r.model, &r.code, &r.size, &r.spec, &r.unit); err != nil {
				rows.Close()
				return domain.Err(err.Error())
			}
			pending = append(pending, r)
		}
		if err := rows.Err(); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		rows.Close()

		touchedOrders := make(map[string]struct{})
		now := time.Now()
		for _, r := range pending {
			dummy := domain.OrderItem{Model: r.model, Code: r.code, Size: r.size, Spec: r.spec}
			d.autoMatchOrderItemProductLocked(&dummy)
			if dummy.ProductID != nil {
				if _, err := d.exec("UPDATE production_order_items SET product_id=?, variant_id=? WHERE id=?",
					nullableNonEmptyStr(dummy.ProductID), nullableNonEmptyStr(dummy.VariantID), r.itemID); err != nil {
					return domain.Err(err.Error())
				}
				boundItems++
				touchedOrders[r.orderID] = struct{}{}
				continue
			}

			seriesName := strings.TrimSpace(r.model)
			if seriesName == "" {
				seriesName = strings.TrimSpace(r.spec)
			}
			if seriesName == "" {
				seriesName = strings.TrimSpace(r.code)
			}
			if seriesName == "" {
				continue
			}

			// Find or create Product by (client, name)
			var pID string
			qErr := d.queryRow(`SELECT id FROM products WHERE lower(trim(name))=lower(?) AND lower(trim(client_name))=lower(?) LIMIT 1`,
				seriesName, strings.TrimSpace(r.client)).Scan(&pID)
			if qErr != nil {
				p := domain.NewProduct(seriesName)
				p.ModelPrefix = strings.TrimSpace(r.model)
				p.Client = strings.TrimSpace(r.client)
				p.Brand = strings.TrimSpace(r.brand)
				p.Unit = strings.TrimSpace(r.unit)
				if p.Unit == "" {
					p.Unit = "PCS"
				}
				p.Created = now
				p.Updated = now
				if err := d.writeProductRowLocked(p); err != nil {
					return err
				}
				pID = p.ID
				createdProducts++
			}

			// Find or create Variant by SKU or Size/Spec
			varName := strings.TrimSpace(r.size)
			if varName == "" {
				varName = strings.TrimSpace(r.spec)
			}
			if varName == "" {
				varName = "标准款"
			}
			sku := strings.TrimSpace(r.code)
			var vID string
			if sku != "" {
				_ = d.queryRow(`SELECT id FROM product_variants WHERE product_id=? AND lower(trim(sku))=lower(?) LIMIT 1`, pID, sku).Scan(&vID)
			}
			if vID == "" {
				_ = d.queryRow(`SELECT id FROM product_variants WHERE product_id=? AND lower(trim(name))=lower(?) LIMIT 1`, pID, varName).Scan(&vID)
			}
			if vID == "" {
				var maxSort sql.NullInt64
				_ = d.queryRow("SELECT MAX(sort_order) FROM product_variants WHERE product_id=?", pID).Scan(&maxSort)
				nextSort := 0
				if maxSort.Valid {
					nextSort = int(maxSort.Int64) + 1
				}
				v := domain.NewProductVariant(pID, varName)
				v.SKU = sku
				v.SizeSpec = strings.TrimSpace(r.size)
				v.Status = domain.ProductStatusProduction
				v.SortOrder = nextSort
				v.Created = now
				v.Updated = now
				if err := d.writeProductVariantRowLocked(v); err != nil {
					return err
				}
				vID = v.ID
				createdVariants++
			}

			if _, err := d.exec("UPDATE production_order_items SET product_id=?, variant_id=? WHERE id=?", pID, vID, r.itemID); err != nil {
				return domain.Err(err.Error())
			}
			boundItems++
			touchedOrders[r.orderID] = struct{}{}
		}
		for ordID := range touchedOrders {
			if err := d.touchOrderLocked(ordID); err != nil {
				return err
			}
		}
		return nil
	})
	return createdProducts, createdVariants, boundItems, err
}

func (d *DB) cleanProductsLibraryNamesLocked(name, column string) error {
	target := strings.TrimSpace(name)
	if target == "" {
		return nil
	}
	rows, err := d.query("SELECT id," + column + " FROM products")
	if err != nil {
		return domain.Err(err.Error())
	}
	var ids []string
	for rows.Next() {
		var id string
		var val sql.NullString
		if err := rows.Scan(&id, &val); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		if strings.TrimSpace(val.String) == target {
			ids = append(ids, id)
		}
	}
	rows.Close()
	fields := "brand=''"
	if column == "client_name" {
		fields = "client_name='', brand=''"
	}
	for _, id := range ids {
		if _, err := d.exec("UPDATE products SET "+fields+",updated_at=max(?,updated_at+0.001) WHERE id=?", toUnixFloat(time.Now()), id); err != nil {
			return domain.Err(err.Error())
		}
	}
	return nil
}

func (d *DB) cleanProductsTagLocked(name string) error {
	rows, err := d.query("SELECT id,tags_json FROM products")
	if err != nil {
		return domain.Err(err.Error())
	}
	type pair struct{ id, raw string }
	var all []pair
	for rows.Next() {
		var p pair
		if err := rows.Scan(&p.id, &p.raw); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		all = append(all, p)
	}
	rows.Close()
	for _, p := range all {
		var tags []string
		if err := json.Unmarshal([]byte(p.raw), &tags); err != nil {
			continue
		}
		kept := make([]string, 0, len(tags))
		for _, t := range tags {
			if !strings.EqualFold(t, name) {
				kept = append(kept, t)
			}
		}
		if len(kept) == len(tags) {
			continue
		}
		encoded, err := json.Marshal(kept)
		if err != nil {
			return domain.Err(err.Error())
		}
		if _, err := d.exec("UPDATE products SET tags_json=?,updated_at=max(?,updated_at+0.001) WHERE id=?", string(encoded), toUnixFloat(time.Now()), p.id); err != nil {
			return domain.Err(err.Error())
		}
	}
	return nil
}
