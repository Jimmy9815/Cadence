import Darwin
import Foundation
import SQLite3

struct BoardError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private struct Row {
    let statement: OpaquePointer
    func string(_ i: Int32) -> String { String(cString: sqlite3_column_text(statement, i)) }
    func number(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
    func optionalDate(_ i: Int32) -> Date? { sqlite3_column_type(statement, i) == SQLITE_NULL ? nil : date(i) }
    func text(_ i: Int32) -> String? { sqlite3_column_type(statement, i) == SQLITE_NULL ? nil : string(i) }
    func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(statement, i)) }
    func date(_ i: Int32) -> Date { Date(timeIntervalSince1970: sqlite3_column_double(statement, i)) }
    func data(_ i: Int32) throws -> Data {
        guard let bytes = sqlite3_column_blob(statement, i) else { throw BoardError("附件书签为空") }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, i)))
    }
}

// A connection stays on its owner's executor. Never share it between tasks.
final class Database {
    private let db: OpaquePointer
    private let url: URL
    private var failure: BoardError { BoardError(String(cString: sqlite3_errmsg(db))) }

    init(_ provider: any DatabasePathProvider = ApplicationSupportPath()) throws {
        url = try provider.databaseURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw BoardError("无法打开数据库 \(url.path)")
        }
        db = handle
        sqlite3_busy_timeout(db, 2500)
        try run("PRAGMA foreign_keys=ON")
        try transaction {
            for sql in Self.schema { try run(sql) }
            let itemColumns = try query("PRAGMA table_info(production_order_items)") { $0.string(1) }
            for column in ["model_name", "size_spec"] where !itemColumns.contains(column) {
                try run("ALTER TABLE production_order_items ADD COLUMN \(column) TEXT NOT NULL DEFAULT ''")
            }
            if !itemColumns.contains("produced_qty") {
                try run("ALTER TABLE production_order_items ADD COLUMN produced_qty REAL NOT NULL DEFAULT 0")
            }
            let boardColumns = try query("PRAGMA table_info(boards)") { $0.string(1) }
            if !boardColumns.contains("kind") {
                try run("ALTER TABLE boards ADD COLUMN kind TEXT NOT NULL DEFAULT 'sample'")
            }
            try run("CREATE INDEX IF NOT EXISTS boards_kind ON boards(kind,sort_order)")
            let columns = try query("PRAGMA table_info(cards)") { $0.string(1) }
            if !columns.contains("brand") {
                try run("ALTER TABLE cards ADD COLUMN brand TEXT NOT NULL DEFAULT ''")
            }
            if !columns.contains("completed_at") {
                try run("ALTER TABLE cards ADD COLUMN completed_at REAL")
                try run("ALTER TABLE cards ADD COLUMN restored_at REAL")
                // Older versions did not record when cards entered the completed stage.
                try run("UPDATE cards SET completed_at=? WHERE column_id IN (SELECT id FROM columns WHERE is_done_column=1) AND is_archived=0", Date())
            }
            try run("""
                INSERT OR IGNORE INTO card_links
                SELECT min(production_card_id,sample_card_id), max(production_card_id,sample_card_id), created_at
                FROM card_sample_links WHERE production_card_id <> sample_card_id ORDER BY created_at,rowid
                """)
            try run("DELETE FROM card_sample_links")
            let fresh = try query("SELECT id FROM boards LIMIT 1") { $0.string(0) }.isEmpty
            if fresh {
                try insert(Board(name: "主看板", order: 0))
            }
            if fresh || !boardColumns.contains("kind") {
                let order = try query("SELECT COALESCE(MAX(sort_order),-1)+1 FROM boards") { $0.int(0) }[0]
                try insert(Board(name: BoardKind.production.label, order: order, kind: .production))
            }
            try run("""
            INSERT INTO default_board(slot,board_id)
            SELECT 1,id FROM boards WHERE NOT EXISTS(SELECT 1 FROM default_board)
            ORDER BY sort_order,rowid LIMIT 1
            """)
        }
    }

    deinit { sqlite3_close(db) }

    private static let schema = [
        "CREATE TABLE IF NOT EXISTS boards(id TEXT PRIMARY KEY,name TEXT NOT NULL,sort_order INTEGER,created_at REAL)",
        """
        CREATE TABLE IF NOT EXISTS default_board(slot INTEGER PRIMARY KEY CHECK(slot=1),
        board_id TEXT NOT NULL REFERENCES boards(id))
        """,
        """
        CREATE TABLE IF NOT EXISTS columns(id TEXT PRIMARY KEY,board_id TEXT REFERENCES boards(id),
        name TEXT NOT NULL,sort_order INTEGER,is_done_column INTEGER,UNIQUE(board_id,id))
        """,
        """
        CREATE TABLE IF NOT EXISTS cards(id TEXT PRIMARY KEY,board_id TEXT NOT NULL,column_id TEXT NOT NULL,
        title TEXT NOT NULL,client_name TEXT,due_date REAL,priority TEXT,tags_json TEXT,notes TEXT,
        is_archived INTEGER,sort_order INTEGER,created_at REAL,updated_at REAL,
        FOREIGN KEY(board_id,column_id) REFERENCES columns(board_id,id))
        """,
        """
        CREATE TABLE IF NOT EXISTS checklist_items(id TEXT PRIMARY KEY,card_id TEXT REFERENCES cards(id)
        ON DELETE CASCADE,title TEXT,is_done INTEGER,sort_order INTEGER)
        """,
        """
        CREATE TABLE IF NOT EXISTS file_attachments(id TEXT PRIMARY KEY,card_id TEXT REFERENCES cards(id)
        ON DELETE CASCADE,display_name TEXT,original_path TEXT,bookmark_data BLOB,is_directory INTEGER,
        is_project_folder INTEGER,created_at REAL)
        """,
        "CREATE TABLE IF NOT EXISTS archive_policy(board_id TEXT PRIMARY KEY REFERENCES boards(id) ON DELETE CASCADE, days INTEGER NOT NULL)",
        """
        CREATE TABLE IF NOT EXISTS card_sample_links(
            production_card_id TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE,
            sample_card_id TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE,
            created_at REAL NOT NULL, PRIMARY KEY(production_card_id,sample_card_id))
        """,
        """
        CREATE TABLE IF NOT EXISTS card_links(
            card_a TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE,
            card_b TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE,
            created_at REAL NOT NULL, PRIMARY KEY(card_a,card_b), CHECK(card_a < card_b))
        """,
        "CREATE INDEX IF NOT EXISTS card_links_b ON card_links(card_b)",
        """
        CREATE TABLE IF NOT EXISTS production_orders(
            id TEXT PRIMARY KEY, po_number TEXT NOT NULL, client_name TEXT NOT NULL, brand TEXT,
            due_date REAL, notes TEXT, archived INTEGER NOT NULL DEFAULT 0, auto_archived INTEGER NOT NULL DEFAULT 0,
            completed_at REAL, restored_at REAL, import_batch_id TEXT, created_at REAL NOT NULL, updated_at REAL NOT NULL)
        """,
        "CREATE INDEX IF NOT EXISTS orders_client_po ON production_orders(client_name,po_number)",
        "CREATE INDEX IF NOT EXISTS orders_due ON production_orders(archived,due_date)",
        "CREATE INDEX IF NOT EXISTS orders_import ON production_orders(import_batch_id)",
        """
        CREATE TABLE IF NOT EXISTS production_order_items(
            id TEXT PRIMARY KEY, order_id TEXT NOT NULL REFERENCES production_orders(id) ON DELETE CASCADE,
            model_name TEXT NOT NULL DEFAULT '', size_spec TEXT NOT NULL DEFAULT '',
            sku TEXT, item_name TEXT, ordered_qty REAL NOT NULL, unit TEXT, due_date REAL, notes TEXT, sort_order INTEGER)
        """,
        """
        CREATE TABLE IF NOT EXISTS production_logs(
            id TEXT PRIMARY KEY, order_id TEXT NOT NULL REFERENCES production_orders(id) ON DELETE CASCADE,
            order_item_id TEXT NOT NULL REFERENCES production_order_items(id) ON DELETE CASCADE,
            delta REAL NOT NULL, logged_at REAL NOT NULL, notes TEXT)
        """,
        "CREATE INDEX IF NOT EXISTS logs_order ON production_logs(order_id,logged_at)",
        "CREATE INDEX IF NOT EXISTS logs_item ON production_logs(order_item_id)",
        "CREATE INDEX IF NOT EXISTS order_items_parent ON production_order_items(order_id,sort_order)",
        "CREATE INDEX IF NOT EXISTS order_items_sku ON production_order_items(sku)",
        """
        CREATE TABLE IF NOT EXISTS shipment_batches(
            id TEXT PRIMARY KEY, batch_number TEXT, client_name TEXT, shipped_at REAL,
            source_file_name TEXT, source_file_hash TEXT, notes TEXT, created_at REAL NOT NULL)
        """,
        "CREATE INDEX IF NOT EXISTS batches_hash ON shipment_batches(source_file_hash)",
        "CREATE INDEX IF NOT EXISTS batches_client ON shipment_batches(client_name,shipped_at)",
        """
        CREATE TABLE IF NOT EXISTS shipment_allocations(
            id TEXT PRIMARY KEY, batch_id TEXT NOT NULL REFERENCES shipment_batches(id) ON DELETE CASCADE,
            order_item_id TEXT NOT NULL REFERENCES production_order_items(id) ON DELETE CASCADE,
            quantity REAL NOT NULL, match_mode TEXT, notes TEXT)
        """,
        "CREATE INDEX IF NOT EXISTS allocations_batch ON shipment_allocations(batch_id)",
        "CREATE INDEX IF NOT EXISTS allocations_item ON shipment_allocations(order_item_id)",
        """
        CREATE TABLE IF NOT EXISTS card_order_links(
            card_id TEXT NOT NULL REFERENCES cards(id) ON DELETE CASCADE,
            order_id TEXT NOT NULL REFERENCES production_orders(id) ON DELETE CASCADE,
            created_at REAL NOT NULL, PRIMARY KEY(card_id,order_id))
        """,
        "CREATE INDEX IF NOT EXISTS order_links_target ON card_order_links(order_id)",
        """
        CREATE TABLE IF NOT EXISTS client_import_templates(
            id TEXT PRIMARY KEY, client_name TEXT NOT NULL, kind TEXT NOT NULL, mapping_json TEXT NOT NULL,
            updated_at REAL NOT NULL, UNIQUE(client_name,kind))
        """,
        "CREATE TABLE IF NOT EXISTS order_archive_policy(slot INTEGER PRIMARY KEY CHECK(slot=1),days INTEGER NOT NULL)",
        "CREATE INDEX IF NOT EXISTS items_parent ON checklist_items(card_id)",
        "CREATE INDEX IF NOT EXISTS files_parent ON file_attachments(card_id)"
    ]

    // Nested operations participate in the caller's transaction.
    func transaction<T>(write: Bool = true, _ body: () throws -> T) throws -> T {
        if sqlite3_get_autocommit(db) == 0 { return try body() }
        try run(write ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try body()
            try run("COMMIT")
            return result
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func run(_ sql: String, _ args: Any?...) throws {
        let _: [Void] = try query(sql, args: args) { _ in () }
    }

    private func query<T>(_ sql: String, args: [Any?] = [], _ read: (Row) throws -> T) throws -> [T] {
        var raw: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &raw, nil) == SQLITE_OK, let s = raw else { throw failure }
        defer { sqlite3_finalize(s) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in args.enumerated() {
            let i = Int32(offset + 1)
            let rc: Int32
            switch value {
            case let v as String: rc = sqlite3_bind_text(s, i, v, -1, copy)
            case let v as Double: rc = sqlite3_bind_double(s, i, v)
            case let v as Int: rc = sqlite3_bind_int64(s, i, Int64(v))
            case let v as Bool: rc = sqlite3_bind_int(s, i, v ? 1 : 0)
            case let v as Date: rc = sqlite3_bind_double(s, i, v.timeIntervalSince1970)
            case let v as Data:
                rc = v.withUnsafeBytes { sqlite3_bind_blob(s, i, $0.baseAddress, Int32($0.count), copy) }
            case nil: rc = sqlite3_bind_null(s, i)
            default: throw BoardError("不支持的字段类型")
            }
            guard rc == SQLITE_OK else { throw failure }
        }
        var result: [T] = []
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW: result.append(try read(Row(statement: s)))
            case SQLITE_DONE: return result
            default: throw failure
            }
        }
    }

    private func insertBoardRow(_ board: Board) throws {
        try run("INSERT INTO boards(id,name,sort_order,created_at,kind) VALUES(?,?,?,?,?)",
                board.id, board.name, board.order, board.created, board.kind.rawValue)
    }

    private func insert(_ board: Board) throws {
        try TextLimit.board.validate(board.name)
        try insertBoardRow(board)
        let first = switch board.kind {
        case .custom: "准备中"
        case .production: "待排产"
        case .sample: "询价/打样"
        }
        for (i, name) in [first, "生产中", "待出货", "已完成"].enumerated() {
            try save(Stage(boardID: board.id, name: name, order: i, done: i == 3))
        }
    }

    func create(_ board: Board) throws { try transaction { try insert(board) } }

    private func defaultBoardID() throws -> String {
        guard let id = try query("SELECT board_id FROM default_board", { $0.string(0) }).first else {
            throw BoardError("找不到默认看板")
        }
        return id
    }

    func setDefault(_ board: Board) throws {
        try run("UPDATE default_board SET board_id=?", board.id)
    }

    func remove(_ board: Board) throws {
        try transaction {
            let productionIDs = try query("SELECT id FROM boards WHERE kind='production'") { $0.string(0) }
            guard productionIDs != [board.id] else { throw BoardError("请至少保留一个量产看板。") }
            guard try defaultBoardID() != board.id else {
                throw BoardError("请先将其他看板设为默认看板。")
            }
            let count = try query("SELECT COUNT(*) FROM boards") { $0.int(0) }[0]
            guard count > 1 else { throw BoardError("请至少保留一个看板。") }
            try run("DELETE FROM cards WHERE board_id=?", board.id)
            try run("DELETE FROM columns WHERE board_id=?", board.id)
            try run("DELETE FROM boards WHERE id=?", board.id)
            guard sqlite3_changes(db) == 1 else { throw BoardError("看板不存在") }
        }
    }

    func rename(_ board: Board, to name: String) throws {
        try TextLimit.board.validate(name)
        try run("UPDATE boards SET name=? WHERE id=?", name, board.id)
    }

    func save(_ stage: Stage) throws {
        try TextLimit.stage.validate(stage.name)
        try run("""
        INSERT INTO columns VALUES(?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name
        """, stage.id, stage.boardID, stage.name, stage.order, stage.done)
    }

    func remove(_ stage: Stage) throws {
        try transaction {
            let doneIDs = try query("SELECT id FROM columns WHERE board_id=? AND is_done_column=1",
                                    args: [stage.boardID]) { $0.string(0) }
            guard doneIDs != [stage.id] else { throw BoardError("请至少保留一个完成阶段。") }
            try run("""
            DELETE FROM columns WHERE id=? AND board_id=?
            AND EXISTS(SELECT 1 FROM columns WHERE board_id=? AND id<>?)
            AND NOT EXISTS(SELECT 1 FROM cards WHERE column_id=?)
            """, stage.id, stage.boardID, stage.boardID, stage.id, stage.id)
            guard sqlite3_changes(db) == 0 else { return }

            // Use the same automatic archive policy as the board.
            let data = try readSnapshot(now: .now)
            let stages = data.stages.filter { $0.boardID == stage.boardID }
            guard stages.contains(where: { $0.id == stage.id }) else { throw BoardError("该阶段已不存在。") }
            guard stages.count > 1 else { throw BoardError("请至少保留一个阶段。") }
            let cards = data.cards.filter { $0.stageID == stage.id }
            let archived = cards.filter(\.archived).count
            let active = cards.count - archived
            let counts = [
                active > 0 ? "\(active) 单进行中" : nil,
                archived > 0 ? "\(archived) 单归档" : nil
            ].compactMap { $0 }.joined(separator: "及 ")
            throw BoardError("该阶段仍有 \(counts)订单，请先移出。")
        }
    }

    // A GUI draft may predate an external CLI edit.
    func applyDraft(_ card: Card, isNew: Bool = false, deleting: Bool = false) throws {
        try transaction {
            let versions = try query("SELECT updated_at FROM cards WHERE id=?", args: [card.id]) { $0.date(0) }
            if isNew {
                guard versions.isEmpty else { throw BoardError("订单已存在，请刷新后重试。") }
            } else {
                guard let version = versions.first else { throw BoardError("原订单已被删除，无法保存修改。") }
                guard version == card.updated else { throw BoardError("订单已被修改，请重新打开订单后再操作。") }
            }
            if deleting { try delete(card) } else { try save(card) }
        }
    }

    func setArchiveDays(_ days: Int, boardID: String) throws {
        guard Board.archivePeriods.contains(days) else { throw BoardError("无效的归档周期") }
        try run("INSERT OR REPLACE INTO archive_policy(board_id,days) VALUES(?,?)", boardID, days)
    }

    func save(_ c: Card, now: Date = .now) throws {
        guard !c.title.trimmed.isEmpty else { throw BoardError("请输入订单名称") }
        try transaction {
            let previous = try query("SELECT title,client_name,brand,tags_json FROM cards WHERE id=?", args: [c.id]) { r in
                (title: r.string(0), client: r.string(1), brand: r.string(2),
                 tags: try JSONDecoder().decode([String].self, from: Data(r.string(3).utf8)))
            }.first
            let previousItems = previous == nil ? [:] : Dictionary(
                uniqueKeysWithValues: try query("SELECT id,title FROM checklist_items WHERE card_id=?", args: [c.id]) {
                    ($0.string(0), $0.string(1))
                }
            )
            if previous?.title != c.title { try TextLimit.order.validate(c.title) }
            let previousTags = Set(previous?.tags ?? [])
            for tag in c.tags where !previousTags.contains(tag) { try TextLimit.tag.validate(tag) }
            for item in c.items where previousItems[item.id] != item.title { try TextLimit.item.validate(item.title) }
            if previous?.client != c.client, !OrderNameLimit.allows(c.client) {
                throw BoardError("客户名称不能超过 \(OrderNameLimit.bytes) 字节")
            }
            if previous?.brand != c.brand, !OrderNameLimit.allows(c.brand) {
                throw BoardError("品牌名称不能超过 \(OrderNameLimit.bytes) 字节")
            }
            let done = try query("SELECT is_done_column FROM columns WHERE id=?", args: [c.stageID]) { $0.int(0) }.first == 1
            let completion = try query("SELECT completed_at FROM cards WHERE id=? AND completed_at IS NOT NULL",
                                       args: [c.id]) { $0.date(0) }.first
            let completedAt = done ? (completion ?? now) : nil
            let restoredAt = done && completion != nil && !c.archived ? c.restoredAt : nil
            try writeCard(c, updated: now, completedAt: completedAt, restoredAt: restoredAt)
            try syncLinks(c, now: now)
        }
    }

    private func writeCard(_ c: Card, updated: Date, completedAt: Date?, restoredAt: Date?) throws {
        let tags = String(decoding: try JSONEncoder().encode(c.tags), as: UTF8.self)
        try run("""
        INSERT INTO cards (id,board_id,column_id,title,client_name,due_date,priority,tags_json,
            notes,is_archived,sort_order,created_at,updated_at,brand,completed_at,restored_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET column_id=excluded.column_id,title=excluded.title,
        client_name=excluded.client_name,brand=excluded.brand,due_date=excluded.due_date,priority=excluded.priority,
        tags_json=excluded.tags_json,notes=excluded.notes,is_archived=excluded.is_archived,
        sort_order=excluded.sort_order,updated_at=excluded.updated_at,
        completed_at=excluded.completed_at,restored_at=excluded.restored_at
        """, c.id, c.boardID, c.stageID, c.title, c.client, c.due, c.priority.rawValue,
                tags, c.notes, c.archived && !c.autoArchived, c.order, c.created, updated, c.brand, completedAt, restoredAt)
        try run("DELETE FROM checklist_items WHERE card_id=?", c.id)
        try run("DELETE FROM file_attachments WHERE card_id=?", c.id)
        for (i, item) in c.items.enumerated() {
            try run("INSERT INTO checklist_items VALUES(?,?,?,?,?)", item.id, c.id, item.title, item.done, i)
        }
        for f in c.files {
            try run("INSERT INTO file_attachments VALUES(?,?,?,?,?,?,?,?)", f.id, c.id, f.name,
                    f.path, f.bookmark, f.directory, f.project, f.created)
        }
    }

    private func syncLinks(_ card: Card, now: Date) throws {
        let existing = Set(try query("""
            SELECT card_b FROM card_links WHERE card_a=?
            UNION ALL SELECT card_a FROM card_links WHERE card_b=?
            """, args: [card.id, card.id]) { $0.string(0) })
        let desired = Set(card.linkedCardIDs)
        for id in existing.subtracting(desired) {
            try run("DELETE FROM card_links WHERE card_a=min(?,?) AND card_b=max(?,?)",
                    card.id, id, card.id, id)
        }
        var seen = existing
        for id in card.linkedCardIDs where id != card.id && seen.insert(id).inserted {
            // The other card may have been deleted while this draft was open.
            try run("""
                INSERT INTO card_links SELECT min(?,id),max(?,id),? FROM cards WHERE id=?
                """, card.id, card.id, now, id)
        }
    }

    func delete(_ card: Card) throws { try run("DELETE FROM cards WHERE id=?", card.id) }

    // Library maintenance must not touch updated_at, or open editor drafts reject the save.
    func removeTag(_ name: String) throws {
        try transaction {
            let rows = try query("SELECT id,tags_json FROM cards") { ($0.string(0), $0.string(1)) }
            for (id, json) in rows {
                let tags = try JSONDecoder().decode([String].self, from: Data(json.utf8))
                let kept = tags.filter { $0.localizedCaseInsensitiveCompare(name) != .orderedSame }
                guard kept.count != tags.count else { continue }
                let encoded = String(decoding: try JSONEncoder().encode(kept), as: UTF8.self)
                try run("UPDATE cards SET tags_json=? WHERE id=?", encoded, id)
            }
        }
    }

    func removeClient(_ name: String) throws { try clearNames(name, column: "client_name") }

    func removeBrand(_ name: String) throws { try clearNames(name, column: "brand") }

    private func clearNames(_ name: String, column: String) throws {
        let target = name.trimmed
        guard !target.isEmpty else { return }
        try transaction {
            let rows = try query("SELECT id,\(column) FROM cards") { ($0.string(0), $0.string(1)) }
            let fields = column == "client_name" ? "client_name='', brand=''" : "brand=''"
            for (id, value) in rows where value.trimmed == target {
                try run("UPDATE cards SET \(fields) WHERE id=?", id)
            }
        }
    }

    // Hold the writer lock across backup and restore. The backup API needs a separate reader.
    private func backupBeforeRestore() throws {
        let temporary = url.deletingLastPathComponent().appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try backup(to: temporary)
        let destination = url.appendingPathExtension("bak")
        guard Darwin.rename(temporary.path, destination.path) == 0 else {
            throw BoardError("无法保存数据库备份，已取消恢复。")
        }
    }

    private func backup(to target: URL) throws {
        var reader, writer: OpaquePointer?
        defer { sqlite3_close(reader); sqlite3_close(writer) }
        let error = BoardError("数据库备份失败，已取消恢复。")
        guard sqlite3_open_v2(url.path, &reader, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_open(target.path, &writer) == SQLITE_OK,
              let copy = sqlite3_backup_init(writer, "main", reader, "main") else { throw error }
        let result = sqlite3_backup_step(copy, -1)
        guard sqlite3_backup_finish(copy) == SQLITE_OK, result == SQLITE_DONE else { throw error }
    }

    func restore(from snapshot: Snapshot) throws {
        try restore(from: snapshot, keepingBackup: false)
    }

    func restore(from snapshot: Snapshot, keepingBackup: Bool) throws {
        try snapshot.validateBackup()
        try transaction {
            if keepingBackup { try backupBeforeRestore() }
            // Cards and boards cascade to checklist items, attachments, card links and policies.
            try run("DELETE FROM production_orders")
            try run("DELETE FROM shipment_batches")
            try run("DELETE FROM client_import_templates")
            try run("DELETE FROM default_board")
            try run("DELETE FROM cards")
            try run("DELETE FROM columns")
            try run("DELETE FROM boards")
            for board in snapshot.boards {
                try insertBoardRow(board)
                try setArchiveDays(board.archiveDays, boardID: board.id)
            }
            try run("INSERT INTO default_board(slot,board_id) VALUES(1,?)",
                    snapshot.defaultBoardID ?? snapshot.boards[0].id)
            for stage in snapshot.stages {
                try run("INSERT INTO columns VALUES(?,?,?,?,?)", stage.id, stage.boardID,
                        stage.name, stage.order, stage.done)
            }
            for card in snapshot.cards {
                try writeCard(card, updated: card.updated, completedAt: card.completedAt, restoredAt: card.restoredAt)
            }
            for batch in snapshot.batches { try insertBatch(batch) }
            for template in snapshot.templates { try saveTemplate(template) }
            for order in snapshot.orders {
                try writeOrder(order)
                for (index, item) in order.items.enumerated() {
                    try writeItem(item, order.id, index)
                    for log in item.logs { try insertLog(log, order.id, item.id) }
                    for allocation in item.allocations { try allocate(allocation, item.id) }
                }
                for link in order.links { try insertLink(link, order.id) }
            }
            for card in snapshot.cards {
                for id in card.linkedCardIDs {
                    try run("INSERT OR IGNORE INTO card_links VALUES(min(?,?),max(?,?),?)",
                            card.id, id, card.id, id, card.updated)
                }
            }
        }
    }

    func dataVersion() throws -> Int {
        try query("PRAGMA data_version") { $0.int(0) }[0]
    }

    func snapshot(now: Date = .now) throws -> Snapshot {
        try transaction(write: false) { try readSnapshot(now: now) }
    }

    private func readSnapshot(now: Date) throws -> Snapshot {
        let boards = try query("SELECT b.id,b.name,b.sort_order,b.created_at,COALESCE(p.days,30),b.kind FROM boards b LEFT JOIN archive_policy p ON p.board_id=b.id ORDER BY b.sort_order,b.rowid") {
            guard let kind = BoardKind(rawValue: $0.string(5)) else { throw BoardError("看板类型无效") }
            return Board(id: $0.string(0), name: $0.string(1), order: $0.int(2), created: $0.date(3), archiveDays: $0.int(4), kind: kind)
        }
        let stages = try query("SELECT * FROM columns ORDER BY (SELECT rowid FROM boards WHERE id=columns.board_id),sort_order,rowid") {
            Stage(id: $0.string(0), boardID: $0.string(1), name: $0.string(2), order: $0.int(3), done: $0.int(4) != 0)
        }
        let periods = Dictionary(uniqueKeysWithValues: boards.map { ($0.id, $0.archiveDays) })
        let cards = try query("""
        SELECT id,board_id,column_id,title,client_name,due_date,priority,tags_json,notes,is_archived,
               sort_order,created_at,updated_at,brand,completed_at,restored_at
        FROM cards ORDER BY sort_order,created_at DESC
        """) { r in
            guard let priority = Priority(rawValue: r.string(6)) else { throw BoardError("优先级无效") }
            var card = Card(id: r.string(0), boardID: r.string(1), stageID: r.string(2), title: r.string(3),
                        client: r.string(4), brand: r.string(13), due: sqlite3_column_type(r.statement, 5) == SQLITE_NULL ? nil : r.date(5),
                        priority: priority, tags: try JSONDecoder().decode([String].self, from: Data(r.string(7).utf8)),
                        notes: r.string(8), archived: r.int(9) != 0, order: r.int(10), created: r.date(11), updated: r.date(12),
                        completedAt: sqlite3_column_type(r.statement, 14) == SQLITE_NULL ? nil : r.date(14),
                        restoredAt: sqlite3_column_type(r.statement, 15) == SQLITE_NULL ? nil : r.date(15))
            card.applyArchivePolicy(days: periods[card.boardID] ?? 30, now: now)
            return card
        }
        var result = Snapshot(boards: boards, defaultBoardID: try defaultBoardID(), stages: stages, cards: cards)
        let indices = Dictionary(uniqueKeysWithValues: cards.enumerated().map { ($1.id, $0) })
        let _: [Void] = try query("SELECT card_a,card_b FROM card_links ORDER BY created_at,rowid") { r in
            if let i = indices[r.string(0)] {
                result.cards[i].linkedCardIDs.append(r.string(1))
            }
            if let j = indices[r.string(1)] {
                result.cards[j].linkedCardIDs.append(r.string(0))
            }
        }
        let _: [Void] = try query("SELECT * FROM checklist_items ORDER BY sort_order") { r in
            if let i = indices[r.string(1)] {
                result.cards[i].items.append(CheckItem(id: r.string(0), title: r.string(2), done: r.int(3) != 0))
            }
        }
        let _: [Void] = try query("SELECT * FROM file_attachments ORDER BY created_at") { r in
            if let i = indices[r.string(1)] {
                result.cards[i].files.append(try Attachment(id: r.string(0), name: r.string(2), path: r.string(3),
                    bookmark: r.data(4), directory: r.int(5) != 0, project: r.int(6) != 0, created: r.date(7)))
            }
        }
        try readOrders(into: &result)
        return result
    }
}

