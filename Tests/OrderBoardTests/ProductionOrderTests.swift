import Foundation
import SQLite3
import Testing
@testable import OrderBoard

private struct P1Path: DatabasePathProvider {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    func databaseURL() -> URL { root.appending(path: "orders.sqlite") }
}

private func withOrders(_ body: (Database, P1Path) throws -> Void) throws {
    let path = P1Path()
    defer { try? FileManager.default.removeItem(at: path.root) }
    try body(Database(path), path)
}

@Test func orderSchemaMigratesP0InPlace() throws {
    let path = P1Path()
    defer { try? FileManager.default.removeItem(at: path.root) }
    try FileManager.default.createDirectory(at: path.root, withIntermediateDirectories: true)
    var raw: OpaquePointer?
    try #require(sqlite3_open(path.databaseURL().path, &raw) == SQLITE_OK)
    let sql = """
        CREATE TABLE production_order_items(id TEXT PRIMARY KEY,order_id TEXT,sku TEXT,item_name TEXT,
            ordered_qty REAL NOT NULL,unit TEXT,due_date REAL,notes TEXT,sort_order INTEGER);
        INSERT INTO production_order_items VALUES('item','order','ABC','M',100,'双',NULL,NULL,0);
        """
    try #require(sqlite3_exec(raw, sql, nil, nil, nil) == SQLITE_OK)
    sqlite3_close(raw)
    let db = try Database(path)
    try db.saveOrder(ProductionOrder(id: "order", po: "PO1"), new: true)
    let reopened = try Database(path)
    #expect(try reopened.snapshot().orders.first?.items.first?.produced == 0)
    try reopened.produce("order", quantities: ["item": 8])
    #expect(try db.snapshot().orders.first?.items.first?.logs.first?.delta == 8)
}

