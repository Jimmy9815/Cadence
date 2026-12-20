import Foundation

protocol DatabasePathProvider: Sendable {
    func databaseURL() throws -> URL
}

enum BoardKind: String, CaseIterable, Codable, Sendable {
    case sample, production, custom

    var label: String {
        switch self {
        case .sample: "样品看板"
        case .production: "量产看板"
        case .custom: "自定义看板"
        }
    }
}

struct Board: Identifiable, Codable, Sendable {
    var id = UUID().uuidString
    var name: String
    var order: Int
    var created = Date()
    var archiveDays = 30
    var kind: BoardKind = .sample
    static let archivePeriods = [7, 15, 30, 60]
}

struct Stage: Identifiable, Codable, Sendable {
    var id = UUID().uuidString
    var boardID: String
    var name: String
    var order: Int
    var done = false
}

enum Priority: String, CaseIterable, Codable, Sendable {
    case low, medium, high, urgent
    var label: String {
        switch self {
        case .low: "低"
        case .medium: "普通"
        case .high: "高"
        case .urgent: "紧急"
        }
    }
}

enum CardSort: String, CaseIterable {
    case created, due, priority

    var label: String {
        switch self {
        case .created: "添加时间 · 最新在前"
        case .due: "交付时间 · 从近到远"
        case .priority: "紧急程度 · 从高到低"
        }
    }

    func ordered(_ cards: [Card]) -> [Card] {
        cards.sorted { lhs, rhs in
            switch self {
            case .created: break
            case .due:
                switch (lhs.due, rhs.due) {
                case let (a?, b?) where a != b: return a < b
                case (_?, nil): return true
                case (nil, _?): return false
                default: break
                }
            case .priority:
                if lhs.priority != rhs.priority {
                    return lhs.priority.rank > rhs.priority.rank
                }
            }
            return lhs.created > rhs.created
        }
    }
}

private extension Priority {
    var rank: Int {
        switch self {
        case .low: 0
        case .medium: 1
        case .high: 2
        case .urgent: 3
        }
    }
}

enum Urgency: Equatable {
    case critical, soon, later
    init(days: Int) {
        self = days <= 2 ? .critical : days <= 5 ? .soon : .later
    }
}

extension Date {
    func daysLeft(from now: Date = .now, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                to: calendar.startOfDay(for: self)).day ?? 0
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct Card: Equatable, Identifiable, Codable, Sendable {
    func countdownDate(in stage: Stage?) -> Date? {
        stage?.done == true ? nil : due
    }

    var id = UUID().uuidString
    var boardID: String
    var stageID: String
    var title = ""
    var client = ""
    var brand = ""
    var due: Date?
    var priority = Priority.medium
    var tags: [String] = []
    var notes = ""
    var archived = false
    var order = 0
    var created = Date()
    var updated = Date()
    var completedAt: Date?
    var restoredAt: Date?
    var autoArchived = false

    func isEarlier(at now: Date) -> Bool {
        guard let completedAt, restoredAt == nil else { return false }
        return now.daysLeft(from: completedAt) >= 7
    }

    mutating func applyArchivePolicy(days: Int, now: Date) {
        guard let completedAt, restoredAt == nil, !archived else { return }
        autoArchived = now.daysLeft(from: completedAt) >= days
        archived = autoArchived
    }

    mutating func restore() {
        archived = false
        autoArchived = false
        if completedAt != nil { restoredAt = .now }
    }

    var items: [CheckItem] = []
    var files: [Attachment] = []
    var linkedCardIDs: [String] = []

    func matches(_ query: String) -> Bool {
        query.trimmed.isEmpty || ([title, client, brand, notes] + tags).contains {
            $0.localizedCaseInsensitiveContains(query.trimmed)
        }
    }
}

struct CheckItem: Equatable, Identifiable, Codable, Sendable {
    var id = UUID().uuidString
    var title: String
    var done = false
}

struct Attachment: Equatable, Identifiable, Codable, Sendable {
    var id = UUID().uuidString
    var name: String
    var path: String
    var bookmark: Data
    var directory: Bool
    var project = false
    var created = Date()

}

extension Attachment {
    init(url: URL) throws {
        name = url.lastPathComponent
        path = url.path
        directory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        bookmark = try url.bookmarkData()
    }

    func resolve() throws -> URL {
        var stale = false
        if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI],
                              relativeTo: nil, bookmarkDataIsStale: &stale),
           (try? url.checkResourceIsReachable()) == true {
            return url
        }
        // Fallback to original_path for cross-platform attachments written by the MyGo client.
        let fallbackPath = path.trimmed
        if !fallbackPath.isEmpty {
            let url = URL(fileURLWithPath: fallbackPath)
            _ = try url.checkResourceIsReachable()
            return url
        }
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        _ = try url.checkResourceIsReachable()
        return url
    }
}