extension Database {
    private func readOrders(into result: inout Snapshot) throws {
        result.batches = try query("SELECT * FROM shipment_batches ORDER BY shipped_at DESC,rowid DESC") {
            ShipmentBatch(id: $0.string(0), number: $0.text(1) ?? "", client: $0.text(2) ?? "",
                          shippedAt: $0.optionalDate(3), sourceName: $0.text(4), sourceHash: $0.text(5),
                          notes: $0.text(6) ?? "", created: $0.date(7))
        }
        result.templates = try query("SELECT * FROM client_import_templates") {
            ImportTemplate(id: $0.string(0), client: $0.string(1), kind: $0.string(2),
                           mappingJSON: $0.string(3), updated: $0.date(4))
        }
        let logs = try query("SELECT * FROM production_logs ORDER BY logged_at DESC,rowid DESC") {
            ($0.string(2), ProductionLog(id: $0.string(0), delta: $0.number(3),
                                        loggedAt: $0.date(4), notes: $0.text(5) ?? ""))
        }
        let allocations = try query("SELECT * FROM shipment_allocations ORDER BY rowid") {
            ($0.string(2), ShipmentAllocation(id: $0.string(0), batchID: $0.string(1), quantity: $0.number(3),
                                             mode: $0.text(4) ?? "", notes: $0.text(5) ?? ""))
        }
        let history = Dictionary(grouping: logs, by: { $0.0 })
        let shipments = Dictionary(grouping: allocations, by: { $0.0 })
        let rows = try query("""
            SELECT id,order_id,sku,item_name,ordered_qty,unit,due_date,notes,produced_qty,model_name,size_spec
            FROM production_order_items ORDER BY sort_order,rowid
            """) { r in
            let id = r.string(0)
            return (r.string(1), OrderItem(id: id, model: r.string(9), code: r.text(2) ?? "",
                size: r.string(10), spec: r.text(3) ?? "",
                ordered: r.number(4), unit: r.text(5) ?? "", due: r.optionalDate(6), notes: r.text(7) ?? "",
                produced: r.number(8), logs: history[id]?.map { $0.1 } ?? [],
                allocations: shipments[id]?.map { $0.1 } ?? []))
        }
        let items = Dictionary(grouping: rows, by: { $0.0 })
        let pairs = try query("SELECT * FROM card_order_links ORDER BY created_at") {
            ($0.string(1), CardOrderLink(cardID: $0.string(0), created: $0.date(2)))
        }
        let links = Dictionary(grouping: pairs, by: { $0.0 })
        result.orders = try query("SELECT * FROM production_orders ORDER BY created_at DESC,rowid DESC") { r in
            let id = r.string(0)
            return ProductionOrder(id: id, po: r.string(1), client: r.string(2), brand: r.text(3) ?? "",
                due: r.optionalDate(4), notes: r.text(5) ?? "", archived: r.int(6) != 0,
                autoArchived: r.int(7) != 0, completedAt: r.optionalDate(8), restoredAt: r.optionalDate(9),
                importBatchID: r.text(10), created: r.date(11), updated: r.date(12),
                items: items[id]?.map { $0.1 } ?? [], links: links[id]?.map { $0.1 } ?? [])
        }
    }

