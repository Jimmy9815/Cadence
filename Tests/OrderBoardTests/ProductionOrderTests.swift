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
    let order = try #require(reopened.snapshot().orders.first)
    var item = try #require(order.items.first)
    #expect(item.produced == 0 && item.model.isEmpty && item.size.isEmpty)
    #expect(item.displayModel == "ABC" && item.displaySpecDetail == "M")
    item.model = "FX1 后胸壳"
    item.size = "XL"
    try reopened.saveItem(item, in: order)
    #expect(try Database(path).snapshot().orders.first?.items.first == item)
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
        var line = OrderItem(model: "FX1", code: "X1", size: "L", ordered: 20)
        try db.saveItem(line, in: current())
        #expect(try current().items.first == line)
        line.size = "XL"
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
        #expect(draft.items.map(\.model) == ["ABC","ABC"])
        #expect(draft.total == 30)
        #expect(draft.due == Calendar.current.date(from: DateComponents(year: 2024, month: 1, day: 1)))
    }
}

@Test @MainActor func singleOrderSelectionAndArchive() throws {
    let path = P1Path()
    let suite = "order-test-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: path.root)
    }
    let preferences = AppPreferences(defaults: defaults)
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

@Test @MainActor func protectsLastProductionBoardAndRepairsSelection() throws {
    let path = P1Path()
    defer { try? FileManager.default.removeItem(at: path.root) }
    let store = Store(path)
    let original = try #require(store.boards.first { $0.kind == .production })
    #expect(store.isLastProductionBoard(original))
    let db = try Database(path)
    var stale = original
    stale.kind = .custom
    #expect(throws: BoardError.self) { try db.remove(stale) }
    try #require(store.createBoard(name: "第二量产", kind: .production))
    let extra = try #require(store.board)
    #expect(!store.isLastProductionBoard(original))
    try db.remove(extra)
    store.refreshIfChanged()
    #expect(store.selection == store.data.defaultBoardID)
    #expect(store.isLastProductionBoard(original))
    #expect(throws: BoardError.self) { try db.remove(original) }
}

@Test @MainActor func groupedQuantitiesAndOrderSelectionAfterRefresh() throws {
    let path = P1Path()
    defer { try? FileManager.default.removeItem(at: path.root) }
    let store = Store(path)
    let item = OrderItem(code: "A", ordered: 1234.5, unit: "双")
    let other = OrderItem(code: "B", ordered: 2, unit: "件")
    let order = ProductionOrder(po: "A", items: [item, other])
    let next = ProductionOrder(po: "B")
    #expect(order.unitLabel == "混合单位")
    #expect(ProductionOrder(items: [item, OrderItem()]).unitLabel == "双")
    #expect(item.ordered.inputQty == "1234.5")
    #expect(Double.parseQty(item.ordered.inputQty) == item.ordered)
    #expect(120.0.orderFractionDigits == 0)
    #expect(item.ordered.orderFractionDigits == 1)
    #expect((0.1 + 0.2).orderFractionDigits == 1)
    #expect(0.000001.orderFractionDigits == 6)
    #expect(orderPercent(1, 1000) == "<1%")
    #expect(!order.canRecordProduction([item.id: "0", other.id: " "]))
    #expect(!order.canRecordProduction([item.id: "1", other.id: "3"]))
    #expect(order.canRecordProduction([item.id: "1,234.5", other.id: "0"]))
    for invalid in ["", "0", "-1", "inf", "nan", "1,235", "1,2", "abc"] {
        #expect(item.productionError(invalid) != nil)
    }
    try #require(store.change { db in
        try db.saveOrder(order, new: true)
        try db.saveOrder(next, new: true)
    })
    store.selectOrder(order.id)
    try #require(store.recordProduction(order, values: [item.id: " 1,234.5 ", other.id: "0"]))
    #expect(store.selectedOrder?.produced == 1234.5)
    #expect(store.selectedOrder?.items.last?.logs.isEmpty == true)
    let db = try Database(path)
    var archived = try #require(store.selectedOrder)
    archived.archived = true
    archived.autoArchived = true
    try db.saveOrder(archived)
    store.refreshIfChanged()
    #expect(store.selectedOrderID == next.id)
    store.returnOrderID = order.id
    store.returnToOrder()
    #expect(store.selectedOrderID == next.id)
    #expect(store.returnOrderID == nil)
    try #require(store.change { db in
        var last = try #require(db.snapshot().orders.first { $0.id == next.id })
        last.archived = true
        try db.saveOrder(last)
    })
    #expect(store.selectedOrderID == nil)
}