struct ClientBrandDirectory {
    private let byClient: [String: Set<String>]

    init(_ cards: [Card], orders: [ProductionOrder] = []) {
        var index: [String: Set<String>] = [:]
        for card in cards {
            index[card.client.trimmed, default: []].insert(card.brand.trimmed)
        }
        for order in orders {
            index[order.client.trimmed, default: []].insert(order.brand.trimmed)
        }
        byClient = index
    }

    var clients: [String] { byClient.keys.filter { !$0.isEmpty }.sorted() }

    private func options(_ client: String) -> Set<String> {
        if client.isEmpty { return byClient.values.reduce(into: Set<String>()) { $0.formUnion($1) } }
        return byClient[client == BoardFilter.uncategorized ? "" : client.trimmed] ?? []
    }

    func brands(for client: String) -> [String] {
        options(client).filter { !$0.isEmpty }.sorted()
    }

    func validFilter(_ brand: String, for client: String) -> String {
        options(client).contains(brand == BoardFilter.uncategorized ? "" : brand) ? brand : ""
    }

    func changeClient(_ client: String, on card: inout Card) {
        guard card.client != client else { return }
        card.client = client
        if client.trimmed.isEmpty || !options(client).contains(card.brand.trimmed) { card.brand = "" }
    }
}

enum BoardFilter {
    // Sentinel must never collide with a user-entered client, brand or tag.
    static let uncategorized = "\u{1}uncategorized"

    static func matches(_ card: Card, client: String = "", brand: String = "", tag: String = "") -> Bool {
        nameMatches(card.client, filter: client) && nameMatches(card.brand, filter: brand)
            && tagsMatch(card.tags, filter: tag)
    }

    private static func nameMatches(_ value: String, filter: String) -> Bool {
        filter.isEmpty || (filter == uncategorized ? value.trimmed.isEmpty : value.trimmed == filter)
    }

    private static func tagsMatch(_ tags: [String], filter: String) -> Bool {
        filter.isEmpty || (filter == uncategorized ? tags.isEmpty : tags.contains(filter))
    }
}

struct Snapshot: Codable, Sendable {
    var boards: [Board] = []
    var defaultBoardID: String?
    var stages: [Stage] = []
    var cards: [Card] = []

    var orders: [ProductionOrder] = []
    var batches: [ShipmentBatch] = []
    var templates: [ImportTemplate] = []

    func pendingLinkedCards(for order: ProductionOrder) -> [Card] {
        let linked = Set(order.links.map(\.cardID))
        let activeStages = Set(stages.filter { !$0.done }.map(\.id))
        return cards.filter { linked.contains($0.id) && !$0.archived && activeStages.contains($0.stageID) }
    }

    func validateBackup() throws {
        func checkIDs<T: Identifiable>(_ rows: [T]) throws where T.ID == String {
            guard rows.allSatisfy({ !$0.id.trimmed.isEmpty && !$0.id.utf8.contains(0) }),
                  Set(rows.map(\.id)).count == rows.count else { throw BoardError("备份中的 ID 为空、无效或重复。") }
        }
        try checkIDs(boards)
        try checkIDs(stages)
        try checkIDs(cards)
        try checkIDs(cards.flatMap(\.items))
        try checkIDs(cards.flatMap(\.files))
        let boardIDs = Set(boards.map(\.id))
        guard !boards.isEmpty, defaultBoardID.map({ boardIDs.contains($0) }) ?? true,
              boards.allSatisfy({ Board.archivePeriods.contains($0.archiveDays) }) else {
            throw BoardError("备份中的看板、默认看板或归档周期无效。")
        }
        let owners = Dictionary(uniqueKeysWithValues: stages.map { ($0.id, $0.boardID) })
        guard Set(owners.values) == boardIDs else { throw BoardError("看板缺少阶段或阶段归属无效。") }
        let cardIDs = Set(cards.map(\.id))
        try checkIDs(orders)
        try checkIDs(batches)
        try checkIDs(templates)
        let items = orders.flatMap(\.items)
        try checkIDs(items)
        try checkIDs(items.flatMap(\.logs))
        try checkIDs(items.flatMap(\.allocations))
        let batchIDs = Set(batches.map(\.id))
        for order in orders {
            guard !order.po.trimmed.isEmpty, order.batchIDs.isSubset(of: batchIDs),
                  order.links.allSatisfy({ cardIDs.contains($0.cardID) }) else {
                throw BoardError("订单编号、出货批次或关联卡片无效。")
            }
            for item in order.items { try item.validate() }
        }
        for card in cards {
            guard owners[card.stageID] == card.boardID else { throw BoardError("订单的看板或阶段无效。") }
            guard card.files.allSatisfy({ !$0.bookmark.isEmpty }) else { throw BoardError("附件书签为空。") }
            let links = card.linkedCardIDs
            guard links.allSatisfy({ $0 != card.id && cardIDs.contains($0) }) else {
                throw BoardError("关联卡片不存在或指向自身。")
            }
        }
    }

