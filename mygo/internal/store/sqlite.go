package store

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"cadence/internal/domain"
	_ "modernc.org/sqlite"
)

type OrderImportMode string

const (
	ImportModeReplace OrderImportMode = "replace"
	ImportModeAppend  OrderImportMode = "append"
	ImportModeCreate  OrderImportMode = "create"
)

type ShipmentLineInput struct {
	OrderID  string  `json:"orderID"`
	ItemID   string  `json:"itemID"`
	Quantity float64 `json:"quantity"`
	Mode     string  `json:"mode"`
	Notes    string  `json:"notes"`
}

type OrderImportEntry struct {
	Draft    domain.ProductionOrder
	Existing *domain.ProductionOrder
	Mode     OrderImportMode
	Template *domain.ImportTemplate
}

// DB wraps a single pinned SQLite connection matching Swift Cadence's exact schema and semantics.
type DB struct {
	mu      sync.Mutex
	path    string
	sqlDB   *sql.DB
	conn    *sql.Conn
	txDepth int
}

var schemaStatements = []string{
	`CREATE TABLE IF NOT EXISTS boards(id TEXT PRIMARY KEY,name TEXT NOT NULL,sort_order INTEGER,created_at REAL)`,
	`CREATE TABLE IF NOT EXISTS default_board(slot INTEGER PRIMARY KEY CHECK(slot=1),board_id TEXT NOT NULL REFERENCES boards(id))`,
	`CREATE TABLE IF NOT EXISTS columns(id TEXT PRIMARY KEY,board_id TEXT REFERENCES boards(id),name TEXT NOT NULL,sort_order INTEGER,is_done_column INTEGER,UNIQUE(board_id,id))`,
	`CREATE TABLE IF NOT EXISTS cards(id TEXT PRIMARY KEY,board_id TEXT NOT NULL,column_id TEXT NOT NULL,title TEXT NOT NULL,client_name TEXT,due_date REAL,priority TEXT,tags_json TEXT,notes TEXT,is_archived INTEGER,sort_order INTEGER,created_at REAL,updated_at REAL,FOREIGN KEY(board_id,column_id) REFERENCES columns(board_id,id))`,
	`CREATE TABLE IF NOT EXISTS checklist_items(id TEXT PRIMARY KEY,card_id TEXT REFERENCES cards(id) ON DELETE CASCADE,title TEXT,is_done INTEGER,sort_order INTEGER)`,
	`CREATE TABLE IF NOT EXISTS file_attachments(id TEXT PRIMARY KEY,card_id TEXT REFERENCES cards(id) ON DELETE CASCADE,display_name TEXT,original_path TEXT,bookmark_data BLOB,is_directory INTEGER,is_project_folder INTEGER,created_at REAL)`,
	`CREATE TABLE IF NOT EXISTS archive_policy(board_id TEXT PRIMARY KEY REFERENCES boards(id) ON DELETE CASCADE, days INTEGER NOT NULL)`,
	`CREATE TABLE IF NOT EXISTS card_sample_links(production_card_id TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE,sample_card_id TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE,created_at REAL NOT NULL, PRIMARY KEY(production_card_id,sample_card_id))`,
	`CREATE TABLE IF NOT EXISTS card_links(card_a TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE,card_b TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE,created_at REAL NOT NULL, PRIMARY KEY(card_a,card_b), CHECK(card_a < card_b))`,
	`CREATE INDEX IF NOT EXISTS card_links_b ON card_links(card_b)`,
	`CREATE TABLE IF NOT EXISTS production_orders(id TEXT PRIMARY KEY, po_number TEXT NOT NULL, client_name TEXT NOT NULL, brand TEXT, due_date REAL, notes TEXT, archived INTEGER NOT NULL DEFAULT 0, auto_archived INTEGER NOT NULL DEFAULT 0, completed_at REAL, restored_at REAL, import_batch_id TEXT, created_at REAL NOT NULL, updated_at REAL NOT NULL)`,
	`CREATE INDEX IF NOT EXISTS orders_client_po ON production_orders(client_name,po_number)`,
	`CREATE INDEX IF NOT EXISTS orders_due ON production_orders(archived,due_date)`,
	`CREATE INDEX IF NOT EXISTS orders_import ON production_orders(import_batch_id)`,
	`CREATE TABLE IF NOT EXISTS production_order_items(id TEXT PRIMARY KEY, order_id TEXT NOT NULL REFERENCES production_orders(id) ON DELETE CASCADE, model_name TEXT NOT NULL DEFAULT '', size_spec TEXT NOT NULL DEFAULT '', sku TEXT, item_name TEXT, ordered_qty REAL NOT NULL, unit TEXT, due_date REAL, notes TEXT, sort_order INTEGER)`,
	`CREATE TABLE IF NOT EXISTS production_requests(request_id TEXT PRIMARY KEY, payload TEXT NOT NULL)`,
	`CREATE TABLE IF NOT EXISTS production_logs(id TEXT PRIMARY KEY, order_id TEXT NOT NULL REFERENCES production_orders(id) ON DELETE CASCADE, order_item_id TEXT NOT NULL REFERENCES production_order_items(id) ON DELETE CASCADE, delta REAL NOT NULL, logged_at REAL NOT NULL, notes TEXT)`,
	`CREATE INDEX IF NOT EXISTS logs_order ON production_logs(order_id,logged_at)`,
	`CREATE INDEX IF NOT EXISTS logs_item ON production_logs(order_item_id)`,
	`CREATE INDEX IF NOT EXISTS order_items_parent ON production_order_items(order_id,sort_order)`,
	`CREATE INDEX IF NOT EXISTS order_items_sku ON production_order_items(sku)`,
	`CREATE TABLE IF NOT EXISTS shipment_batches(id TEXT PRIMARY KEY, batch_number TEXT, client_name TEXT, shipped_at REAL, source_file_name TEXT, source_file_hash TEXT, notes TEXT, created_at REAL NOT NULL)`,
	`CREATE INDEX IF NOT EXISTS batches_hash ON shipment_batches(source_file_hash)`,
	`CREATE INDEX IF NOT EXISTS batches_client ON shipment_batches(client_name,shipped_at)`,
	`CREATE TABLE IF NOT EXISTS shipment_allocations(id TEXT PRIMARY KEY, batch_id TEXT NOT NULL REFERENCES shipment_batches(id) ON DELETE CASCADE, order_item_id TEXT NOT NULL REFERENCES production_order_items(id) ON DELETE CASCADE, quantity REAL NOT NULL, match_mode TEXT, notes TEXT)`,
	`CREATE INDEX IF NOT EXISTS allocations_batch ON shipment_allocations(batch_id)`,
	`CREATE INDEX IF NOT EXISTS allocations_item ON shipment_allocations(order_item_id)`,
	`CREATE TABLE IF NOT EXISTS card_order_links(card_id TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE, order_id TEXT NOT NULL REFERENCES production_orders(id) ON DELETE CASCADE, created_at REAL NOT NULL, PRIMARY KEY(card_id,order_id))`,
	`CREATE INDEX IF NOT EXISTS order_links_target ON card_order_links(order_id)`,
	`CREATE TABLE IF NOT EXISTS client_import_templates(id TEXT PRIMARY KEY, client_name TEXT NOT NULL, kind TEXT NOT NULL, mapping_json TEXT NOT NULL, updated_at REAL NOT NULL, UNIQUE(client_name,kind))`,
	`CREATE TABLE IF NOT EXISTS order_archive_policy(slot INTEGER PRIMARY KEY CHECK(slot=1),days INTEGER NOT NULL)`,
	`CREATE INDEX IF NOT EXISTS items_parent ON checklist_items(card_id)`,
	`CREATE INDEX IF NOT EXISTS files_parent ON file_attachments(card_id)`,
}

func Open(path string) (*DB, error) {
	if path == "" {
		var err error
		path, err = DefaultDatabasePath()
		if err != nil {
			return nil, err
		}
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return nil, domain.Errf("无法创建数据库目录 %s", filepath.Dir(path))
	}
	sqlDB, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, domain.Errf("无法打开数据库 %s", path)
	}
	sqlDB.SetMaxOpenConns(1)
	sqlDB.SetMaxIdleConns(1)
	conn, err := sqlDB.Conn(context.Background())
	if err != nil {
		_ = sqlDB.Close()
		return nil, domain.Errf("无法连接数据库 %s", path)
	}
	d := &DB{path: path, sqlDB: sqlDB, conn: conn}
	if err := d.initSchema(); err != nil {
		_ = d.Close()
		return nil, err
	}
	return d, nil
}

func (d *DB) Path() string { return d.path }

func (d *DB) Close() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.conn != nil {
		_ = d.conn.Close()
		d.conn = nil
	}
	if d.sqlDB != nil {
		err := d.sqlDB.Close()
		d.sqlDB = nil
		return err
	}
	return nil
}

func (d *DB) exec(query string, args ...any) (sql.Result, error) {
	return d.conn.ExecContext(context.Background(), query, args...)
}

func (d *DB) query(query string, args ...any) (*sql.Rows, error) {
	return d.conn.QueryContext(context.Background(), query, args...)
}

func (d *DB) queryRow(query string, args ...any) *sql.Row {
	return d.conn.QueryRowContext(context.Background(), query, args...)
}