    private func writeOrder(_ o: ProductionOrder) throws {
        guard !o.po.trimmed.isEmpty else { throw BoardError("请填写订单名称。") }
        try run("""
            INSERT INTO production_orders VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET po_number=excluded.po_number,client_name=excluded.client_name,
            brand=excluded.brand,due_date=excluded.due_date,notes=excluded.notes,archived=excluded.archived,
            auto_archived=excluded.auto_archived,restored_at=excluded.restored_at,
            import_batch_id=excluded.import_batch_id,updated_at=excluded.updated_at
            """, o.id, o.po.trimmed, o.client.trimmed, o.brand.trimmed, o.due, o.notes, o.archived,
            o.autoArchived, o.completedAt, o.restoredAt, o.importBatchID, o.created, o.updated)
    }

    private func writeItem(_ i: OrderItem, _ orderID: String, _ position: Int) throws {
        try i.validate()
        try run("""
            INSERT INTO production_order_items(id,order_id,sku,item_name,ordered_qty,unit,due_date,notes,sort_order,produced_qty,model_name,size_spec)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
            model_name=excluded.model_name,size_spec=excluded.size_spec,sku=excluded.sku,item_name=excluded.item_name,
            ordered_qty=excluded.ordered_qty,unit=excluded.unit,due_date=excluded.due_date,notes=excluded.notes,
            sort_order=excluded.sort_order WHERE order_id=excluded.order_id AND produced_qty=excluded.produced_qty
            """, i.id, orderID, i.code.trimmed, i.spec.trimmed, i.ordered, i.unit.trimmed, i.due, i.notes, position, i.produced,
            i.model.trimmed, i.size.trimmed)
        try requireChange()
    }