    func export(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

struct TextLimit {
    let label: String
    let maximum: Int

    static let board = TextLimit(label: "看板名称", maximum: 15)
    static let stage = TextLimit(label: "阶段名称", maximum: 8)
    static let tag = TextLimit(label: "单个标签", maximum: 10)
    static let order = TextLimit(label: "订单名称", maximum: 50)
    static let item = TextLimit(label: "跟进事项", maximum: 50)

    func exceeds(_ text: String) -> Bool {
        text.trimmed.count > maximum
    }

    func validate(_ text: String) throws {
        if exceeds(text) { throw BoardError("\(label)不能超过 \(maximum) 字") }
    }
}

enum OrderNameLimit {
    static let bytes = 20

    static func allows(_ name: String) -> Bool {
        name.utf8.count <= bytes
    }
}

extension Card {
    static func parseTags(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",，"))
            .map(\.trimmed).filter { !$0.isEmpty }
    }

    func preparedForSave(pendingItem: String = "") -> Card {
        var draft = self
        draft.title = title.trimmed
        draft.client = client.trimmed
        draft.brand = brand.trimmed
        draft.items.removeAll { $0.title.trimmed.isEmpty }
        if !pendingItem.trimmed.isEmpty {
            draft.items.append(CheckItem(title: pendingItem.trimmed))
        }
        return draft
    }
}

extension Board {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        order = try values.decode(Int.self, forKey: .order)
        created = try values.decode(Date.self, forKey: .created)
        archiveDays = try values.decodeIfPresent(Int.self, forKey: .archiveDays) ?? 7
        kind = try values.decodeIfPresent(BoardKind.self, forKey: .kind) ?? .sample
    }
}

extension Card {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        boardID = try values.decode(String.self, forKey: .boardID)
        stageID = try values.decode(String.self, forKey: .stageID)
        title = try values.decode(String.self, forKey: .title)
        client = try values.decode(String.self, forKey: .client)
        brand = try values.decodeIfPresent(String.self, forKey: .brand) ?? ""
        due = try values.decodeIfPresent(Date.self, forKey: .due)
        priority = try values.decode(Priority.self, forKey: .priority)
        tags = try values.decode([String].self, forKey: .tags)
        notes = try values.decode(String.self, forKey: .notes)
        archived = try values.decode(Bool.self, forKey: .archived)
        order = try values.decode(Int.self, forKey: .order)
        created = try values.decode(Date.self, forKey: .created)
        updated = try values.decode(Date.self, forKey: .updated)
        completedAt = try values.decodeIfPresent(Date.self, forKey: .completedAt)
        restoredAt = try values.decodeIfPresent(Date.self, forKey: .restoredAt)
        autoArchived = try values.decodeIfPresent(Bool.self, forKey: .autoArchived) ?? false
        items = try values.decode([CheckItem].self, forKey: .items)
        files = try values.decode([Attachment].self, forKey: .files)
        enum LegacyKey: CodingKey { case linkedSampleCardIDs }
        let legacy = try decoder.container(keyedBy: LegacyKey.self)
        let old = try legacy.decodeIfPresent([String].self, forKey: .linkedSampleCardIDs) ?? []
        let current = try values.decodeIfPresent([String].self, forKey: .linkedCardIDs) ?? []
        var seen = Set<String>()
        linkedCardIDs = (current + old).filter { seen.insert($0).inserted }
    }
}

struct ProductionLog: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var delta: Double
    var loggedAt = Date()
    var notes = ""
}

struct ShipmentBatch: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var number: String
    var client: String
    var shippedAt: Date?
    var sourceName: String?
    var sourceHash: String?
    var notes = ""
    var created = Date()
}

struct ShipmentAllocation: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var batchID: String
    var quantity: Double
    var mode = "manual"
    var notes = ""
}

extension Double {
    var inputQty: String {
        let text = String(self)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    static func parseQty(_ text: String) -> Double? {
        let input = text.trimmed
        if input.contains(","), input.wholeMatch(of: /[+-]?[0-9]{1,3}(,[0-9]{3})+(\.[0-9]+)?/) == nil {
            return nil
        }
        let clean = input.replacingOccurrences(of: ",", with: "")
        guard let value = Double(clean), value.isFinite else { return nil }
        return value
    }
}

struct OrderItem: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var model = ""
    var code = ""
    var size = ""
    var spec = ""
    var ordered = 0.0
    var unit = ""
    var due: Date?
    var notes = ""
    var produced = 0.0
    var logs: [ProductionLog] = []
    var allocations: [ShipmentAllocation] = []
    var pending: Double { max(0, ordered - produced) }