@Test func shipmentUndoRestoresStockAndCompletion() throws {
    try withOrders { db, _ in
        let item = OrderItem(code: "A", ordered: 2000)
        let order = ProductionOrder(po: "A", items: [item])
        func current() throws -> ProductionOrder { try #require(db.snapshot().orders.first) }
        try db.saveOrder(order, new: true)
        try db.produce(order.id, quantities: [item.id: 1500])
        let stale = try current()
        try db.produce(order.id, quantities: [item.id: 500])
        #expect(throws: BoardError.self) { try db.shipStock(stale, itemID: item.id) }
        try db.shipStock(current(), itemID: item.id)
        let shipped = try current()
        let batch = try #require(shipped.batchIDs.first)
        #expect(shipped.completedAt != nil)
        #expect(throws: BoardError.self) { try db.undoShipment("missing", in: shipped) }
        #expect(try current().shipped == 2000)
        try db.undoShipment(batch, in: shipped)
        let restored = try current()
        #expect(restored.completedAt == nil)
        #expect(restored.stock == 2000)
        #expect(restored.shipped == 0)
        #expect(try db.snapshot().batches.isEmpty)
        #expect(throws: BoardError.self) { try db.undoShipment(batch, in: restored) }
        let log = try #require(restored.items.first?.logs.first)
        try db.undoProduction(log.id)
        #expect(try current().stock == 1500)
    }
}

@Test func sharedShipmentCannotBeRemovedFromOneOrder() throws {
    try withOrders { db, _ in
        let batch = ShipmentBatch(number: "shared", client: "甲")
        var snapshot = try db.snapshot()
        snapshot.batches = [batch]
        snapshot.orders = ["A", "B"].map { po in
            let item = OrderItem(code: po, ordered: 10, produced: 10,
                                 allocations: [ShipmentAllocation(batchID: batch.id, quantity: 5)])
            return ProductionOrder(po: po, client: "甲", items: [item])
        }
        try db.restore(from: snapshot)
        let first = try #require(db.snapshot().orders.first)
        #expect(throws: BoardError.self) { try db.undoShipment(batch.id, in: first) }
        let after = try db.snapshot()
        #expect(after.batches.map(\.id) == [batch.id])
        #expect(after.orders.map(\.shipped) == [5, 5])
    }
}

@Test func shipmentImportStockAggregationAndUndo() throws {
    try withOrders { db, _ in
        let item = OrderItem(code: "A", ordered: 10)
        let order = ProductionOrder(po: "PO", client: "甲", items: [item])
        func current() throws -> ProductionOrder { try #require(db.snapshot().orders.first) }
        try db.saveOrder(order, new: true)
        try db.produce(order.id, quantities: [item.id: 6])
        let batch = ShipmentBatch(number: "SH1", client: "甲", shippedAt: Date(timeIntervalSince1970: 1700000000),
                                  sourceName: "明细.csv", sourceHash: "hash", notes: "备注",
                                  created: Date(timeIntervalSince1970: 1700000001))
        let before = try current()
        try db.importShipment(batch, allocations: [(item.id, 3, "ai", "首行"), (item.id, 1, "manual", "")],
                              in: before, autoProduce: false)
        let partial = try current()
        #expect(partial.stock == 2)
        #expect(partial.shipped == 4)
        #expect(partial.items.first?.allocations.count == 2)
        #expect(partial.items.first?.allocations.first { $0.mode == "ai" }?.notes == "首行")
        #expect(try db.snapshot().batches.first == batch)
        let next = ShipmentBatch(number: "SH2", client: "甲", shippedAt: .now)
        #expect(throws: BoardError.self) {
            try db.importShipment(next, allocations: [(item.id, 1, "ai", "")], in: before, autoProduce: true)
        }
        #expect(throws: BoardError.self) {
            try db.importShipment(next, allocations: [(item.id, 4, "ai", ""), (item.id, 3, "ai", "")],
                                  in: partial, autoProduce: true)
        }
        let rows = [(item.id, 2.0, "ai", ""), (item.id, 4.0, "ai", "")]
        #expect(throws: BoardError.self) {
            try db.importShipment(next, allocations: rows, in: partial, autoProduce: false)
        }
        #expect(try current() == partial)
        try db.importShipment(next, allocations: rows, in: partial, autoProduce: true)
        let full = try current()
        #expect(full.completedAt != nil)
        #expect(full.produced == 10 && full.shipped == 10)
        let logs = try #require(full.items.first?.logs)
        #expect(logs.count == 2)
        #expect(logs.first { $0.notes == "出货导入自动补齐 · SH2" }?.delta == 4)
        try db.undoShipment(next.id, in: full)
        let undone = try current()
        #expect(undone.completedAt == nil)
        #expect(undone.shipped == 4 && undone.produced == 10)
        #expect(try db.snapshot().batches.count == 1)
    }
}