    private func requireChange() throws {
        guard sqlite3_changes(db) == 1 else { throw BoardError("数据已变化，请刷新后重试。") }
    }

    private func checkVersion(_ o: ProductionOrder) throws {
        let current = try query("SELECT updated_at FROM production_orders WHERE id=?", args: [o.id]) { $0.date(0) }
        guard current.first == o.updated else { throw BoardError("订单已变化，请重新打开。") }
    }

    private func touch(_ id: String) throws {
        try run("""
            UPDATE production_orders SET updated_at=?,completed_at=CASE
            WHEN EXISTS(SELECT 1 FROM production_order_items WHERE order_id=?)
            AND NOT EXISTS(SELECT 1 FROM production_order_items i WHERE i.order_id=?
            AND ordered_qty > COALESCE((SELECT SUM(quantity) FROM shipment_allocations WHERE order_item_id=i.id),0)+1e-9)
            THEN COALESCE(completed_at,?) END WHERE id=?
            """, Date(), id, id, Date(), id)
        try requireChange()
    }

    func saveOrder(_ order: ProductionOrder, new: Bool = false, generate: Bool = false) throws {
        try transaction {
            if new {
                guard try query("SELECT id FROM production_orders WHERE id=?", args: [order.id], { $0.string(0) }).isEmpty
                    else { throw BoardError("该订单已存在。") }
            } else { try checkVersion(order) }
            try writeOrder(order)
            if new {
                for (index, item) in order.items.enumerated() { try writeItem(item, order.id, index) }
            }
            if generate { try generateCard(order) }
            try touch(order.id)
        }
    }