func (d *DB) inTx(write bool, body func() error) error {
	if d.txDepth > 0 {
		return body()
	}
	beginSQL := "BEGIN"
	if write {
		beginSQL = "BEGIN IMMEDIATE"
	}
	if _, err := d.exec(beginSQL); err != nil {
		return domain.Err(err.Error())
	}
	d.txDepth++
	defer func() {
		d.txDepth--
	}()
	if err := body(); err != nil {
		_, _ = d.exec("ROLLBACK")
		return err
	}
	if _, err := d.exec("COMMIT"); err != nil {
		_, _ = d.exec("ROLLBACK")
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) tableColumns(table string) (map[string]bool, error) {
	rows, err := d.query("PRAGMA table_info(" + table + ")")
	if err != nil {
		return nil, domain.Err(err.Error())
	}
	defer rows.Close()
	cols := make(map[string]bool)
	for rows.Next() {
		var cid int
		var name, ctype string
		var notnull int
		var dflt sql.NullString
		var pk int
		if err := rows.Scan(&cid, &name, &ctype, &notnull, &dflt, &pk); err != nil {
			return nil, domain.Err(err.Error())
		}
		cols[name] = true
	}
	return cols, rows.Err()
}

func (d *DB) initSchema() error {
	if _, err := d.exec("PRAGMA busy_timeout = 2500"); err != nil {
		return domain.Err(err.Error())
	}
	if _, err := d.exec("PRAGMA foreign_keys = ON"); err != nil {
		return domain.Err(err.Error())
	}
	return d.inTx(true, func() error {
		for _, stmt := range schemaStatements {
			if _, err := d.exec(stmt); err != nil {
				return domain.Err(err.Error())
			}
		}
		itemCols, err := d.tableColumns("production_order_items")
		if err != nil {
			return err
		}
		for _, col := range []string{"model_name", "size_spec"} {
			if !itemCols[col] {
				if _, err := d.exec(fmt.Sprintf("ALTER TABLE production_order_items ADD COLUMN %s TEXT NOT NULL DEFAULT ''", col)); err != nil {
					return domain.Err(err.Error())
				}
			}
		}
		if !itemCols["produced_qty"] {
			if _, err := d.exec("ALTER TABLE production_order_items ADD COLUMN produced_qty REAL NOT NULL DEFAULT 0"); err != nil {
				return domain.Err(err.Error())
			}
		}
		if err := d.initProductSchemaLocked(); err != nil {
			return err
		}

		boardCols, err := d.tableColumns("boards")
		if err != nil {
			return err
		}
		hadKind := boardCols["kind"]
		if !hadKind {
			if _, err := d.exec("ALTER TABLE boards ADD COLUMN kind TEXT NOT NULL DEFAULT 'sample'"); err != nil {
				return domain.Err(err.Error())
			}
		}
		if _, err := d.exec("CREATE INDEX IF NOT EXISTS boards_kind ON boards(kind,sort_order)"); err != nil {
			return domain.Err(err.Error())
		}

		cardCols, err := d.tableColumns("cards")
		if err != nil {
			return err
		}
		if !cardCols["brand"] {
			if _, err := d.exec("ALTER TABLE cards ADD COLUMN brand TEXT NOT NULL DEFAULT ''"); err != nil {
				return domain.Err(err.Error())
			}
		}
		if !cardCols["completed_at"] {
			if _, err := d.exec("ALTER TABLE cards ADD COLUMN completed_at REAL"); err != nil {
				return domain.Err(err.Error())
			}
			if _, err := d.exec("ALTER TABLE cards ADD COLUMN restored_at REAL"); err != nil {
				return domain.Err(err.Error())
			}
			if _, err := d.exec("UPDATE cards SET completed_at=? WHERE column_id IN (SELECT id FROM columns WHERE is_done_column=1) AND is_archived=0", toUnixFloat(time.Now())); err != nil {
				return domain.Err(err.Error())
			}
		}

		if _, err := d.exec(`INSERT OR IGNORE INTO card_links
			SELECT min(production_card_id,sample_card_id), max(production_card_id,sample_card_id), created_at
			FROM card_sample_links WHERE production_card_id <> sample_card_id ORDER BY created_at,rowid`); err != nil {
			return domain.Err(err.Error())
		}
		if _, err := d.exec("DELETE FROM card_sample_links"); err != nil {
			return domain.Err(err.Error())
		}

		var anyBoard string
		err = d.queryRow("SELECT id FROM boards LIMIT 1").Scan(&anyBoard)
		fresh := err == sql.ErrNoRows
		if err != nil && !fresh {
			return domain.Err(err.Error())
		}
		if fresh {
			if err := d.insertBoardWithStages(domain.NewBoard("主看板", 0, domain.BoardKindSample)); err != nil {
				return err
			}
		}
		if fresh || !hadKind {
			var nextOrder int
			if err := d.queryRow("SELECT COALESCE(MAX(sort_order),-1)+1 FROM boards").Scan(&nextOrder); err != nil {
				return domain.Err(err.Error())
			}
			if err := d.insertBoardWithStages(domain.NewBoard(domain.BoardKindProduction.Label(), nextOrder, domain.BoardKindProduction)); err != nil {
				return err
			}
		}
		if _, err := d.exec(`INSERT INTO default_board(slot,board_id)
			SELECT 1,id FROM boards WHERE NOT EXISTS(SELECT 1 FROM default_board)
			ORDER BY sort_order,rowid LIMIT 1`); err != nil {
			return domain.Err(err.Error())
		}
		return nil
	})
}

// Timestamp conversion matching Swift's timeIntervalSince1970 REAL values.

func toUnixFloat(t time.Time) float64 {
	return float64(t.UnixNano()) / 1e9
}

func toNullableUnixFloat(t *time.Time) any {
	if t == nil {
		return nil
	}
	return toUnixFloat(*t)
}

func fromUnixFloat(f float64) time.Time {
	sec, frac := math.Modf(f)
	return time.Unix(int64(sec), int64(math.Round(frac*1e9))).UTC()
}

func fromNullableUnixFloat(n sql.NullFloat64) *time.Time {
	if !n.Valid {
		return nil
	}
	t := fromUnixFloat(n.Float64)
	return &t
}

func boolToInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

func nullableStr(s *string) any {
	if s == nil {
		return nil
	}
	return *s
}

func requireOneChange(res sql.Result) error {
	n, err := res.RowsAffected()
	if err != nil {
		return domain.Err(err.Error())
	}
	if n != 1 {
		return domain.Err("数据已变化，请刷新后重试。")
	}
	return nil
}

// Boards & Stages

func (d *DB) insertBoardRow(b domain.Board) error {
	if b.ID == "" {
		b.ID = domain.NewID()
	}
	if b.Created.IsZero() {
		b.Created = time.Now()
	}
	if !b.Kind.Valid() {
		b.Kind = domain.BoardKindSample
	}
	_, err := d.exec("INSERT INTO boards(id,name,sort_order,created_at,kind) VALUES(?,?,?,?,?)",
		b.ID, b.Name, b.Order, toUnixFloat(b.Created), string(b.Kind))
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) insertBoardWithStages(b domain.Board) error {
	b.Name = strings.TrimSpace(b.Name)
	if b.Name == "" {
		return domain.Err("请输入看板名称")
	}
	if err := domain.LimitBoard.Validate(b.Name); err != nil {
		return err
	}
	if err := d.insertBoardRow(b); err != nil {
		return err
	}
	first := "询价/打样"
	switch b.Kind {
	case domain.BoardKindCustom:
		first = "准备中"
	case domain.BoardKindProduction:
		first = "待排产"
	}
	names := []string{first, "生产中", "待出货", "已完成"}
	for i, name := range names {
		if err := d.saveStageLocked(domain.NewStage(b.ID, name, i, i == 3)); err != nil {
			return err
		}
	}
	return nil
}

func (d *DB) CreateBoard(b domain.Board) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		return d.insertBoardWithStages(b)
	})
}

func (d *DB) defaultBoardIDLocked() (string, error) {
	var id string
	err := d.queryRow("SELECT board_id FROM default_board").Scan(&id)
	if err == sql.ErrNoRows {
		return "", domain.Err("找不到默认看板")
	}
	if err != nil {
		return "", domain.Err(err.Error())
	}
	return id, nil
}

func (d *DB) SetDefaultBoard(boardID string) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	_, err := d.exec("UPDATE default_board SET board_id=?", boardID)
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) RenameBoard(boardID, name string) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	trimmed := strings.TrimSpace(name)
	if trimmed == "" {
		return domain.Err("请输入看板名称")
	}
	if err := domain.LimitBoard.Validate(trimmed); err != nil {
		return err
	}
	res, err := d.exec("UPDATE boards SET name=? WHERE id=?", trimmed, boardID)
	if err != nil {
		return domain.Err(err.Error())
	}
	if n, _ := res.RowsAffected(); n != 1 {
		return domain.Err("看板不存在")
	}
	return nil
}

func (d *DB) RemoveBoard(boardID string) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		rows, err := d.query("SELECT id FROM boards WHERE kind='production'")
		if err != nil {
			return domain.Err(err.Error())
		}
		var prodIDs []string
		for rows.Next() {
			var id string
			if err := rows.Scan(&id); err != nil {
				rows.Close()
				return domain.Err(err.Error())
			}
			prodIDs = append(prodIDs, id)
		}
		if err := rows.Err(); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		rows.Close()
		if len(prodIDs) == 1 && prodIDs[0] == boardID {
			return domain.Err("请至少保留一个量产看板。")
		}
		defID, err := d.defaultBoardIDLocked()
		if err != nil {
			return err
		}
		if defID == boardID {
			return domain.Err("请先将其他看板设为默认看板。")
		}
		var count int
		if err := d.queryRow("SELECT COUNT(*) FROM boards").Scan(&count); err != nil {
			return domain.Err(err.Error())
		}
		if count <= 1 {
			return domain.Err("请至少保留一个看板。")
		}
		if _, err := d.exec("DELETE FROM cards WHERE board_id=?", boardID); err != nil {
			return domain.Err(err.Error())
		}
		if _, err := d.exec("DELETE FROM columns WHERE board_id=?", boardID); err != nil {
			return domain.Err(err.Error())
		}
		res, err := d.exec("DELETE FROM boards WHERE id=?", boardID)
		if err != nil {
			return domain.Err(err.Error())
		}
		n, _ := res.RowsAffected()
		if n != 1 {
			return domain.Err("看板不存在")
		}
		return nil
	})
}