@Test func shipmentImportRejectsInvalidRowsAndRollsBack() throws {
    try withOrders { db, _ in
        let item = OrderItem(code: "A", ordered: 1)
        try db.saveOrder(ProductionOrder(po: "PO", items: [item]), new: true)
        let order = try #require(db.snapshot().orders.first)
        let batch = ShipmentBatch(number: "SH", client: "", shippedAt: .now)
        for value in [0.0, -1, .infinity, .nan] {
            #expect(throws: BoardError.self) {
                try db.importShipment(batch, allocations: [(item.id, value, "ai", "")], in: order, autoProduce: true)
            }
        }
        #expect(throws: BoardError.self) {
            try db.importShipment(batch, allocations: [], in: order, autoProduce: true)
        }
        #expect(throws: BoardError.self) {
            try db.importShipment(batch, allocations: [(item.id, 1, "ai", ""), ("other", 1, "ai", "")],
                                  in: order, autoProduce: true)
        }
        #expect(try db.snapshot().orders.first == order)
        #expect(try db.snapshot().batches.isEmpty)
        var archived = order
        archived.archived = true
        try db.saveOrder(archived)
        let saved = try #require(db.snapshot().orders.first)
        #expect(throws: BoardError.self) {
            try db.importShipment(batch, allocations: [(item.id, 1, "ai", "")], in: saved, autoProduce: true)
        }
    }
}

@Test func shipmentImportSnapsFractionalProductionToOrdered() throws {
    try withOrders { db, _ in
        let item = OrderItem(code: "A", ordered: 0.3)
        try db.saveOrder(ProductionOrder(po: "PO", items: [item]), new: true)
        let order = try #require(db.snapshot().orders.first)
        let batch = ShipmentBatch(number: "SH", client: "", shippedAt: .now)
        try db.importShipment(batch, allocations: [(item.id, 0.1, "ai", ""), (item.id, 0.2, "ai", "")],
                              in: order, autoProduce: true)
        let updated = try #require(db.snapshot().orders.first)
        #expect(updated.produced == item.ordered)
        #expect(updated.completedAt != nil)
        try updated.items.first?.validate()
    }
}

@Test func multiPOShipmentRollsBackAndUndoesEachBatchIndependently() throws {
    try withOrders { db, _ in
        let a = OrderItem(code: "A", ordered: 10)
        let b = OrderItem(code: "B", ordered: 5)
        let first = ProductionOrder(po: "P1", client: "甲", items: [a])
        let second = ProductionOrder(po: "P2", client: "乙", items: [b])
        try db.saveOrder(first, new: true)
        try db.saveOrder(second, new: true)
        try db.produce(second.id, quantities: [b.id: 5])
        let before = try db.snapshot()
        let orders = before.orders.sorted { $0.po < $1.po }
        let batch = ShipmentBatch(number: "S1", client: "", shippedAt: .now, sourceName: "合并.csv",
                                  sourceHash: "hash", notes: "合并")
        let rows = [(first.id, a.id, 4.0, "ai", ""), (second.id, b.id, 3.0, "manual", "")]
        #expect(throws: BoardError.self) {
            try db.importShipments(batch, allocations: rows + [(second.id, b.id, 3, "ai", "")],
                                   orders: orders, autoProduce: true)
        }
        #expect(throws: BoardError.self) {
            try db.importShipments(batch, allocations: rows, orders: orders, autoProduce: false)
        }
        let rolledBack = try db.snapshot()
        #expect(rolledBack.batches.isEmpty)
        #expect(rolledBack.orders == before.orders)

        try db.importShipments(batch, allocations: rows, orders: orders, autoProduce: true)
        let saved = try db.snapshot()
        let one = try #require(saved.orders.first { $0.id == first.id })
        let two = try #require(saved.orders.first { $0.id == second.id })
        #expect(one.produced == 4 && one.shipped == 4)
        #expect(one.items.first?.logs.first?.delta == 4)
        #expect(two.produced == 5 && two.shipped == 3)
        #expect(two.items.first?.logs.count == 1)
        #expect(saved.batches.count == 2)
        #expect(saved.batches.allSatisfy { $0.number == "S1" && $0.sourceHash == "hash" })
        let id1 = try #require(one.batchIDs.first)
        let id2 = try #require(two.batchIDs.first)
        #expect(id1 != id2)
        #expect(saved.batches.first { $0.id == id1 }?.client == "甲")
        #expect(saved.batches.first { $0.id == id2 }?.client == "乙")
        try db.undoShipment(id1, in: one)
        let partial = try db.snapshot()
        #expect(partial.batches.map(\.id) == [id2])
        #expect(partial.orders.first { $0.id == second.id } == two)
        try db.undoShipment(id2, in: two)
        let undone = try db.snapshot()
        #expect(undone.batches.isEmpty)
        #expect(undone.orders.allSatisfy { $0.shipped == 0 })
    }
}