    func saveItem(_ item: OrderItem, in order: ProductionOrder, deleting: Bool = false) throws {
        try transaction {
            try checkVersion(order)
            if deleting {
                try removeItem(item.id, order.id)
            } else {
                let index = order.items.firstIndex { $0.id == item.id } ?? order.items.count
                try writeItem(item, order.id, index)
            }
            try touch(order.id)
        }
    }

    private func removeItem(_ id: String, _ orderID: String) throws {
        try run("""
            DELETE FROM production_order_items WHERE id=? AND order_id=? AND produced_qty=0
            AND NOT EXISTS(SELECT 1 FROM shipment_allocations WHERE order_item_id=?)
            AND NOT EXISTS(SELECT 1 FROM production_logs WHERE order_item_id=?)
            """, id, orderID, id, id)
        guard sqlite3_changes(db) == 1 else { throw BoardError("无法移除已有流水的明细，请保留该行或另建新单。") }
    }

    func deleteOrder(_ order: ProductionOrder) throws {
        try transaction {
            try checkVersion(order)
            try run("""
                DELETE FROM shipment_batches WHERE id IN (
                    SELECT batch_id FROM shipment_allocations a JOIN production_order_items i ON i.id=a.order_item_id
                    WHERE i.order_id=?)
                AND NOT EXISTS (SELECT 1 FROM shipment_allocations a JOIN production_order_items i ON i.id=a.order_item_id
                    WHERE a.batch_id=shipment_batches.id AND i.order_id<>?)
                """, order.id, order.id)
            try run("DELETE FROM production_orders WHERE id=? AND archived=1", order.id)
            try requireChange()
        }
    }

