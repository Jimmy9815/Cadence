import Foundation

struct OrderModuleCLI {
    static let help = """
    cadence order list [--client TEXT] [--brand TEXT] [--search TEXT] [--status active|archived|all]
    cadence order get|archive|restore|generate-card ORDER_ID
    cadence order create --name TEXT [订单字段] [--generate-card]
    cadence order update ORDER_ID [--name TEXT] [订单字段]
    cadence order add-item ORDER_ID --ordered QTY [明细字段]
    cadence order update-item ORDER_ID ITEM_ID [--ordered QTY] [明细字段]
    cadence order remove-item ORDER_ID ITEM_ID
    cadence order produce ORDER_ID --item ITEM_ID --qty QTY
    cadence order undo-produce LOG_ID
    cadence order ship ORDER_ID --item ITEM_ID --qty QTY [--batch TEXT] [--date YYYY-MM-DD] [--notes TEXT] [--auto-produce]
    cadence order ship-stock ORDER_ID --item ITEM_ID
    cadence order undo-ship ORDER_ID BATCH_ID
    cadence order link|unlink ORDER_ID --card CARD_ID
    订单字段支持 --client TEXT --brand TEXT --due YYYY-MM-DD --notes TEXT
    明细字段支持 --model TEXT --code TEXT --size TEXT --spec TEXT --unit TEXT --due YYYY-MM-DD --notes TEXT
    --po 是 --name 的别名，不能同时使用。更新时可用 --due none 清除日期。list 默认只返回未归档订单。
    """

    private enum Action: String {
        case help, list, get, create, update, archive, restore, produce, ship, link, unlink
        case addItem = "add-item", updateItem = "update-item", removeItem = "remove-item"
        case undoProduce = "undo-produce", shipStock = "ship-stock", undoShip = "undo-ship"
        case generateCard = "generate-card"
    }

    private let action: Action
    private let id: String?
    private let childID: String?
    private let options: [String: String]
    var isHelp: Bool { action == .help }
    var writes: Bool { ![.help, .list, .get].contains(action) }

    init(_ arguments: ArraySlice<String>) throws {
        var args = arguments
        guard let name = args.popFirst(), let action = Action(rawValue: name == "--help" ? "help" : name) else {
            throw BoardError("未知订单命令，请查看 order --help")
        }
        self.action = action
        func nextID(_ label: String) throws -> String {
            guard let value = args.popFirst(), !value.hasPrefix("--"), !value.trimmed.isEmpty else {
                throw BoardError("缺少\(label) ID")
            }
            return value
        }
        id = [.help, .create, .list].contains(action) ? nil : try nextID(action == .undoProduce ? "制作流水" : "订单")
        switch action {
        case .updateItem, .removeItem: childID = try nextID("明细")
        case .undoShip: childID = try nextID("批次")
        default: childID = nil
        }

        let header: Set<String> = ["name", "po", "client", "brand", "due", "notes"]
        let item: Set<String> = ["ordered", "model", "code", "size", "spec", "unit", "due", "notes"]
        let allowed: Set<String> = switch action {
        case .list: ["client", "brand", "search", "status"]
        case .create: header.union(["generate-card"])
        case .update: header
        case .addItem, .updateItem: item
        case .produce: ["item", "qty"]
        case .ship: ["item", "qty", "batch", "date", "notes", "auto-produce"]
        case .shipStock: ["item"]
        case .link, .unlink: ["card"]
        default: []
        }
        var values = [String: String]()
        while let flag = args.popFirst() {
            let key = String(flag.dropFirst(2))
            guard flag.hasPrefix("--"), allowed.contains(key), values[key] == nil else {
                throw BoardError("参数无效或重复：\(flag)")
            }
            if key == "generate-card" || key == "auto-produce" {
                values[key] = "true"
            } else {
                guard let value = args.popFirst(), !value.hasPrefix("--") else { throw BoardError("\(flag) 缺值") }
                values[key] = value
            }
        }
        if let po = values.removeValue(forKey: "po") {
            guard values["name"] == nil else { throw BoardError("--name 和 --po 不能同时使用") }
            values["name"] = po
        }
        if [.update, .updateItem].contains(action), values.isEmpty { throw BoardError("请提供修改字段") }
        let required: [String] = switch action {
        case .create: ["name"]
        case .addItem: ["ordered"]
        case .produce, .ship: ["item", "qty"]
        case .shipStock: ["item"]
        case .link, .unlink: ["card"]
        default: []
        }
        for key in required where values[key]?.trimmed.isEmpty != false { throw BoardError("缺少 --\(key)") }
        options = values
    }

    private func matches(_ order: ProductionOrder, status: String) -> Bool {
        guard status == "all" || order.archived == (status == "archived") else { return false }
        if let client = options["client"], !order.client.localizedCaseInsensitiveContains(client) { return false }
        if let brand = options["brand"], !order.brand.localizedCaseInsensitiveContains(brand) { return false }
        guard let search = options["search"], !search.isEmpty else { return true }
        func found(_ fields: String...) -> Bool { fields.contains { $0.localizedCaseInsensitiveContains(search) } }
        return found(order.po, order.client, order.brand, order.notes)
            || order.items.contains { found($0.model, $0.code, $0.size, $0.spec, $0.notes) }
    }