func (d *DB) saveStageLocked(s domain.Stage) error {
	trimmed := strings.TrimSpace(s.Name)
	if trimmed == "" {
		return domain.Err("请输入阶段名称")
	}
	if err := domain.LimitStage.Validate(trimmed); err != nil {
		return err
	}
	if s.ID == "" {
		s.ID = domain.NewID()
	}
	if !s.Done {
		var last bool
		err := d.queryRow(`SELECT EXISTS(
			SELECT 1 FROM columns c WHERE c.id=? AND c.is_done_column=1
			AND NOT EXISTS(SELECT 1 FROM columns other
				WHERE other.board_id=c.board_id AND other.id<>c.id AND other.is_done_column=1)
		)`, s.ID).Scan(&last)
		if err != nil {
			return err
		}
		if last {
			return domain.Err("请至少保留一个完成阶段。")
		}
	}
	_, err := d.exec(`INSERT INTO columns VALUES(?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
		name=excluded.name,sort_order=excluded.sort_order,is_done_column=excluded.is_done_column`,
		s.ID, s.BoardID, trimmed, s.Order, boolToInt(s.Done))
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) SaveStage(s domain.Stage) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		return d.saveStageLocked(s)
	})
}

func (d *DB) RemoveStage(stage domain.Stage) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		rows, err := d.query("SELECT id FROM columns WHERE board_id=? AND is_done_column=1", stage.BoardID)
		if err != nil {
			return domain.Err(err.Error())
		}
		var doneIDs []string
		for rows.Next() {
			var id string
			if err := rows.Scan(&id); err != nil {
				rows.Close()
				return domain.Err(err.Error())
			}
			doneIDs = append(doneIDs, id)
		}
		if err := rows.Err(); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		rows.Close()
		if len(doneIDs) == 1 && doneIDs[0] == stage.ID {
			return domain.Err("请至少保留一个完成阶段。")
		}
		res, err := d.exec(`DELETE FROM columns WHERE id=? AND board_id=?
			AND EXISTS(SELECT 1 FROM columns WHERE board_id=? AND id<>?)
			AND NOT EXISTS(SELECT 1 FROM cards WHERE column_id=?)`,
			stage.ID, stage.BoardID, stage.BoardID, stage.ID, stage.ID)
		if err != nil {
			return domain.Err(err.Error())
		}
		if n, _ := res.RowsAffected(); n > 0 {
			return nil
		}

		snap, err := d.readSnapshotLocked(time.Now(), false)
		if err != nil {
			return err
		}
		var boardStages []domain.Stage
		found := false
		for _, st := range snap.Stages {
			if st.BoardID == stage.BoardID {
				boardStages = append(boardStages, st)
				if st.ID == stage.ID {
					found = true
				}
			}
		}
		if !found {
			return domain.Err("该阶段已不存在。")
		}
		if len(boardStages) <= 1 {
			return domain.Err("请至少保留一个阶段。")
		}
		archived, active := 0, 0
		for _, c := range snap.Cards {
			if c.StageID == stage.ID {
				if c.Archived {
					archived++
				} else {
					active++
				}
			}
		}
		var parts []string
		if active > 0 {
			parts = append(parts, fmt.Sprintf("%d 单进行中", active))
		}
		if archived > 0 {
			parts = append(parts, fmt.Sprintf("%d 单归档", archived))
		}
		return domain.Errf("该阶段仍有 %s订单，请先移出。", strings.Join(parts, "及 "))
	})
}

func (d *DB) SetArchiveDays(days int, boardID string) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if !domain.IsValidArchivePeriod(days) {
		return domain.Err("无效的归档周期")
	}
	_, err := d.exec("INSERT OR REPLACE INTO archive_policy(board_id,days) VALUES(?,?)", boardID, days)
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

// Cards

func (d *DB) ApplyCardDraft(card domain.Card, isNew, deleting bool) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		var dbUpdated float64
		err := d.queryRow("SELECT updated_at FROM cards WHERE id=?", card.ID).Scan(&dbUpdated)
		if isNew {
			if err == nil {
				return domain.Err("订单已存在，请刷新后重试。")
			}
			if err != sql.ErrNoRows {
				return domain.Err(err.Error())
			}
		} else {
			if err == sql.ErrNoRows {
				return domain.Err("原订单已被删除，无法保存修改。")
			}
			if err != nil {
				return domain.Err(err.Error())
			}
			if math.Abs(dbUpdated-toUnixFloat(card.Updated)) > 1e-4 {
				return domain.Err("订单已被修改，请重新打开订单后再操作。")
			}
		}
		if deleting {
			return d.deleteCardLocked(card.ID)
		}
		return d.saveCardLocked(card, time.Now())
	})
}

func (d *DB) SaveCard(c domain.Card) error {
	return d.SaveCardAt(c, time.Now())
}

func (d *DB) SaveCardAt(c domain.Card, now time.Time) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		return d.saveCardLocked(c, now)
	})
}

func (d *DB) saveCardLocked(c domain.Card, now time.Time) error {
	if strings.TrimSpace(c.Title) == "" {
		return domain.Err("请输入订单名称")
	}
	c.EnsureSlices()
	if c.ID == "" {
		c.ID = domain.NewID()
	}
	if c.Created.IsZero() {
		c.Created = now
	}

	var hasPrev bool
	var prevTitle, prevClient, prevBrand, prevTagsJSON string
	var prevUpdated float64
	err := d.queryRow("SELECT title,client_name,brand,tags_json,updated_at FROM cards WHERE id=?", c.ID).
		Scan(&prevTitle, &prevClient, &prevBrand, &prevTagsJSON, &prevUpdated)
	if err == nil {
		hasPrev = true
	} else if err != sql.ErrNoRows {
		return domain.Err(err.Error())
	}

	prevItems := make(map[string]string)
	if hasPrev {
		rows, err := d.query("SELECT id,title FROM checklist_items WHERE card_id=?", c.ID)
		if err != nil {
			return domain.Err(err.Error())
		}
		for rows.Next() {
			var id, title string
			if err := rows.Scan(&id, &title); err != nil {
				rows.Close()
				return domain.Err(err.Error())
			}
			prevItems[id] = title
		}
		if err := rows.Err(); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		rows.Close()
	}

	if !hasPrev || prevTitle != c.Title {
		if err := domain.LimitOrder.Validate(c.Title); err != nil {
			return err
		}
	}
	prevTags := make(map[string]bool)
	if hasPrev {
		var list []string
		if json.Unmarshal([]byte(prevTagsJSON), &list) == nil {
			for _, t := range list {
				prevTags[t] = true
			}
		}
	}
	for _, tag := range c.Tags {
		if !prevTags[tag] {
			if err := domain.LimitTag.Validate(tag); err != nil {
				return err
			}
		}
	}
	for _, item := range c.Items {
		if oldTitle, ok := prevItems[item.ID]; !ok || oldTitle != item.Title {
			if err := domain.LimitItem.Validate(item.Title); err != nil {
				return err
			}
		}
	}
	if (!hasPrev || prevClient != c.Client) && !domain.AllowsOrderName(c.Client) {
		return domain.Errf("客户名称不能超过 %d 字节", domain.OrderNameMaxBytes)
	}
	if (!hasPrev || prevBrand != c.Brand) && !domain.AllowsOrderName(c.Brand) {
		return domain.Errf("品牌名称不能超过 %d 字节", domain.OrderNameMaxBytes)
	}

	var isDone int
	_ = d.queryRow("SELECT is_done_column FROM columns WHERE id=?", c.StageID).Scan(&isDone)

	var prevComp sql.NullFloat64
	_ = d.queryRow("SELECT completed_at FROM cards WHERE id=? AND completed_at IS NOT NULL", c.ID).Scan(&prevComp)

	var completedAt *time.Time
	if isDone == 1 {
		if prevComp.Valid {
			t := fromUnixFloat(prevComp.Float64)
			completedAt = &t
		} else {
			t := now
			completedAt = &t
		}
	}
	var restoredAt *time.Time
	if isDone == 1 && prevComp.Valid && !c.Archived {
		restoredAt = c.RestoredAt
	}

	updated := now
	if hasPrev && toUnixFloat(updated) <= prevUpdated {
		updated = fromUnixFloat(prevUpdated + 1e-3)
	}

	if err := d.writeCardLocked(c, updated, completedAt, restoredAt); err != nil {
		return err
	}
	return d.syncCardLinksLocked(c, now)
}

func (d *DB) writeCardLocked(c domain.Card, updated time.Time, completedAt, restoredAt *time.Time) error {
	c.EnsureSlices()
	tagsBytes, err := json.Marshal(c.Tags)
	if err != nil {
		return domain.Err(err.Error())
	}
	_, err = d.exec(`INSERT INTO cards (id,board_id,column_id,title,client_name,due_date,priority,tags_json,
		notes,is_archived,sort_order,created_at,updated_at,brand,completed_at,restored_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
		ON CONFLICT(id) DO UPDATE SET column_id=excluded.column_id,title=excluded.title,
		client_name=excluded.client_name,brand=excluded.brand,due_date=excluded.due_date,priority=excluded.priority,
		tags_json=excluded.tags_json,notes=excluded.notes,is_archived=excluded.is_archived,
		sort_order=excluded.sort_order,updated_at=excluded.updated_at,
		completed_at=excluded.completed_at,restored_at=excluded.restored_at`,
		c.ID, c.BoardID, c.StageID, c.Title, c.Client, toNullableUnixFloat(c.Due), string(c.Priority),
		string(tagsBytes), c.Notes, boolToInt(c.Archived && !c.AutoArchived), c.Order,
		toUnixFloat(c.Created), toUnixFloat(updated), c.Brand,
		toNullableUnixFloat(completedAt), toNullableUnixFloat(restoredAt))
	if err != nil {
		return domain.Err(err.Error())
	}
	if _, err := d.exec("DELETE FROM checklist_items WHERE card_id=?", c.ID); err != nil {
		return domain.Err(err.Error())
	}
	if _, err := d.exec("DELETE FROM file_attachments WHERE card_id=?", c.ID); err != nil {
		return domain.Err(err.Error())
	}
	for i, item := range c.Items {
		if item.ID == "" {
			item.ID = domain.NewID()
		}
		if _, err := d.exec("INSERT INTO checklist_items VALUES(?,?,?,?,?)",
			item.ID, c.ID, item.Title, boolToInt(item.Done), i); err != nil {
			return domain.Err(err.Error())
		}
	}
	for _, f := range c.Files {
		if f.ID == "" {
			f.ID = domain.NewID()
		}
		if f.Created.IsZero() {
			f.Created = updated
		}
		bm := f.Bookmark
		if len(bm) == 0 && f.Path != "" {
			bm = []byte(f.Path)
		}
		if _, err := d.exec("INSERT INTO file_attachments VALUES(?,?,?,?,?,?,?,?)",
			f.ID, c.ID, f.Name, f.Path, bm, boolToInt(f.Directory), boolToInt(f.Project), toUnixFloat(f.Created)); err != nil {
			return domain.Err(err.Error())
		}
	}
	return nil
}