@Test func orderHeaderItemsAndArchive() throws {
    try withOrders { db, _ in
        func current() throws -> ProductionOrder { try #require(db.snapshot().orders.first) }
        try db.saveOrder(ProductionOrder(po: "PO1"), new: true)
        var order = try current()
        order.notes = "急单"
        order.brand = "B"
        try db.saveOrder(order)
        #expect(try current().notes == "急单")
        var line = OrderItem(code: "X1", ordered: 20)
        try db.saveItem(line, in: current())
        line.spec = "M"
        try db.saveItem(line, in: current())
        #expect(try current().items.first?.spec == "M")
        try db.saveItem(line, in: current(), deleting: true)
        #expect(try current().items.isEmpty)
        #expect(throws: BoardError.self) { try db.deleteOrder(current()) }
        for flag in [true, false, true] {
            var archived = try current()
            archived.archived = flag
            try db.saveOrder(archived)
            #expect(try current().archived == flag)
        }
        try db.deleteOrder(current())
        #expect(try db.snapshot().orders.isEmpty)
    }
}

@Test func productionShippingUndoAndRollback() throws {
    try withOrders { db, _ in
        let a = OrderItem(code: "A", ordered: 200), b = OrderItem(code: "B", ordered: 80)
        let order = ProductionOrder(po: "P", items: [a,b])
        func current() throws -> ProductionOrder { try #require(db.snapshot().orders.first) }
        try db.saveOrder(order, new: true)
        #expect(throws: BoardError.self) { try db.produce(order.id, quantities: [a.id: 10, b.id: 81]) }
        #expect(try current().produced == 0)
        try db.produce(order.id, quantities: [a.id: 120, b.id: 80])
        try db.produce(order.id, quantities: [a.id: 25])
        #expect(try current().produced == 225)
        let log = try #require(current().items.first?.logs.first)
        try db.undoProduction(log.id)
        #expect(try current().items.first?.produced == 120)
        #expect(throws: BoardError.self) { try db.undoProduction(log.id) }
        try db.shipStock(current(), itemID: a.id)
        #expect(try current().stock == 80)
        #expect(try current().shipped == 120)
        #expect(throws: BoardError.self) { try db.shipStock(current(), itemID: a.id) }
        let shippedLog = try #require(current().items.first?.logs.first)
        #expect(throws: BoardError.self) { try db.undoProduction(shippedLog.id) }
        try db.produce(order.id, quantities: [a.id: 80])
        try db.shipStock(current(), itemID: a.id)
        try db.shipStock(current(), itemID: b.id)
        #expect(try current().completedAt != nil)
        #expect(try db.snapshot().batches.count == 3)
        var archived = try current()
        archived.archived = true
        try db.saveOrder(archived)
        try db.deleteOrder(current())
        #expect(try db.snapshot().batches.isEmpty)
    }
}

@Test func cardLinksAndBackupCompatibility() throws {
    try withOrders { db, _ in
        let item = OrderItem(code: "Z", ordered: 5.5)
        let order = ProductionOrder(po: "PO2", client: "甲", items: [item])
        try db.saveOrder(order, new: true, generate: true)
        let data = try db.snapshot()
        let board = try #require(data.boards.first { $0.kind == .production })
        let card = try #require(data.cards.first)
        #expect(card.stageID == data.stages.first { $0.boardID == board.id }?.id)
        #expect(data.orders.first?.links.first?.cardID == card.id)
        try db.linkCard(card.id, orderID: order.id, remove: true)
        #expect(try db.snapshot().orders.first?.links.isEmpty == true)
        try db.linkCard(card.id, orderID: order.id)
        try db.produce(order.id, quantities: [item.id: 3.5])
        try db.shipStock(try #require(db.snapshot().orders.first), itemID: item.id)
        try db.saveTemplate(ImportTemplate(client: "甲", mappingJSON: "{}"))
        let original = try db.snapshot()
        let json = try JSONEncoder().encode(original)
        var legacy = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        for key in ["orders","batches","templates"] { legacy.removeValue(forKey: key) }
        let old = try JSONDecoder().decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: legacy))
        try db.restore(from: old)
        #expect(try db.snapshot().orders.isEmpty)
        #expect(try db.snapshot().cards.first?.id == card.id)
        try db.restore(from: JSONDecoder().decode(Snapshot.self, from: json))
        let restored = try db.snapshot()
        #expect(restored.orders == original.orders)
        #expect(restored.batches == original.batches)
        #expect(restored.templates == original.templates)
    }
}

@Test func duplicateImportKeepsHistoryAndTemplate() throws {
    try withOrders { db, path in
        let sheet = ImportSheet(name: "S", rows: [["编号", "件数"], ["A", "10双"]])
        let mapping = OrderMapping(columns: ["型号 / 料号": 0, "订购数": 1])
        let template = try mapping.template(client: "甲", sheet: sheet)
        var draft = OrderImportParser.preview(sheet, mapping)
        draft.po = "123"
        draft.client = "甲"
        func current() throws -> ProductionOrder { try #require(db.snapshot().orders.first) }
        let id = try db.importOrder(draft, existing: nil, mode: .create, template: template, generate: false)
        let saved = try #require(Database(path).snapshot().templates.first)
        #expect(OrderMapping.detect(sheet, template: saved).columns == mapping.columns)
        let item = try #require(draft.items.first)
        try db.produce(id, quantities: [item.id: 2])
        draft.items = [OrderItem(code: "A", ordered: 15, unit: "双")]
        _ = try db.importOrder(draft, existing: current(), mode: .replace, template: template, generate: false)
        #expect(try current().total == 15)
        #expect(try current().items.first?.logs.first?.delta == 2)
        draft.items = [OrderItem(code: "B", ordered: 20)]
        #expect(throws: BoardError.self) {
            _ = try db.importOrder(draft, existing: current(), mode: .replace, template: nil, generate: false)
        }
        #expect(try current().total == 15)
        _ = try db.importOrder(draft, existing: current(), mode: .append, template: nil, generate: false)
        #expect(try current().total == 35)
        #expect(try db.snapshot().templates.count == 1)
    }
}

@Test func csvEncodingsQuotedUnitsAndHeaderDetection() throws {
    try withOrders { _, path in
        let file = path.root.appending(path: "test.csv")
        let csv = "\u{feff}客户：甲\r\nSKU,Description,Qty,Notes\r\nA,\"S,蓝\",\"1,200 PCS\",\"a\"\"b\"\r\nTotal,,1200,\r\n"
        try Data(csv.utf8).write(to: file)
        let sheet = try #require(OrderImportParser.parse(file).first)
        let draft = OrderImportParser.preview(sheet, .detect(sheet))
        #expect(draft.client == "甲")
        #expect(draft.items.count == 1)
        #expect(draft.items.first?.spec == "S,蓝")
        #expect(draft.items.first?.notes == "a\"b")
        #expect(draft.items.first?.unit == "PCS")
        #expect(draft.total == 1200)
        for delimiter in [";", "\t"] {
            let text = "型号\(delimiter)订购数量\nX\(delimiter)800双\n\n合计\(delimiter)800"
            let data = try #require(text.data(using: OrderImportParser.gbk))
            try data.write(to: file)
            let gb = try #require(OrderImportParser.parse(file).first)
            let result = OrderImportParser.preview(gb, .detect(gb))
            #expect(result.total == 800)
            #expect(result.items.first?.unit == "双")
        }
        #expect(OrderImportParser.quantity("-5件") == nil)
    }
}

@Test func excelSheetsMergedRangesAndSerialDates() throws {
    try withOrders { _, path in
        func write(_ name: String, _ body: String) throws {
            let url = path.root.appending(path: "xl/" + name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(body.utf8).write(to: url)
        }
        try write("workbook.xml", """
            <workbook xmlns:r="urn:rel"><sheets><sheet name="订单" r:id="r1"/><sheet name="第二页" r:id="r2"/></sheets></workbook>
            """)
        try write("_rels/workbook.xml.rels", """
            <Relationships><Relationship Id="r1" Target="worksheets/sheet2.xml"/>
            <Relationship Id="r2" Target="/xl/worksheets/sheet1.xml"/></Relationships>
            """)
        try write("sharedStrings.xml", "<sst><si><t>型号</t></si><si><r><t>订购</t></r><r><t>数</t></r></si></sst>")
        try write("worksheets/sheet1.xml", "<worksheet><sheetData><row><c r=\"A1\"><v>2</v></c></row></sheetData></worksheet>")
        try write("worksheets/sheet2.xml", """
            <worksheet><sheetData>
            <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="inlineStr"><is><t>规格</t></is></c>
            <c r="C1" t="s"><v>1</v></c><c r="D1" t="inlineStr"><is><t>交期</t></is></c></row>
            <row r="2"><c r="A2" t="inlineStr"><is><t>ABC</t></is></c><c r="B2"><v>38</v></c>
            <c r="C2"><v>10</v></c><c r="D2"><v>45292</v></c></row>
            <row r="3"><c r="B3"><v>39</v></c><c r="C3"><v>20</v></c></row>
            <row r="4"><c r="A4" t="inlineStr"><is><t>总计</t></is></c><c r="C4"><v>30</v></c></row>
            </sheetData><mergeCells><mergeCell ref="A2:A3"/><mergeCell ref="A4:B4"/></mergeCells></worksheet>
            """)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = path.root
        zip.arguments = ["-qr","sample.xlsx","xl"]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)
        let sheets = try OrderImportParser.parse(path.root.appending(path: "sample.xlsx"))
        #expect(sheets.map(\.name) == ["订单","第二页"])
        let sheet = try #require(sheets.first)
        #expect(sheet.rows.last?.prefix(2) == ["总计","总计"])
        let draft = OrderImportParser.preview(sheet, .detect(sheet))
        #expect(draft.items.map(\.code) == ["ABC","ABC"])
        #expect(draft.total == 30)
        #expect(draft.due == Calendar.current.date(from: DateComponents(year: 2024, month: 1, day: 1)))
    }
}

@Test @MainActor func singleOrderSelectionAndDisclosurePersistence() throws {
    let path = P1Path()
    let suite = "order-test-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: path.root)
    }
    let preferences = AppPreferences(defaults: defaults)
    #expect(preferences.productionExpanded)
    #expect(!preferences.shippingExpanded)
    preferences.productionExpanded = false
    preferences.shippingExpanded = true
    let saved = AppPreferences(defaults: defaults)
    #expect(!saved.productionExpanded)
    #expect(saved.shippingExpanded)
    let store = Store(path, preferences: preferences)
    let a = ProductionOrder(po: "A"), b = ProductionOrder(po: "B")
    try #require(store.change { db in
        try db.saveOrder(a, new: true)
        try db.saveOrder(b, new: true)
    })
    store.selectOrder(a.id)
    #expect(store.selectedOrder?.id == a.id)
    let active = try #require(store.selectedOrder)
    store.archiveOrder(active)
    #expect(store.selectedOrder?.id == b.id)
    let archived = try #require(store.archivedOrders.first)
    store.archiveOrder(archived, restore: true)
    #expect(store.selectedOrder?.id == a.id)
    #expect(store.activeOrders.count == 2)
}

@Test func fractionalStockDoesNotLeavePhantomQuantity() throws {
    try withOrders { db, _ in
        let item = OrderItem(code: "A", ordered: 1.0, unit: "米")
        let order = ProductionOrder(po: "F", items: [item])
        try db.saveOrder(order, new: true)
        try db.produce(order.id, quantities: [item.id: 0.1])
        let current = try #require(db.snapshot().orders.first)
        try db.shipStock(current, itemID: item.id)
        try db.produce(order.id, quantities: [item.id: 0.2])
        let log = try #require(db.snapshot().orders.first?.items.first?.logs.first)
        try db.undoProduction(log.id)
        #expect(try db.snapshot().orders.first?.stock == 0)
        for _ in 0..<9 { try db.produce(order.id, quantities: [item.id: 0.1]) }
        #expect(try db.snapshot().orders.first?.produced == 1)
    }
}