    func execute(_ db: Database, _ snapshot: Snapshot, _ dates: DateFormatter, _ encoder: JSONEncoder) throws -> Data {
        func date(_ value: String) throws -> Date {
            guard let parsed = dates.date(from: value), dates.string(from: parsed) == value else {
                throw BoardError("日期应为 YYYY-MM-DD")
            }
            return parsed
        }
        func quantity(_ key: String) throws -> Double {
            guard let value = options[key], let amount = Double.parseQty(value) else {
                throw BoardError("--\(key) 数量无效")
            }
            return amount
        }
        func single(_ order: ProductionOrder, in data: Snapshot) throws -> Data {
            let ids = order.batchIDs
            return try encoder.encode(Output(order, data.batches.filter { ids.contains($0.id) }, dates))
        }
        if isHelp { return Data(Self.help.utf8) }
        if action == .list {
            let status = options["status"] ?? "active"
            guard ["active", "archived", "all"].contains(status) else { throw BoardError("无效的 --status") }
            let batches = Dictionary(uniqueKeysWithValues: snapshot.batches.enumerated().map { ($1.id, $0) })
            return try encoder.encode(snapshot.orders.filter { matches($0, status: status) }.map { order in
                let indices = order.batchIDs.compactMap { batches[$0] }.sorted()
                return Output(order, indices.map { snapshot.batches[$0] }, dates)
            })
        }

        var order: ProductionOrder
        if action == .create {
            order = ProductionOrder()
        } else if action == .undoProduce {
            guard let owner = snapshot.orders.first(where: { order in
                order.items.contains { item in item.logs.contains { $0.id == id } }
            }) else { throw BoardError("制作流水不存在") }
            order = owner
        } else {
            guard let found = snapshot.orders.first(where: { $0.id == id }) else { throw BoardError("订单不存在") }
            order = found
        }

        switch action {
        case .help, .list, .get:
            return try single(order, in: snapshot)
        case .create, .update:
            if let name = options["name"] { order.po = name }
            if let client = options["client"] { order.client = client }
            if let brand = options["brand"] { order.brand = brand }
            if let notes = options["notes"] { order.notes = notes }
            if let due = options["due"] { order.due = action == .update && due == "none" ? nil : try date(due) }
            try db.saveOrder(order, new: action == .create, generate: options["generate-card"] != nil)
        case .archive, .restore:
            order.archived = action == .archive
            order.autoArchived = false
            if action == .restore, order.completedAt != nil { order.restoredAt = .now }
            try db.saveOrder(order)
        case .addItem, .updateItem, .removeItem:
            var item = OrderItem()
            if action != .addItem {
                guard let found = order.items.first(where: { $0.id == childID }) else { throw BoardError("明细不存在") }
                item = found
            }
            if let model = options["model"] { item.model = model }
            if let code = options["code"] { item.code = code }
            if let size = options["size"] { item.size = size }
            if let spec = options["spec"] { item.spec = spec }
            if let unit = options["unit"] { item.unit = unit }
            if let notes = options["notes"] { item.notes = notes }
            if options["ordered"] != nil { item.ordered = try quantity("ordered") }
            if let due = options["due"] { item.due = action == .updateItem && due == "none" ? nil : try date(due) }
            try db.saveItem(item, in: order, deleting: action == .removeItem)
        case .produce:
            try db.produce(order.id, quantities: [options["item"]!: quantity("qty")])
        case .undoProduce:
            try db.undoProduction(id!)
        case .ship:
            let batch = ShipmentBatch(number: options["batch"] ?? "SH-" + UUID().uuidString.prefix(8),
                                      client: order.client, shippedAt: try options["date"].map(date) ?? .now,
                                      notes: options["notes"] ?? "")
            try db.importShipment(batch, allocations: [(options["item"]!, quantity("qty"), "manual", "")],
                                  in: order, autoProduce: options["auto-produce"] != nil)
        case .shipStock:
            try db.shipStock(order, itemID: options["item"]!)
        case .undoShip:
            try db.undoShipment(childID!, in: order)
        case .link, .unlink:
            try db.linkCard(options["card"]!, orderID: order.id, remove: action == .unlink)
        case .generateCard:
            try db.generateCard(order)
        }
        let saved = try db.snapshot()
        guard let current = saved.orders.first(where: { $0.id == order.id }) else { throw BoardError("无法回读订单") }
        return try single(current, in: saved)
    }

    private struct Output: Encodable {
        let id, po, client, brand, notes: String
        let due: String?
        let archived, overdue: Bool
        let total, produced, shipped, stock: Double
        let linkedCardIDs: [String]
        let items: [Item]
        let batches: [Batch]
        let created, updated: Date

        struct Item: Encodable {
            let id, model, code, size, spec, unit, notes: String
            let ordered, produced, shipped, pending, stock: Double
            let due: String?
            let logs: [ProductionLog]
            let allocations: [ShipmentAllocation]
        }

        struct Batch: Encodable {
            let id, number, client, notes: String
            let shippedAt: String?
        }

        init(_ order: ProductionOrder, _ relatedBatches: [ShipmentBatch], _ dates: DateFormatter) {
            id = order.id
            po = order.po
            client = order.client
            brand = order.brand
            notes = order.notes
            due = order.due.map(dates.string)
            archived = order.archived
            overdue = order.overdue
            total = order.total
            produced = order.produced
            shipped = order.shipped
            stock = order.stock
            linkedCardIDs = order.links.map(\.cardID)
            items = order.items.map {
                Item(id: $0.id, model: $0.model, code: $0.code, size: $0.size, spec: $0.spec,
                     unit: $0.unit, notes: $0.notes, ordered: $0.ordered, produced: $0.produced,
                     shipped: $0.shipped, pending: $0.pending, stock: $0.stock, due: $0.due.map(dates.string),
                     logs: $0.logs, allocations: $0.allocations)
            }
            batches = relatedBatches.map {
                Batch(id: $0.id, number: $0.number, client: $0.client, notes: $0.notes,
                      shippedAt: $0.shippedAt.map(dates.string))
            }
            created = order.created
            updated = order.updated
        }
    }
}