func (d *DB) syncCardLinksLocked(card domain.Card, now time.Time) error {
	rows, err := d.query(`SELECT card_b FROM card_links WHERE card_a=?
		UNION ALL SELECT card_a FROM card_links WHERE card_b=?`, card.ID, card.ID)
	if err != nil {
		return domain.Err(err.Error())
	}
	existing := make(map[string]bool)
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		existing[id] = true
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()

	desired := make(map[string]bool, len(card.LinkedCardIDs))
	for _, id := range card.LinkedCardIDs {
		desired[id] = true
	}
	for id := range existing {
		if !desired[id] {
			if _, err := d.exec("DELETE FROM card_links WHERE card_a=min(?,?) AND card_b=max(?,?)",
				card.ID, id, card.ID, id); err != nil {
				return domain.Err(err.Error())
			}
		}
	}
	seen := make(map[string]bool, len(existing))
	for id := range existing {
		seen[id] = true
	}
	for _, id := range card.LinkedCardIDs {
		if id == card.ID || seen[id] {
			continue
		}
		seen[id] = true
		if _, err := d.exec(`INSERT INTO card_links SELECT min(?,id),max(?,id),? FROM cards WHERE id=?`,
			card.ID, card.ID, toUnixFloat(now), id); err != nil {
			return domain.Err(err.Error())
		}
	}
	return nil
}

func (d *DB) deleteCardLocked(cardID string) error {
	_, err := d.exec("DELETE FROM cards WHERE id=?", cardID)
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) DeleteCard(cardID string) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.deleteCardLocked(cardID)
}

// Library maintenance (does not touch updated_at)

func (d *DB) RemoveTag(name string) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		rows, err := d.query("SELECT id,tags_json FROM cards")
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
		if err := rows.Err(); err != nil {
			rows.Close()
			return domain.Err(err.Error())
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
			if _, err := d.exec("UPDATE cards SET tags_json=?,updated_at=max(?,updated_at+0.001) WHERE id=?", string(encoded), toUnixFloat(time.Now()), p.id); err != nil {
				return domain.Err(err.Error())
			}
		}
		return d.cleanProductsTagLocked(name)
	})
}

func (d *DB) RemoveClient(name string) error {
	return d.clearNames(name, "client_name")
}

func (d *DB) RemoveBrand(name string) error {
	return d.clearNames(name, "brand")
}

func (d *DB) clearNames(name, column string) error {
	target := strings.TrimSpace(name)
	if target == "" {
		return nil
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		rows, err := d.query("SELECT id," + column + " FROM cards")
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
		if err := rows.Err(); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		rows.Close()
		fields := "brand=''"
		if column == "client_name" {
			fields = "client_name='', brand=''"
		}
		for _, id := range ids {
			if _, err := d.exec("UPDATE cards SET "+fields+",updated_at=max(?,updated_at+0.001) WHERE id=?", toUnixFloat(time.Now()), id); err != nil {
				return domain.Err(err.Error())
			}
		}
		return d.cleanProductsLibraryNamesLocked(name, column)
	})
}

// Backup & Restore

func (d *DB) backupBeforeRestoreLocked() error {
	tmp := filepath.Join(filepath.Dir(d.path), ".backup-"+domain.NewID()+".sqlite")
	defer os.Remove(tmp)
	if _, err := d.exec("VACUUM INTO ?", tmp); err != nil {
		return domain.Err("数据库备份失败，已取消恢复。")
	}
	dst := d.path + ".bak"
	if err := os.Rename(tmp, dst); err != nil {
		return domain.Err("无法保存数据库备份，已取消恢复。")
	}
	return nil
}