    private func insertLog(_ l: ProductionLog, _ order: String, _ item: String) throws {
        try run("INSERT INTO production_logs VALUES(?,?,?,?,?,?)", l.id, order, item, l.delta, l.loggedAt, l.notes)
    }

    func produce(_ orderID: String, quantities: [String: Double]) throws {
        try transaction {
            guard !quantities.isEmpty else { throw BoardError("请输入产量。") }
            for (id, delta) in quantities {
                guard delta.isFinite, delta > 0 else { throw BoardError("产量须为正数。") }
                try run("""
                    UPDATE production_order_items SET produced_qty=CASE
                    WHEN abs(ordered_qty-(produced_qty+?)) < 1e-9 THEN ordered_qty ELSE produced_qty+? END
                    WHERE id=? AND order_id=? AND produced_qty<ordered_qty AND produced_qty+?<=ordered_qty+1e-9
                    AND EXISTS (SELECT 1 FROM production_orders WHERE id=? AND archived=0)
                    """, delta, delta, id, orderID, delta, orderID)
                guard sqlite3_changes(db) == 1 else { throw BoardError("新增产量超过待产数量或明细不存在。") }
                try insertLog(ProductionLog(delta: delta), orderID, id)
            }
            try touch(orderID)
        }
    }

    func undoProduction(_ logID: String) throws {
        try transaction {
            guard let (order, item, delta) = try query(
                "SELECT order_id,order_item_id,delta FROM production_logs WHERE id=?", args: [logID],
                { ($0.string(0), $0.string(1), $0.number(2)) }).first else { throw BoardError("记录已撤销。") }
            try run("""
                WITH stock AS (SELECT COALESCE(SUM(quantity),0) AS shipped FROM shipment_allocations WHERE order_item_id=?)
                UPDATE production_order_items SET produced_qty=CASE
                    WHEN abs(produced_qty-?-(SELECT shipped FROM stock)) < 1e-9 THEN (SELECT shipped FROM stock)
                    ELSE produced_qty-? END
                WHERE id=? AND order_id=? AND produced_qty-?+1e-9 >= (SELECT shipped FROM stock)
                """, item, delta, delta, item, order, delta)
            guard sqlite3_changes(db) == 1 else { throw BoardError("撤销后产量将低于已出货量。") }
            try run("DELETE FROM production_logs WHERE id=?", logID)
            try touch(order)
        }
    }