@Test func orderItemLegacyDecodingAndDisplay() throws {
    let json = #"{"id":"1","code":" A ","spec":" 黑色 ","ordered":2,"unit":"件","notes":"","produced":0,"logs":[],"allocations":[]}"#
    var item = try JSONDecoder().decode(OrderItem.self, from: Data(json.utf8))
    #expect(item.model == "" && item.size == "")
    #expect(item.displayModel == "A" && item.displayCode.isEmpty && item.displaySpecDetail == "黑色")
    item.model = " FX1 "
    item.size = " L "
    #expect(item.displayModel == "FX1" && item.displayCode == "A" && item.displaySize == "L")
    #expect(item.title == "FX1 · A · L · 黑色")
    #expect(try JSONDecoder().decode(OrderItem.self, from: JSONEncoder().encode(item)) == item)
    item.model = " "
    item.code = ""
    #expect(item.displayModel == "黑色" && item.displaySpecDetail.isEmpty)
    item.spec = ""
    try item.validate()
    item.size = " "
    #expect(throws: BoardError.self) { try item.validate() }
    item.model = "FX1"
    try item.validate()
}

@Test func localImportSplitsOrderFields() throws {
    let sheet = ImportSheet(name: "明细", rows: [
        ["型号", "品名", "料号", "码数", "颜色", "数量"],
        ["FX1", "后胸壳", "AB", "SM/MD", "黑色", "2"]
    ])
    let draft = OrderImportParser.preview(sheet, .detect(sheet))
    #expect(draft.items.first?.title == "FX1 后胸壳 · AB · SM/MD · 黑色")
    let old = OrderMapping(columns: ["型号 / 料号": 2, "品名 / 规格尺码": 4, "订购数": 5])
    let mapping = OrderMapping.detect(sheet, template: try old.template(client: "甲", sheet: sheet))
    #expect(OrderImportParser.preview(sheet, mapping).items.first?.title == "AB · 黑色")
}

@Test func replacementPreservesProductionByModelAndSize() throws {
    try withOrders { db, _ in
        var draft = ProductionOrder(po: "P-SIZE")
        draft.items = [
            OrderItem(model: "FX1", size: "S", ordered: 10),
            OrderItem(model: "FX1", size: "L", ordered: 10),
            OrderItem(model: "FX2", size: "S", ordered: 10)
        ]
        let id = try db.importOrder(draft, existing: nil, mode: .create, template: nil, generate: false)
        try db.produce(id, quantities: [draft.items[0].id: 3])
        let existing = try #require(db.snapshot().orders.first)
        draft.items = draft.items.reversed().map { OrderItem(model: $0.model, size: $0.size, ordered: 12) }
        _ = try db.importOrder(draft, existing: existing, mode: .replace, template: nil, generate: false)
        let updated = try #require(db.snapshot().orders.first)
        #expect(updated.items.map(\.produced) == [0, 0, 3])
        #expect(updated.items.last?.id == existing.items.first?.id)
    }
}