func (d *DB) Restore(snap domain.Snapshot, keepingBackup bool) error {
	if err := snap.ValidateBackup(); err != nil {
		return err
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	if keepingBackup && d.txDepth == 0 {
		if err := d.backupBeforeRestoreLocked(); err != nil {
			return err
		}
	}
	return d.inTx(true, func() error {
		for _, tbl := range []string{
			"product_card_links", "product_attachments", "product_images", "product_variants", "products",
			"production_requests", "production_orders", "shipment_batches", "client_import_templates",
			"default_board", "cards", "columns", "boards",
		} {
			if _, err := d.exec("DELETE FROM " + tbl); err != nil {
				return domain.Err(err.Error())
			}
		}
		for _, b := range snap.Boards {
			if err := d.insertBoardRow(b); err != nil {
				return err
			}
			if _, err := d.exec("INSERT OR REPLACE INTO archive_policy(board_id,days) VALUES(?,?)", b.ID, b.ArchiveDays); err != nil {
				return domain.Err(err.Error())
			}
		}
		defID := snap.Boards[0].ID
		if snap.DefaultBoardID != nil && *snap.DefaultBoardID != "" {
			defID = *snap.DefaultBoardID
		}
		if _, err := d.exec("INSERT INTO default_board(slot,board_id) VALUES(1,?)", defID); err != nil {
			return domain.Err(err.Error())
		}
		for _, st := range snap.Stages {
			if _, err := d.exec("INSERT INTO columns VALUES(?,?,?,?,?)",
				st.ID, st.BoardID, st.Name, st.Order, boolToInt(st.Done)); err != nil {
				return domain.Err(err.Error())
			}
		}
		for _, c := range snap.Cards {
			if err := d.writeCardLocked(c, c.Updated, c.CompletedAt, c.RestoredAt); err != nil {
				return err
			}
		}
		for _, b := range snap.Batches {
			if err := d.insertBatchLocked(b); err != nil {
				return err
			}
		}
		for _, t := range snap.Templates {
			if err := d.saveTemplateLocked(t); err != nil {
				return err
			}
		}
		for _, o := range snap.Orders {
			if err := d.writeOrderLocked(o); err != nil {
				return err
			}
			for idx, item := range o.Items {
				if err := d.writeItemLocked(item, o.ID, idx); err != nil {
					return err
				}
				for _, l := range item.Logs {
					if err := d.insertLogLocked(l, o.ID, item.ID); err != nil {
						return err
					}
				}
				for _, a := range item.Allocations {
					if err := d.allocateLocked(a, item.ID); err != nil {
						return err
					}
				}
			}
			for _, link := range o.Links {
				if err := d.insertOrderLinkLocked(link, o.ID); err != nil {
					return err
				}
			}
		}
		for _, c := range snap.Cards {
			for _, id := range c.LinkedCardIDs {
				if _, err := d.exec("INSERT OR IGNORE INTO card_links VALUES(min(?,?),max(?,?),?)",
					c.ID, id, c.ID, id, toUnixFloat(c.Updated)); err != nil {
					return domain.Err(err.Error())
				}
			}
		}
		if err := d.restoreProductsLocked(snap.Products); err != nil {
			return err
		}
		return nil
	})
}

func (d *DB) DataVersion() (int, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	var v int
	if err := d.queryRow("PRAGMA data_version").Scan(&v); err != nil {
		return 0, domain.Err(err.Error())
	}
	return v, nil
}

func (d *DB) Snapshot() (domain.Snapshot, error) {
	return d.SnapshotAt(time.Now())
}

func (d *DB) SnapshotAt(now time.Time) (domain.Snapshot, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	var snap domain.Snapshot
	err := d.inTx(false, func() error {
		var err error
		snap, err = d.readSnapshotLocked(now, false)
		return err
	})
	return snap, err
}

func (d *DB) readSnapshotLocked(now time.Time, includeImageBlobs bool) (domain.Snapshot, error) {
	var snap domain.Snapshot

	// Boards
	rows, err := d.query(`SELECT b.id,b.name,b.sort_order,b.created_at,COALESCE(p.days,30),b.kind
		FROM boards b LEFT JOIN archive_policy p ON p.board_id=b.id ORDER BY b.sort_order,b.rowid`)
	if err != nil {
		return snap, domain.Err(err.Error())
	}
	periods := make(map[string]int)
	for rows.Next() {
		var b domain.Board
		var created float64
		var kindStr string
		if err := rows.Scan(&b.ID, &b.Name, &b.Order, &created, &b.ArchiveDays, &kindStr); err != nil {
			rows.Close()
			return snap, domain.Err(err.Error())
		}
		b.Created = fromUnixFloat(created)
		b.Kind = domain.BoardKind(kindStr)
		if !b.Kind.Valid() {
			rows.Close()
			return snap, domain.Err("看板类型无效")
		}
		periods[b.ID] = b.ArchiveDays
		snap.Boards = append(snap.Boards, b)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return snap, domain.Err(err.Error())
	}
	rows.Close()

	// Stages
	rows, err = d.query(`SELECT id,board_id,name,sort_order,is_done_column FROM columns
		ORDER BY (SELECT rowid FROM boards WHERE id=columns.board_id),sort_order,rowid`)
	if err != nil {
		return snap, domain.Err(err.Error())
	}
	for rows.Next() {
		var st domain.Stage
		var done int
		if err := rows.Scan(&st.ID, &st.BoardID, &st.Name, &st.Order, &done); err != nil {
			rows.Close()
			return snap, domain.Err(err.Error())
		}
		st.Done = done != 0
		snap.Stages = append(snap.Stages, st)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return snap, domain.Err(err.Error())
	}
	rows.Close()

	defID, err := d.defaultBoardIDLocked()
	if err != nil {
		return snap, err
	}
	snap.DefaultBoardID = &defID

	// Cards
	rows, err = d.query(`SELECT id,board_id,column_id,title,client_name,due_date,priority,tags_json,notes,is_archived,
		sort_order,created_at,updated_at,brand,completed_at,restored_at
		FROM cards ORDER BY sort_order,created_at DESC`)
	if err != nil {
		return snap, domain.Err(err.Error())
	}
	cardIndex := make(map[string]int)
	for rows.Next() {
		var c domain.Card
		var client, notes, brand, tagsRaw sql.NullString
		var due, completedAt, restoredAt sql.NullFloat64
		var created, updated float64
		var priorityStr string
		var archived int
		if err := rows.Scan(&c.ID, &c.BoardID, &c.StageID, &c.Title, &client, &due, &priorityStr, &tagsRaw,
			&notes, &archived, &c.Order, &created, &updated, &brand, &completedAt, &restoredAt); err != nil {
			rows.Close()
			return snap, domain.Err(err.Error())
		}
		c.Priority = domain.Priority(priorityStr)
		if !c.Priority.Valid() {
			rows.Close()
			return snap, domain.Err("优先级无效")
		}
		c.Client = client.String
		c.Brand = brand.String
		c.Notes = notes.String
		c.Due = fromNullableUnixFloat(due)
		c.Archived = archived != 0
		c.Created = fromUnixFloat(created)
		c.Updated = fromUnixFloat(updated)
		c.CompletedAt = fromNullableUnixFloat(completedAt)
		c.RestoredAt = fromNullableUnixFloat(restoredAt)
		if tagsRaw.Valid && tagsRaw.String != "" {
			if err := json.Unmarshal([]byte(tagsRaw.String), &c.Tags); err != nil {
				rows.Close()
				return snap, domain.Err(err.Error())
			}
		}
		c.EnsureSlices()
		days := periods[c.BoardID]
		if days == 0 {
			days = 30
		}
		c.ApplyArchivePolicy(days, now)
		cardIndex[c.ID] = len(snap.Cards)
		snap.Cards = append(snap.Cards, c)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return snap, domain.Err(err.Error())
	}
	rows.Close()

	// Card links
	rows, err = d.query("SELECT card_a,card_b FROM card_links ORDER BY created_at,rowid")
	if err != nil {
		return snap, domain.Err(err.Error())
	}
	for rows.Next() {
		var a, b string
		if err := rows.Scan(&a, &b); err != nil {
			rows.Close()
			return snap, domain.Err(err.Error())
		}
		if i, ok := cardIndex[a]; ok {
			snap.Cards[i].LinkedCardIDs = append(snap.Cards[i].LinkedCardIDs, b)
		}
		if j, ok := cardIndex[b]; ok {
			snap.Cards[j].LinkedCardIDs = append(snap.Cards[j].LinkedCardIDs, a)
		}
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return snap, domain.Err(err.Error())
	}
	rows.Close()

	// Checklist items
	rows, err = d.query("SELECT id,card_id,title,is_done FROM checklist_items ORDER BY sort_order")
	if err != nil {
		return snap, domain.Err(err.Error())
	}
	for rows.Next() {
		var id, cardID string
		var title sql.NullString
		var done int
		if err := rows.Scan(&id, &cardID, &title, &done); err != nil {
			rows.Close()
			return snap, domain.Err(err.Error())
		}
		if i, ok := cardIndex[cardID]; ok {
			snap.Cards[i].Items = append(snap.Cards[i].Items, domain.CheckItem{
				ID: id, Title: title.String, Done: done != 0,
			})
		}
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return snap, domain.Err(err.Error())
	}
	rows.Close()

	// Attachments
	rows, err = d.query("SELECT id,card_id,display_name,original_path,bookmark_data,is_directory,is_project_folder,created_at FROM file_attachments ORDER BY created_at")
	if err != nil {
		return snap, domain.Err(err.Error())
	}
	for rows.Next() {
		var f domain.Attachment
		var cardID string
		var name, origPath sql.NullString
		var dir, proj int
		var created float64
		if err := rows.Scan(&f.ID, &cardID, &name, &origPath, &f.Bookmark, &dir, &proj, &created); err != nil {
			rows.Close()
			return snap, domain.Err(err.Error())
		}
		f.Name = name.String
		f.Path = origPath.String
		f.Directory = dir != 0
		f.Project = proj != 0
		f.Created = fromUnixFloat(created)
		if i, ok := cardIndex[cardID]; ok {
			snap.Cards[i].Files = append(snap.Cards[i].Files, f)
		}
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return snap, domain.Err(err.Error())
	}
	rows.Close()

	if err := d.readOrdersLocked(&snap); err != nil {
		return snap, err
	}
	if err := d.readProductsLocked(&snap, includeImageBlobs); err != nil {
		return snap, err
	}
	snap.EnsureSlices()
	return snap, nil
}

// Production Orders

func (d *DB) readOrdersLocked(snap *domain.Snapshot) error {
	// Batches
	rows, err := d.query("SELECT id,batch_number,client_name,shipped_at,source_file_name,source_file_hash,notes,created_at FROM shipment_batches ORDER BY shipped_at DESC,rowid DESC")
	if err != nil {
		return domain.Err(err.Error())
	}
	for rows.Next() {
		var b domain.ShipmentBatch
		var num, client, srcName, srcHash, notes sql.NullString
		var shippedAt sql.NullFloat64
		var created float64
		if err := rows.Scan(&b.ID, &num, &client, &shippedAt, &srcName, &srcHash, &notes, &created); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		b.Number = num.String
		b.Client = client.String
		b.ShippedAt = fromNullableUnixFloat(shippedAt)
		if srcName.Valid {
			v := srcName.String
			b.SourceName = &v
		}
		if srcHash.Valid {
			v := srcHash.String
			b.SourceHash = &v
		}
		b.Notes = notes.String
		b.Created = fromUnixFloat(created)
		snap.Batches = append(snap.Batches, b)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()

	// Templates
	rows, err = d.query("SELECT id,client_name,kind,mapping_json,updated_at FROM client_import_templates")
	if err != nil {
		return domain.Err(err.Error())
	}
	for rows.Next() {
		var t domain.ImportTemplate
		var updated float64
		if err := rows.Scan(&t.ID, &t.Client, &t.Kind, &t.MappingJSON, &updated); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		t.Updated = fromUnixFloat(updated)
		snap.Templates = append(snap.Templates, t)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()

	// Production logs
	logsByItem := make(map[string][]domain.ProductionLog)
	rows, err = d.query("SELECT id,order_item_id,delta,logged_at,notes FROM production_logs ORDER BY logged_at DESC,rowid DESC")
	if err != nil {
		return domain.Err(err.Error())
	}
	for rows.Next() {
		var l domain.ProductionLog
		var itemID string
		var loggedAt float64
		var notes sql.NullString
		if err := rows.Scan(&l.ID, &itemID, &l.Delta, &loggedAt, &notes); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		l.LoggedAt = fromUnixFloat(loggedAt)
		l.Notes = notes.String
		logsByItem[itemID] = append(logsByItem[itemID], l)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()

	// Shipment allocations
	allocsByItem := make(map[string][]domain.ShipmentAllocation)
	rows, err = d.query("SELECT id,batch_id,order_item_id,quantity,match_mode,notes FROM shipment_allocations ORDER BY rowid")
	if err != nil {
		return domain.Err(err.Error())
	}
	for rows.Next() {
		var a domain.ShipmentAllocation
		var itemID string
		var mode, notes sql.NullString
		if err := rows.Scan(&a.ID, &a.BatchID, &itemID, &a.Quantity, &mode, &notes); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		a.Mode = mode.String
		a.Notes = notes.String
		allocsByItem[itemID] = append(allocsByItem[itemID], a)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()

	// Order items
	itemsByOrder := make(map[string][]domain.OrderItem)
	rows, err = d.query(`SELECT id,order_id,sku,item_name,ordered_qty,unit,due_date,notes,produced_qty,model_name,size_spec,product_id,variant_id
		FROM production_order_items ORDER BY sort_order,rowid`)
	if err != nil {
		return domain.Err(err.Error())
	}
	for rows.Next() {
		var it domain.OrderItem
		var orderID string
		var code, spec, unit, notes, prodID, varID sql.NullString
		var due sql.NullFloat64
		if err := rows.Scan(&it.ID, &orderID, &code, &spec, &it.Ordered, &unit, &due, &notes, &it.Produced, &it.Model, &it.Size, &prodID, &varID); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		it.Code = code.String
		it.Spec = spec.String
		it.Unit = unit.String
		it.Due = fromNullableUnixFloat(due)
		it.Notes = notes.String
		if prodID.Valid && prodID.String != "" {
			s := prodID.String
			it.ProductID = &s
		}
		if varID.Valid && varID.String != "" {
			s := varID.String
			it.VariantID = &s
		}
		it.Logs = logsByItem[it.ID]
		it.Allocations = allocsByItem[it.ID]
		it.EnsureSlices()
		itemsByOrder[orderID] = append(itemsByOrder[orderID], it)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()

	// Card-Order links
	linksByOrder := make(map[string][]domain.CardOrderLink)
	rows, err = d.query("SELECT card_id,order_id,created_at FROM card_order_links ORDER BY created_at")
	if err != nil {
		return domain.Err(err.Error())
	}
	for rows.Next() {
		var l domain.CardOrderLink
		var orderID string
		var created float64
		if err := rows.Scan(&l.CardID, &orderID, &created); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		l.Created = fromUnixFloat(created)
		linksByOrder[orderID] = append(linksByOrder[orderID], l)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()

	// Orders
	rows, err = d.query(`SELECT id,po_number,client_name,brand,due_date,notes,archived,auto_archived,completed_at,restored_at,import_batch_id,created_at,updated_at
		FROM production_orders ORDER BY created_at DESC,rowid DESC`)
	if err != nil {
		return domain.Err(err.Error())
	}
	for rows.Next() {
		var o domain.ProductionOrder
		var brand, notes, importBatchID sql.NullString
		var due, completedAt, restoredAt sql.NullFloat64
		var archived, autoArchived int
		var created, updated float64
		if err := rows.Scan(&o.ID, &o.PO, &o.Client, &brand, &due, &notes, &archived, &autoArchived,
			&completedAt, &restoredAt, &importBatchID, &created, &updated); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		o.Brand = brand.String
		o.Due = fromNullableUnixFloat(due)
		o.Notes = notes.String
		o.Archived = archived != 0
		o.AutoArchived = autoArchived != 0
		o.CompletedAt = fromNullableUnixFloat(completedAt)
		o.RestoredAt = fromNullableUnixFloat(restoredAt)
		if importBatchID.Valid {
			v := importBatchID.String
			o.ImportBatchID = &v
		}
		o.Created = fromUnixFloat(created)
		o.Updated = fromUnixFloat(updated)
		o.Items = itemsByOrder[o.ID]
		o.Links = linksByOrder[o.ID]
		o.EnsureSlices()
		snap.Orders = append(snap.Orders, o)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return domain.Err(err.Error())
	}
	rows.Close()
	return nil
}

func (d *DB) writeOrderLocked(o domain.ProductionOrder) error {
	if strings.TrimSpace(o.PO) == "" {
		return domain.Err("请填写订单名称。")
	}
	if o.ID == "" {
		o.ID = domain.NewID()
	}
	if o.Created.IsZero() {
		o.Created = time.Now()
	}
	if o.Updated.IsZero() {
		o.Updated = o.Created
	}
	_, err := d.exec(`INSERT INTO production_orders VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
		ON CONFLICT(id) DO UPDATE SET po_number=excluded.po_number,client_name=excluded.client_name,
		brand=excluded.brand,due_date=excluded.due_date,notes=excluded.notes,archived=excluded.archived,
		auto_archived=excluded.auto_archived,restored_at=excluded.restored_at,
		import_batch_id=excluded.import_batch_id,updated_at=excluded.updated_at`,
		o.ID, strings.TrimSpace(o.PO), strings.TrimSpace(o.Client), strings.TrimSpace(o.Brand),
		toNullableUnixFloat(o.Due), o.Notes, boolToInt(o.Archived), boolToInt(o.AutoArchived),
		toNullableUnixFloat(o.CompletedAt), toNullableUnixFloat(o.RestoredAt),
		nullableStr(o.ImportBatchID), toUnixFloat(o.Created), toUnixFloat(o.Updated))
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) writeItemLocked(i domain.OrderItem, orderID string, position int) error {
	if err := i.Validate(); err != nil {
		return err
	}
	if i.ID == "" {
		i.ID = domain.NewID()
	}
	res, err := d.exec(`INSERT INTO production_order_items(id,order_id,sku,item_name,ordered_qty,unit,due_date,notes,sort_order,produced_qty,model_name,size_spec,product_id,variant_id)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
		model_name=excluded.model_name,size_spec=excluded.size_spec,sku=excluded.sku,item_name=excluded.item_name,
		ordered_qty=excluded.ordered_qty,unit=excluded.unit,due_date=excluded.due_date,notes=excluded.notes,
		sort_order=excluded.sort_order,product_id=excluded.product_id,variant_id=excluded.variant_id
		WHERE order_id=excluded.order_id AND abs(produced_qty-excluded.produced_qty) < 1e-9`,
		i.ID, orderID, strings.TrimSpace(i.Code), strings.TrimSpace(i.Spec), i.Ordered, strings.TrimSpace(i.Unit),
		toNullableUnixFloat(i.Due), i.Notes, position, i.Produced, strings.TrimSpace(i.Model), strings.TrimSpace(i.Size),
		nullableNonEmptyStr(i.ProductID), nullableNonEmptyStr(i.VariantID))
	if err != nil {
		return domain.Err(err.Error())
	}
	return requireOneChange(res)
}

func (d *DB) checkOrderVersionLocked(o domain.ProductionOrder) error {
	var current float64
	err := d.queryRow("SELECT updated_at FROM production_orders WHERE id=?", o.ID).Scan(&current)
	if err != nil || math.Abs(current-toUnixFloat(o.Updated)) > 1e-4 {
		return domain.Err("订单已变化，请重新打开。")
	}
	return nil
}

func (d *DB) touchOrderLocked(id string) error {
	var prev float64
	_ = d.queryRow("SELECT updated_at FROM production_orders WHERE id=?", id).Scan(&prev)
	nowF := toUnixFloat(time.Now())
	if nowF <= prev {
		nowF = prev + 1e-3
	}
	res, err := d.exec(`UPDATE production_orders SET updated_at=?,completed_at=CASE
		WHEN EXISTS(SELECT 1 FROM production_order_items WHERE order_id=?)
		AND NOT EXISTS(SELECT 1 FROM production_order_items i WHERE i.order_id=?
		AND ordered_qty > COALESCE((SELECT SUM(quantity) FROM shipment_allocations WHERE order_item_id=i.id),0)+1e-9)
		THEN COALESCE(completed_at,?) END WHERE id=?`,
		nowF, id, id, nowF, id)
	if err != nil {
		return domain.Err(err.Error())
	}
	return requireOneChange(res)
}

func (d *DB) SaveOrder(order domain.ProductionOrder, isNew, generate bool) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		return d.saveOrderLocked(order, isNew, generate)
	})
}

func (d *DB) saveOrderLocked(order domain.ProductionOrder, isNew, generate bool) error {
	if isNew {
		var existing string
		err := d.queryRow("SELECT id FROM production_orders WHERE id=?", order.ID).Scan(&existing)
		if err == nil {
			return domain.Err("该订单已存在。")
		}
		if err != sql.ErrNoRows {
			return domain.Err(err.Error())
		}
	} else {
		if err := d.checkOrderVersionLocked(order); err != nil {
			return err
		}
	}
	if err := d.writeOrderLocked(order); err != nil {
		return err
	}
	if isNew {
		for idx, item := range order.Items {
			if err := d.writeItemLocked(item, order.ID, idx); err != nil {
				return err
			}
		}
	}
	if generate {
		if err := d.generateCardLocked(order); err != nil {
			return err
		}
	}
	return d.touchOrderLocked(order.ID)
}

func (d *DB) SaveOrderItem(item domain.OrderItem, order domain.ProductionOrder, deleting bool) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		if err := d.checkOrderVersionLocked(order); err != nil {
			return err
		}
		if deleting {
			if err := d.removeItemLocked(item.ID, order.ID); err != nil {
				return err
			}
		} else {
			idx := len(order.Items)
			for i, existing := range order.Items {
				if existing.ID == item.ID {
					idx = i
					break
				}
			}
			if err := d.writeItemLocked(item, order.ID, idx); err != nil {
				return err
			}
		}
		return d.touchOrderLocked(order.ID)
	})
}

func (d *DB) removeItemLocked(id, orderID string) error {
	res, err := d.exec(`DELETE FROM production_order_items WHERE id=? AND order_id=? AND produced_qty=0
		AND NOT EXISTS(SELECT 1 FROM shipment_allocations WHERE order_item_id=?)
		AND NOT EXISTS(SELECT 1 FROM production_logs WHERE order_item_id=?)`,
		id, orderID, id, id)
	if err != nil {
		return domain.Err(err.Error())
	}
	if n, _ := res.RowsAffected(); n != 1 {
		return domain.Err("无法移除已有流水的明细，请保留该行或另建新单。")
	}
	return nil
}

func (d *DB) DeleteOrder(order domain.ProductionOrder) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		if err := d.checkOrderVersionLocked(order); err != nil {
			return err
		}
		var archived int
		if err := d.queryRow("SELECT archived FROM production_orders WHERE id=?", order.ID).Scan(&archived); err != nil {
			return domain.Err("订单不存在")
		}
		if archived == 0 {
			return domain.Err("请先归档订单后再删除。")
		}
		if _, err := d.exec(`DELETE FROM shipment_batches WHERE id IN (
				SELECT batch_id FROM shipment_allocations a JOIN production_order_items i ON i.id=a.order_item_id
				WHERE i.order_id=?)
			AND NOT EXISTS (SELECT 1 FROM shipment_allocations a JOIN production_order_items i ON i.id=a.order_item_id
				WHERE a.batch_id=shipment_batches.id AND i.order_id<>?)`, order.ID, order.ID); err != nil {
			return domain.Err(err.Error())
		}
		res, err := d.exec("DELETE FROM production_orders WHERE id=? AND archived=1", order.ID)
		if err != nil {
			return domain.Err(err.Error())
		}
		return requireOneChange(res)
	})
}