    private func insertBatch(_ b: ShipmentBatch) throws {
        try run("INSERT INTO shipment_batches VALUES(?,?,?,?,?,?,?,?)", b.id, b.number, b.client,
                b.shippedAt, b.sourceName, b.sourceHash, b.notes, b.created)
    }

    private func allocate(_ a: ShipmentAllocation, _ item: String) throws {
        try run("INSERT INTO shipment_allocations VALUES(?,?,?,?,?,?)", a.id, a.batchID, item, a.quantity, a.mode, a.notes)
    }

    func undoShipment(_ batchID: String, in order: ProductionOrder) throws {
        try transaction {
            try checkVersion(order)
            // A shared batch must never remove allocations hidden from this order's dialog.
            let owners = try query("""
                SELECT DISTINCT i.order_id FROM shipment_allocations a
                JOIN production_order_items i ON i.id=a.order_item_id WHERE a.batch_id=?
                """, args: [batchID]) { $0.string(0) }
            guard owners == [order.id], order.batchIDs.contains(batchID) else {
                throw BoardError("批次已撤销或涉及其他订单，无法单独撤销。")
            }
            try run("DELETE FROM shipment_batches WHERE id=?", batchID)
            try requireChange()
            try touch(order.id)
        }
    }

    func importShipment(_ batch: ShipmentBatch,
                        allocations: [(itemID: String, quantity: Double, mode: String, notes: String)],
                        in order: ProductionOrder, autoProduce: Bool) throws {
        try importShipments(batch, allocations: allocations.map { (order.id, $0.itemID, $0.quantity, $0.mode, $0.notes) },
                            orders: [order], autoProduce: autoProduce)
    }

    func importShipments(_ template: ShipmentBatch,
                         allocations: [(orderID: String, itemID: String, quantity: Double, mode: String, notes: String)],
                         orders: [ProductionOrder], autoProduce: Bool) throws {
        try transaction {
            guard !allocations.isEmpty else { throw BoardError("请选择出货明细。") }
            var groups = Dictionary(grouping: allocations, by: \.orderID)
            for order in orders {
                guard let lines = groups.removeValue(forKey: order.id) else { continue }
                try checkVersion(order)
                guard !order.archived else { throw BoardError("归档订单不能导入出货。") }
                var batch = template
                if order.id != allocations.first?.orderID { batch.id = UUID().uuidString }
                batch.client = order.client
                var totals: [String: Double] = [:]
                for line in lines {
                    guard line.quantity.isFinite, line.quantity > 0 else { throw BoardError("出货数量须为正数。") }
                    totals[line.itemID, default: 0] += line.quantity
                }
                for (id, quantity) in totals {
                    guard let (ordered, produced, shipped) = try query("""
                        SELECT ordered_qty,produced_qty,COALESCE(SUM(quantity),0) FROM production_order_items i
                        JOIN production_orders o ON o.id=i.order_id
                        LEFT JOIN shipment_allocations a ON a.order_item_id=i.id
                        WHERE i.id=? AND i.order_id=? AND o.archived=0 GROUP BY i.id
                        """, args: [id, order.id], { ($0.number(0), $0.number(1), $0.number(2)) }).first else {
                        throw BoardError("明细不属于当前订单或订单已归档。")
                    }
                    let total = shipped + quantity
                    guard total.isFinite, total <= ordered + 1e-9 else {
                        throw BoardError("累计出货量超过订购数量，请核对欠货量。")
                    }
                    if total > produced + 1e-9 {
                        guard autoProduce else { throw BoardError("现货不足，请先录入产量或勾选自动补齐。") }
                        let target = abs(ordered - total) <= 1e-9 ? ordered : total
                        try run("UPDATE production_order_items SET produced_qty=? WHERE id=?", target, id)
                        try requireChange()
                        try insertLog(ProductionLog(delta: target - produced, notes: "出货导入自动补齐 · \(batch.number)"),
                                      order.id, id)
                    }
                }
                try insertBatch(batch)
                for line in lines {
                    try allocate(ShipmentAllocation(batchID: batch.id, quantity: line.quantity,
                                                    mode: line.mode, notes: line.notes), line.itemID)
                }
                try touch(order.id)
            }
            guard groups.isEmpty else { throw BoardError("出货明细包含未知订单。") }
        }
    }