    func productionError(_ text: String, bulk: Bool = false) -> String? {
        if bulk && text.trimmed.isEmpty { return nil }
        guard let amount = Double.parseQty(text) else { return "请输入有效数字" }
        if amount < 0 { return "不能为负数" }
        if !bulk && amount == 0 { return "须大于零" }
        if amount > pending && (pending == 0 || amount - pending > min(1e-9, ordered.ulp)) {
            return "超过待产量"
        }
        return nil
    }

    var shipped: Double { allocations.reduce(0) { $0 + $1.quantity } }
    var stock: Double { max(0, produced - shipped) }
    var displayModel: String {
        if !model.trimmed.isEmpty { return model.trimmed }
        return code.trimmed.isEmpty ? spec.trimmed : code.trimmed
    }
    var displayCode: String { model.trimmed.isEmpty ? "" : code.trimmed }
    var displaySize: String { size.trimmed }
    var displaySpecDetail: String { model.trimmed.isEmpty && code.trimmed.isEmpty ? "" : spec.trimmed }
    var title: String { [model, code, size, spec].map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " · ") }

    func validate() throws {
        guard !title.isEmpty,
              ordered.isFinite, ordered > 0, produced.isFinite, produced >= 0,
              produced <= ordered, shipped <= produced + 1e-9,
              allocations.allSatisfy({ $0.quantity > 0 && $0.quantity.isFinite }),
              logs.allSatisfy({ $0.delta > 0 && $0.delta.isFinite }) else {
            throw BoardError("请填写型号或规格，订购数须大于零，且已出货 ≤ 已制作 ≤ 订购数。")
        }
    }
}

extension OrderItem {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        model = try values.decodeIfPresent(String.self, forKey: .model) ?? ""
        code = try values.decode(String.self, forKey: .code)
        size = try values.decodeIfPresent(String.self, forKey: .size) ?? ""
        spec = try values.decode(String.self, forKey: .spec)
        ordered = try values.decode(Double.self, forKey: .ordered)
        unit = try values.decode(String.self, forKey: .unit)
        due = try values.decodeIfPresent(Date.self, forKey: .due)
        notes = try values.decode(String.self, forKey: .notes)
        produced = try values.decode(Double.self, forKey: .produced)
        logs = try values.decode([ProductionLog].self, forKey: .logs)
        allocations = try values.decode([ShipmentAllocation].self, forKey: .allocations)
    }
}

struct CardOrderLink: Codable, Equatable {
    var cardID: String
    var created = Date()
}

struct ProductionOrder: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var po = ""
    var client = ""
    var brand = ""
    var due: Date?
    var notes = ""
    var archived = false
    var autoArchived = false
    var completedAt: Date?
    var restoredAt: Date?
    var importBatchID: String?
    var created = Date()
    var updated = Date()
    var items: [OrderItem] = []
    var links: [CardOrderLink] = []
    func canRecordProduction(_ values: [String: String]) -> Bool {
        var hasPositive = false
        for item in items {
            guard let text = values[item.id], !text.trimmed.isEmpty else { continue }
            guard item.productionError(text, bulk: true) == nil else { return false }
            if let amount = Double.parseQty(text), amount > 0 { hasPositive = true }
        }
        return hasPositive
    }

    var unitLabel: String {
        let units = Set(items.map { $0.unit.trimmed }.filter { !$0.isEmpty })
        return units.count > 1 ? "混合单位" : units.first ?? ""
    }

    var total: Double { items.reduce(0) { $0 + $1.ordered } }
    var produced: Double { items.reduce(0) { $0 + $1.produced } }
    var shipped: Double { items.reduce(0) { $0 + $1.shipped } }
    var stock: Double { items.reduce(0) { $0 + $1.stock } }
    var overdue: Bool { (due?.daysLeft() ?? 0) < 0 && shipped < total }
    var isFullyShipped: Bool {
        !items.isEmpty && items.allSatisfy { $0.ordered <= $0.shipped + 1e-9 }
    }
    var batchIDs: Set<String> { Set(items.flatMap { $0.allocations.map(\.batchID) }) }
}

struct ImportTemplate: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var client: String
    var kind = "order"
    var mappingJSON: String
    var updated = Date()
}

extension Snapshot {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        boards = try c.decode([Board].self, forKey: .boards)
        defaultBoardID = try c.decodeIfPresent(String.self, forKey: .defaultBoardID)
        stages = try c.decode([Stage].self, forKey: .stages)
        cards = try c.decode([Card].self, forKey: .cards)
        orders = try c.decodeIfPresent([ProductionOrder].self, forKey: .orders) ?? []
        batches = try c.decodeIfPresent([ShipmentBatch].self, forKey: .batches) ?? []
        templates = try c.decodeIfPresent([ImportTemplate].self, forKey: .templates) ?? []
    }
}