func (d *DB) insertLogLocked(l domain.ProductionLog, orderID, itemID string) error {
	if l.ID == "" {
		l.ID = domain.NewID()
	}
	if l.LoggedAt.IsZero() {
		l.LoggedAt = time.Now()
	}
	_, err := d.exec("INSERT INTO production_logs VALUES(?,?,?,?,?,?)",
		l.ID, orderID, itemID, l.Delta, toUnixFloat(l.LoggedAt), l.Notes)
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

type ProductionEntry struct {
	OrderID    string             `json:"orderID"`
	Quantities map[string]float64 `json:"quantities"`
}

func (d *DB) Produce(orderID string, quantities map[string]float64) error {
	return d.ProduceBatch("", []ProductionEntry{{OrderID: orderID, Quantities: quantities}})
}

func (d *DB) ProduceBatch(requestID string, entries []ProductionEntry) error {
	if len(entries) == 0 {
		return domain.Err("请输入产量。")
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		// Reserve the key in the same transaction so failed batches remain retryable.
		if requestID != "" {
			payload, err := json.Marshal(entries)
			if err != nil {
				return domain.Err("产量须为正数。")
			}
			res, err := d.exec("INSERT INTO production_requests VALUES(?,?) ON CONFLICT(request_id) DO NOTHING", requestID, string(payload))
			if err != nil {
				return err
			}
			n, err := res.RowsAffected()
			if err != nil {
				return err
			}
			if n == 0 {
				var prior string
				if err := d.queryRow("SELECT payload FROM production_requests WHERE request_id=?", requestID).Scan(&prior); err != nil {
					return err
				}
				if prior != string(payload) {
					return domain.Err("报产请求编号已用于其他内容。")
				}
				return nil
			}
		}
		for _, entry := range entries {
			if err := d.produceLocked(entry.OrderID, entry.Quantities); err != nil {
				return err
			}
		}
		return nil
	})
}