    func shipStock(_ order: ProductionOrder, itemID: String) throws {
        try transaction {
            try checkVersion(order)
            let stock = try query("""
                SELECT produced_qty-COALESCE(SUM(quantity),0) FROM production_order_items i
                LEFT JOIN shipment_allocations a ON a.order_item_id=i.id WHERE i.id=? AND i.order_id=? GROUP BY i.id
                """, args: [itemID, order.id]) { $0.number(0) }.first ?? 0
            guard stock > 0, !order.archived else { throw BoardError("暂无可发现货。") }
            guard let item = order.items.first(where: { $0.id == itemID }),
                  abs(item.stock - stock) < 1e-9 else { throw BoardError("现货数量已变化，请重新确认。") }
            let batch = ShipmentBatch(number: "SH-" + UUID().uuidString.prefix(8), client: order.client, shippedAt: .now)
            try insertBatch(batch)
            try allocate(ShipmentAllocation(batchID: batch.id, quantity: stock), itemID)
            try touch(order.id)
        }
    }

    private func insertLink(_ link: CardOrderLink, _ order: String) throws {
        try run("INSERT INTO card_order_links VALUES(?,?,?)", link.cardID, order, link.created)
    }

    func linkCard(_ cardID: String, orderID: String, remove: Bool = false) throws {
        try transaction {
            if remove {
                try run("DELETE FROM card_order_links WHERE card_id=? AND order_id=?", cardID, orderID)
            } else {
                try run("""
                    INSERT INTO card_order_links SELECT c.id,?,? FROM cards c JOIN boards b ON b.id=c.board_id
                    WHERE c.id=? AND b.kind='production'
                    """, orderID, Date(), cardID)
            }
            try requireChange()
            try touch(orderID)
        }
    }

    func completeLinkedCards(for orderID: String, now: Date = .now) throws -> Int {
        try transaction {
            let data = try snapshot(now: now)
            guard let order = data.orders.first(where: { $0.id == orderID }) else {
                throw BoardError("订单不存在")
            }
            guard order.isFullyShipped else {
                throw BoardError("订单尚未出齐，无法联动完成关联卡片。")
            }
            var moved = 0
            for var card in data.pendingLinkedCards(for: order) {
                guard let done = data.stages.first(where: { $0.boardID == card.boardID && $0.done }) else { continue }
                card.stageID = done.id
                try save(card, now: now)
                moved += 1
            }
            return moved
        }
    }

    func generateCard(_ order: ProductionOrder) throws {
        try transaction {
            guard let (board, stage) = try query("""
                SELECT b.id,c.id FROM boards b JOIN columns c ON c.board_id=b.id
                WHERE b.kind='production' ORDER BY b.sort_order,b.rowid,c.sort_order,c.rowid LIMIT 1
                """, { ($0.string(0), $0.string(1)) }).first else { throw BoardError("请先创建量产看板。") }
            let card = Card(boardID: board, stageID: stage, title: order.po.trimmed, client: order.client,
                            brand: order.brand, due: order.due, notes: order.notes)
            try save(card)
            try linkCard(card.id, orderID: order.id)
        }
    }

    func saveTemplate(_ t: ImportTemplate) throws {
        try run("""
            INSERT INTO client_import_templates VALUES(?,?,?,?,?) ON CONFLICT(client_name,kind)
            DO UPDATE SET mapping_json=excluded.mapping_json,updated_at=excluded.updated_at
            """, t.id, t.client, t.kind, t.mappingJSON, t.updated)
    }
}

enum OrderImportMode: String, CaseIterable {
    case replace = "覆盖更新", append = "追加明细", create = "另建新单"
}

extension Database {
    func importOrder(_ draft: ProductionOrder, existing: ProductionOrder?, mode: OrderImportMode,
                     template: ImportTemplate?, generate: Bool) throws -> String {
        try transaction {
            guard !draft.items.isEmpty else { throw BoardError("没有可导入的明细。") }
            var target = draft
            target.importBatchID = UUID().uuidString
            if let existing, mode != .create {
                try checkVersion(existing)
                target.id = existing.id
                target.created = existing.created
                target.notes = existing.notes
                target.restoredAt = existing.archived ? Date() : existing.restoredAt
                if mode == .append {
                    target = existing
                    target.archived = false
                    target.autoArchived = false
                    target.importBatchID = UUID().uuidString
                    if existing.archived { target.restoredAt = .now }
                }
                try writeOrder(target)
                var remaining = mode == .replace ? existing.items : []
                let offset = mode == .append ? existing.items.count : 0
                for (index, incoming) in draft.items.enumerated() {
                    var item = incoming
                    // Preserve foreign keys and history when replacing the same line.
                    let match = remaining.firstIndex(where: {
                        $0.model == item.model.trimmed && $0.code == item.code.trimmed &&
                        $0.size == item.size.trimmed && $0.spec == item.spec.trimmed && $0.unit == item.unit.trimmed
                    }) ?? (!item.code.trimmed.isEmpty ? remaining.firstIndex(where: {
                        $0.code.caseInsensitiveCompare(item.code.trimmed) == .orderedSame &&
                        ($0.unit.trimmed.isEmpty || item.unit.trimmed.isEmpty || $0.unit.caseInsensitiveCompare(item.unit.trimmed) == .orderedSame)
                    }) : nil)
                    if let match {
                        let old = remaining.remove(at: match)
                        item.id = old.id
                        item.produced = old.produced
                        item.allocations = old.allocations
                    }
                    try writeItem(item, target.id, offset + index)
                }
                for item in remaining { try removeItem(item.id, target.id) }
                try touch(target.id)
            } else {
                try saveOrder(target, new: true)
            }
            if generate { try generateCard(target) }
            if let template { try saveTemplate(template) }
            return target.id
        }
    }
}