func (d *DB) produceLocked(orderID string, quantities map[string]float64) error {
	if len(quantities) == 0 {
		return domain.Err("请输入产量。")
	}
	ids := make([]string, 0, len(quantities))
	for id := range quantities {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	for _, id := range ids {
		delta := quantities[id]
		if math.IsNaN(delta) || math.IsInf(delta, 0) || delta <= 0 {
			return domain.Err("产量须为正数。")
		}
		res, err := d.exec(`UPDATE production_order_items SET produced_qty=CASE
				WHEN abs(ordered_qty-(produced_qty+?)) < 1e-9 THEN ordered_qty ELSE produced_qty+? END
				WHERE id=? AND order_id=? AND produced_qty<ordered_qty AND produced_qty+?<=ordered_qty+1e-9
				AND EXISTS (SELECT 1 FROM production_orders WHERE id=? AND archived=0)`,
			delta, delta, id, orderID, delta, orderID)
		if err != nil {
			return domain.Err(err.Error())
		}
		if n, _ := res.RowsAffected(); n != 1 {
			return domain.Err("新增产量超过待产数量或明细不存在。")
		}
		if err := d.insertLogLocked(domain.NewProductionLog(delta, ""), orderID, id); err != nil {
			return err
		}
	}
	return d.touchOrderLocked(orderID)
}

func (d *DB) UndoProduction(logID string) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		var orderID, itemID string
		var delta float64
		err := d.queryRow("SELECT order_id,order_item_id,delta FROM production_logs WHERE id=?", logID).
			Scan(&orderID, &itemID, &delta)
		if err == sql.ErrNoRows {
			return domain.Err("记录已撤销。")
		}
		if err != nil {
			return domain.Err(err.Error())
		}
		res, err := d.exec(`WITH stock AS (SELECT COALESCE(SUM(quantity),0) AS shipped FROM shipment_allocations WHERE order_item_id=?)
			UPDATE production_order_items SET produced_qty=CASE
				WHEN abs(produced_qty-?-(SELECT shipped FROM stock)) < 1e-9 THEN (SELECT shipped FROM stock)
				ELSE produced_qty-? END
			WHERE id=? AND order_id=? AND produced_qty-?+1e-9 >= (SELECT shipped FROM stock)`,
			itemID, delta, delta, itemID, orderID, delta)
		if err != nil {
			return domain.Err(err.Error())
		}
		if n, _ := res.RowsAffected(); n != 1 {
			return domain.Err("撤销后产量将低于已出货量。")
		}
		if _, err := d.exec("DELETE FROM production_logs WHERE id=?", logID); err != nil {
			return domain.Err(err.Error())
		}
		return d.touchOrderLocked(orderID)
	})
}

func (d *DB) insertBatchLocked(b domain.ShipmentBatch) error {
	if b.ID == "" {
		b.ID = domain.NewID()
	}
	if b.Created.IsZero() {
		b.Created = time.Now()
	}
	_, err := d.exec("INSERT INTO shipment_batches VALUES(?,?,?,?,?,?,?,?)",
		b.ID, b.Number, b.Client, toNullableUnixFloat(b.ShippedAt),
		nullableStr(b.SourceName), nullableStr(b.SourceHash), b.Notes, toUnixFloat(b.Created))
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) allocateLocked(a domain.ShipmentAllocation, itemID string) error {
	if a.ID == "" {
		a.ID = domain.NewID()
	}
	if a.Mode == "" {
		a.Mode = "manual"
	}
	_, err := d.exec("INSERT INTO shipment_allocations VALUES(?,?,?,?,?,?)",
		a.ID, a.BatchID, itemID, a.Quantity, a.Mode, a.Notes)
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) UndoShipment(batchID string, order domain.ProductionOrder) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		if err := d.checkOrderVersionLocked(order); err != nil {
			return err
		}
		rows, err := d.query(`SELECT DISTINCT i.order_id FROM shipment_allocations a
			JOIN production_order_items i ON i.id=a.order_item_id WHERE a.batch_id=?`, batchID)
		if err != nil {
			return domain.Err(err.Error())
		}
		var owners []string
		for rows.Next() {
			var oid string
			if err := rows.Scan(&oid); err != nil {
				rows.Close()
				return domain.Err(err.Error())
			}
			owners = append(owners, oid)
		}
		if err := rows.Err(); err != nil {
			rows.Close()
			return domain.Err(err.Error())
		}
		rows.Close()
		_, hasBatch := order.BatchIDs()[batchID]
		if len(owners) != 1 || owners[0] != order.ID || !hasBatch {
			return domain.Err("批次已撤销或涉及其他订单，无法单独撤销。")
		}
		res, err := d.exec("DELETE FROM shipment_batches WHERE id=?", batchID)
		if err != nil {
			return domain.Err(err.Error())
		}
		if err := requireOneChange(res); err != nil {
			return err
		}
		return d.touchOrderLocked(order.ID)
	})
}

func (d *DB) ImportShipments(template domain.ShipmentBatch, allocations []ShipmentLineInput, orders []domain.ProductionOrder, autoProduce bool) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		if len(allocations) == 0 {
			return domain.Err("请选择出货明细。")
		}
		groups := make(map[string][]ShipmentLineInput)
		firstOrderID := allocations[0].OrderID
		for _, line := range allocations {
			groups[line.OrderID] = append(groups[line.OrderID], line)
		}
		for _, order := range orders {
			lines, ok := groups[order.ID]
			if !ok {
				continue
			}
			delete(groups, order.ID)
			if err := d.checkOrderVersionLocked(order); err != nil {
				return err
			}
			if order.Archived {
				return domain.Err("归档订单不能导入出货。")
			}
			batch := template
			if batch.ID == "" || order.ID != firstOrderID {
				batch.ID = domain.NewID()
			}
			batch.Client = order.Client
			totals := make(map[string]float64)
			for _, line := range lines {
				if math.IsNaN(line.Quantity) || math.IsInf(line.Quantity, 0) || line.Quantity <= 0 {
					return domain.Err("出货数量须为正数。")
				}
				totals[line.ItemID] += line.Quantity
			}
			for id, qty := range totals {
				var ordered, produced, shipped float64
				err := d.queryRow(`SELECT ordered_qty,produced_qty,COALESCE(SUM(quantity),0) FROM production_order_items i
					JOIN production_orders o ON o.id=i.order_id
					LEFT JOIN shipment_allocations a ON a.order_item_id=i.id
					WHERE i.id=? AND i.order_id=? AND o.archived=0 GROUP BY i.id`, id, order.ID).
					Scan(&ordered, &produced, &shipped)
				if err == sql.ErrNoRows {
					return domain.Err("明细不属于当前订单或订单已归档。")
				}
				if err != nil {
					return domain.Err(err.Error())
				}
				total := shipped + qty
				if math.IsNaN(total) || math.IsInf(total, 0) || total > ordered+1e-9 {
					return domain.Err("累计出货量超过订购数量，请核对欠货量。")
				}
				if total > produced+1e-9 {
					if !autoProduce {
						return domain.Err("现货不足，请先录入产量或勾选自动补齐。")
					}
					target := total
					if math.Abs(ordered-total) <= 1e-9 {
						target = ordered
					}
					res, err := d.exec("UPDATE production_order_items SET produced_qty=? WHERE id=?", target, id)
					if err != nil {
						return domain.Err(err.Error())
					}
					if err := requireOneChange(res); err != nil {
						return err
					}
					if err := d.insertLogLocked(domain.NewProductionLog(target-produced, "出货导入自动补齐 · "+batch.Number), order.ID, id); err != nil {
						return err
					}
				}
			}
			if err := d.insertBatchLocked(batch); err != nil {
				return err
			}
			for _, line := range lines {
				mode := line.Mode
				if mode == "" {
					mode = "manual"
				}
				if err := d.allocateLocked(domain.ShipmentAllocation{
					ID:       domain.NewID(),
					BatchID:  batch.ID,
					Quantity: line.Quantity,
					Mode:     mode,
					Notes:    line.Notes,
				}, line.ItemID); err != nil {
					return err
				}
			}
			if err := d.touchOrderLocked(order.ID); err != nil {
				return err
			}
		}
		if len(groups) > 0 {
			return domain.Err("出货明细包含未知订单。")
		}
		return nil
	})
}

func (d *DB) ShipStock(order domain.ProductionOrder, itemID string) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		if err := d.checkOrderVersionLocked(order); err != nil {
			return err
		}
		var stock float64
		err := d.queryRow(`SELECT produced_qty-COALESCE(SUM(quantity),0) FROM production_order_items i
			LEFT JOIN shipment_allocations a ON a.order_item_id=i.id WHERE i.id=? AND i.order_id=? GROUP BY i.id`,
			itemID, order.ID).Scan(&stock)
		if err == sql.ErrNoRows {
			stock = 0
		} else if err != nil {
			return domain.Err(err.Error())
		}
		if stock <= 0 || order.Archived {
			return domain.Err("暂无可发现货。")
		}
		var matched *domain.OrderItem
		for idx := range order.Items {
			if order.Items[idx].ID == itemID {
				matched = &order.Items[idx]
				break
			}
		}
		if matched == nil || math.Abs(matched.Stock()-stock) >= 1e-9 {
			return domain.Err("现货数量已变化，请重新确认。")
		}
		now := time.Now()
		batch := domain.ShipmentBatch{
			ID:        domain.NewID(),
			Number:    "SH-" + domain.NewID()[:8],
			Client:    order.Client,
			ShippedAt: &now,
			Created:   now,
		}
		if err := d.insertBatchLocked(batch); err != nil {
			return err
		}
		if err := d.allocateLocked(domain.ShipmentAllocation{
			ID:       domain.NewID(),
			BatchID:  batch.ID,
			Quantity: stock,
			Mode:     "manual",
		}, itemID); err != nil {
			return err
		}
		return d.touchOrderLocked(order.ID)
	})
}

func (d *DB) insertOrderLinkLocked(l domain.CardOrderLink, orderID string) error {
	if l.Created.IsZero() {
		l.Created = time.Now()
	}
	_, err := d.exec("INSERT INTO card_order_links VALUES(?,?,?)", l.CardID, orderID, toUnixFloat(l.Created))
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func (d *DB) LinkCard(cardID, orderID string, remove bool) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		return d.linkCardLocked(cardID, orderID, remove)
	})
}

func (d *DB) linkCardLocked(cardID, orderID string, remove bool) error {
	var res sql.Result
	var err error
	if remove {
		res, err = d.exec("DELETE FROM card_order_links WHERE card_id=? AND order_id=?", cardID, orderID)
	} else {
		res, err = d.exec(`INSERT INTO card_order_links SELECT c.id,?,? FROM cards c JOIN boards b ON b.id=c.board_id
			WHERE c.id=? AND b.kind='production'`, orderID, toUnixFloat(time.Now()), cardID)
	}
	if err != nil {
		return domain.Err(err.Error())
	}
	if err := requireOneChange(res); err != nil {
		return err
	}
	return d.touchOrderLocked(orderID)
}

func (d *DB) CompleteLinkedCards(orderID string) (int, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	moved := 0
	err := d.inTx(true, func() error {
		now := time.Now()
		snap, err := d.readSnapshotLocked(now, false)
		if err != nil {
			return err
		}
		var target *domain.ProductionOrder
		for idx := range snap.Orders {
			if snap.Orders[idx].ID == orderID {
				target = &snap.Orders[idx]
				break
			}
		}
		if target == nil {
			return domain.Err("订单不存在")
		}
		if !target.IsFullyShipped() {
			return domain.Err("订单尚未出齐，无法联动完成关联卡片。")
		}
		for _, card := range snap.PendingLinkedCards(*target) {
			var doneStage *domain.Stage
			for idx := range snap.Stages {
				if snap.Stages[idx].BoardID == card.BoardID && snap.Stages[idx].Done {
					doneStage = &snap.Stages[idx]
					break
				}
			}
			if doneStage == nil {
				continue
			}
			card.StageID = doneStage.ID
			if err := d.saveCardLocked(card, now); err != nil {
				return err
			}
			moved++
		}
		return nil
	})
	return moved, err
}

func (d *DB) GenerateCard(order domain.ProductionOrder) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.inTx(true, func() error {
		return d.generateCardLocked(order)
	})
}

func (d *DB) generateCardLocked(order domain.ProductionOrder) error {
	var boardID, stageID string
	err := d.queryRow(`SELECT b.id,c.id FROM boards b JOIN columns c ON c.board_id=b.id
		WHERE b.kind='production' ORDER BY b.sort_order,b.rowid,c.sort_order,c.rowid LIMIT 1`).Scan(&boardID, &stageID)
	if err == sql.ErrNoRows {
		return domain.Err("请先创建量产看板。")
	}
	if err != nil {
		return domain.Err(err.Error())
	}
	card := domain.NewCard(boardID, stageID, strings.TrimSpace(order.PO))
	card.Client = order.Client
	card.Brand = order.Brand
	card.Due = order.Due
	card.Notes = order.Notes
	if err := d.saveCardLocked(card, time.Now()); err != nil {
		return err
	}
	return d.linkCardLocked(card.ID, order.ID, false)
}

func (d *DB) SaveTemplate(t domain.ImportTemplate) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.saveTemplateLocked(t)
}

func (d *DB) saveTemplateLocked(t domain.ImportTemplate) error {
	if t.ID == "" {
		t.ID = domain.NewID()
	}
	if t.Kind == "" {
		t.Kind = "order"
	}
	if t.Updated.IsZero() {
		t.Updated = time.Now()
	}
	_, err := d.exec(`INSERT INTO client_import_templates VALUES(?,?,?,?,?) ON CONFLICT(client_name,kind)
		DO UPDATE SET mapping_json=excluded.mapping_json,updated_at=excluded.updated_at`,
		t.ID, t.Client, t.Kind, t.MappingJSON, toUnixFloat(t.Updated))
	if err != nil {
		return domain.Err(err.Error())
	}
	return nil
}

func normalizeImportMode(m OrderImportMode) OrderImportMode {
	switch m {
	case ImportModeReplace, "覆盖更新":
		return ImportModeReplace
	case ImportModeAppend, "追加明细":
		return ImportModeAppend
	default:
		return ImportModeCreate
	}
}

func (d *DB) ImportOrder(draft domain.ProductionOrder, existing *domain.ProductionOrder, mode OrderImportMode, template *domain.ImportTemplate, generate bool) (string, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	var resultID string
	err := d.inTx(true, func() error {
		var err error
		resultID, err = d.importOrderLocked(draft, existing, mode, template, generate)
		return err
	})
	return resultID, err
}

// ImportOrders commits multiple order import entries atomically inside a single transaction.
func (d *DB) ImportOrders(entries []OrderImportEntry, generate bool) (string, error) {
	if len(entries) == 0 {
		return "", domain.Err("没有可导入的订单。")
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	firstID := ""
	err := d.inTx(true, func() error {
		for _, entry := range entries {
			id, err := d.importOrderLocked(entry.Draft, entry.Existing, entry.Mode, entry.Template, generate)
			if err != nil {
				return err
			}
			if firstID == "" {
				firstID = id
			}
		}
		return nil
	})
	if err != nil {
		return "", err
	}
	return firstID, nil
}

func (d *DB) importOrderLocked(draft domain.ProductionOrder, existing *domain.ProductionOrder, mode OrderImportMode, template *domain.ImportTemplate, generate bool) (string, error) {
	if len(draft.Items) == 0 {
		return "", domain.Err("没有可导入的明细。")
	}
	mode = normalizeImportMode(mode)
	if existing == nil && (mode == ImportModeReplace || mode == ImportModeAppend) {
		return "", domain.Err("未找到可覆盖或追加的目标订单，请重新选择。")
	}
	target := draft
	if target.ID == "" {
		target.ID = domain.NewID()
	}
	batchID := domain.NewID()
	target.ImportBatchID = &batchID

	if existing != nil && mode != ImportModeCreate {
		if err := d.checkOrderVersionLocked(*existing); err != nil {
			return "", err
		}
		now := time.Now()
		target.ID = existing.ID
		target.Created = existing.Created
		target.Notes = existing.Notes
		if existing.Archived {
			target.RestoredAt = &now
		} else {
			target.RestoredAt = existing.RestoredAt
		}
		if mode == ImportModeAppend {
			target = *existing
			target.Archived = false
			target.AutoArchived = false
			bID := domain.NewID()
			target.ImportBatchID = &bID
			if existing.Archived {
				target.RestoredAt = &now
			}
		}
		if err := d.writeOrderLocked(target); err != nil {
			return "", err
		}
		var remaining []domain.OrderItem
		if mode == ImportModeReplace {
			remaining = append([]domain.OrderItem(nil), existing.Items...)
		}
		offset := 0
		if mode == ImportModeAppend {
			offset = len(existing.Items)
		}
		for idx, incoming := range draft.Items {
			item := incoming
			match := -1
			for j, old := range remaining {
				if old.Model == strings.TrimSpace(item.Model) &&
					old.Code == strings.TrimSpace(item.Code) &&
					old.Size == strings.TrimSpace(item.Size) &&
					old.Spec == strings.TrimSpace(item.Spec) &&
					old.Unit == strings.TrimSpace(item.Unit) {
					match = j
					break
				}
			}
			if match == -1 && strings.TrimSpace(item.Code) != "" {
				for j, old := range remaining {
					if old.Produced > 0 || len(old.Allocations) > 0 || len(old.Logs) > 0 {
						continue
					}
					if strings.EqualFold(old.Code, strings.TrimSpace(item.Code)) &&
						(strings.TrimSpace(old.Unit) == "" || strings.TrimSpace(item.Unit) == "" ||
							strings.EqualFold(old.Unit, strings.TrimSpace(item.Unit))) {
						match = j
						break
					}
				}
			}
			if match >= 0 {
				old := remaining[match]
				remaining = append(remaining[:match], remaining[match+1:]...)
				item.ID = old.ID
				item.Produced = old.Produced
				item.Allocations = old.Allocations
				if item.ProductID == nil {
					item.ProductID = old.ProductID
					item.VariantID = old.VariantID
				}
			}
			d.autoMatchOrderItemProductLocked(&item)
			if err := d.writeItemLocked(item, target.ID, offset+idx); err != nil {
				return "", err
			}
		}
		for _, item := range remaining {
			if err := d.removeItemLocked(item.ID, target.ID); err != nil {
				return "", err
			}
		}
		if err := d.touchOrderLocked(target.ID); err != nil {
			return "", err
		}
	} else {
		for idx := range target.Items {
			d.autoMatchOrderItemProductLocked(&target.Items[idx])
		}
		if err := d.saveOrderLocked(target, true, false); err != nil {
			return "", err
		}
	}
	if generate {
		if err := d.generateCardLocked(target); err != nil {
			return "", err
		}
	}
	if template != nil {
		if err := d.saveTemplateLocked(*template); err != nil {
			return "", err
		}
	}
	return target.ID, nil
}
