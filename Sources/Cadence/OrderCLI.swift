import Foundation

enum OrderCLI {
    static let didCommit = Notification.Name("com.jimmylau.cadence.changed")
    static let help = """
    cadence boards
    cadence list [--board ID] [--stage ID] [--search TEXT] [--status active|archived|all]
    cadence get|archive|restore ID
    cadence create --title TEXT [--board ID] [--stage ID] [字段]
    cadence update ID [--title TEXT] [字段]
    cadence move ID --stage ID
    字段支持 --client TEXT --brand TEXT --priority low|medium|high|urgent --due YYYY-MM-DD|none
             --links ID1,ID2|none --tags A,B --notes TEXT --add-item TEXT --done ITEM_ID --undo ITEM_ID
    boards 返回看板和阶段 ID。每类仅一个看板时新建使用默认看板，否则需指定看板或阶段。list 默认查询全部看板的未归档订单。

    \(OrderModuleCLI.help)
    """

    static func run(_ args: [String]) {
        if args.isEmpty || args == ["--help"] || args == ["help"] {
            print(help)
            return
        }
        do {
            let request = try Request(args)
            if request.order?.isHelp == true {
                print(OrderModuleCLI.help)
                return
            }
            let data = try request.execute(Database())
            if request.writes {
                DistributedNotificationCenter.default().postNotificationName(
                    didCommit, object: nil, userInfo: nil, deliverImmediately: true)
            }
            FileHandle.standardOutput.write(data + Data([10]))
        } catch {
            let message = ["error": error.localizedDescription]
            let data = (try? JSONEncoder().encode(message)) ?? Data(#"{"error":"unknown"}"#.utf8)
            FileHandle.standardError.write(data + Data([10]))
            exit(1)
        }
    }

    enum Command: String {
        case boards, list, get, create, update, move, archive, restore, order
    }

    struct Request {
        let command: Command
        let order: OrderModuleCLI?
        var writes: Bool { order?.writes ?? ![.boards, .list, .get].contains(command) }
        let id: String?
        let options: [String: String]

        init(_ args: [String]) throws {
            var rest = args[...]
            guard let name = rest.popFirst(), let command = Command(rawValue: name) else {
                throw BoardError("未知命令，请查看 --help")
            }
            self.command = command
            if command == .order {
                order = try OrderModuleCLI(rest)
                id = nil
                options = [:]
                return
            }
            order = nil
            let fields: Set<String> = ["title","client","brand","priority","tags","notes","due","add-item","samples","links"]
            let allowed: Set<String> = switch command {
            case .list: ["board","stage","search","status"]
            case .create: fields.union(["board","stage"])
            case .update: fields.union(["done","undo"])
            case .move: ["stage"]
            default: []
            }
            if [.boards, .list, .create].contains(command) {
                id = nil
            } else {
                guard let value = rest.popFirst(), !value.hasPrefix("--") else { throw BoardError("缺少订单 ID") }
                id = value
            }
            var options = [String: String]()
            while let flag = rest.popFirst() {
                let key = String(flag.dropFirst(2))
                guard flag.hasPrefix("--"), allowed.contains(key), options[key] == nil,
                      let value = rest.popFirst(), !value.hasPrefix("--") else {
                    throw BoardError("参数无效、重复或缺值：\(flag)")
                }
                options[key] = value
            }
            if command == .update && options.isEmpty { throw BoardError("请提供修改字段") }
            if command == .create && options["title"] == nil { throw BoardError("缺少 --title") }
            if command == .move && options["stage"] == nil { throw BoardError("缺少 --stage") }
            if options["done"] != nil && options["undo"] != nil { throw BoardError("请分开设置清单状态") }
            if options["samples"] != nil && options["links"] != nil {
                throw BoardError("请只指定一个关联参数。")
            }
            self.options = options
        }

        func execute(_ db: Database) throws -> Data {
            let dates = DateFormatter()
            dates.locale = Locale(identifier: "en_US_POSIX")
            dates.dateFormat = "yyyy-MM-dd"
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return try db.transaction(write: writes) {
                let data = try db.snapshot()
                if let order { return try order.execute(db, data, dates, encoder) }
                let board = options["board"]
                if let board, !data.boards.contains(where: { $0.id == board }) {
                    throw BoardError("看板不存在")
                }
                let stages = data.stages.filter { board == nil || $0.boardID == board }
                let stage = stages.first { $0.id == options["stage"] }
                if options["stage"] != nil && stage == nil { throw BoardError("阶段不存在或不属于该看板") }
                var card: Card
                switch command {
                case .boards:
                    return try encoder.encode(Snapshot(boards: data.boards, defaultBoardID: data.defaultBoardID, stages: data.stages))
                case .list:
                    let status = options["status"] ?? "active"
                    guard ["active","archived","all"].contains(status) else { throw BoardError("无效的 --status") }
                    let cards = data.cards.filter {
                        (board == nil || $0.boardID == board) && (stage == nil || $0.stageID == stage?.id)
                        && (status == "all" || $0.archived == (status == "archived"))
                        && $0.matches(options["search"] ?? "")
                    }
                    return try encoder.encode(cards.map { Output($0, dates) })
                case .create:
                    guard board != nil || stage != nil || Set(data.boards.map(\.kind)).count == data.boards.count else {
                        throw BoardError("存在多个看板，请指定 --board 或 --stage")
                    }
                    guard let target = stage ?? stages.first(where: { $0.boardID == (board ?? data.defaultBoardID) }) else { throw BoardError("缺少阶段") }
                    card = Card(boardID: target.boardID, stageID: target.id)
                default:
                    guard let found = data.cards.first(where: { $0.id == id }) else { throw BoardError("订单不存在") }
                    card = found
                    if command == .get { return try encoder.encode(Output(card, dates)) }
                    if command == .archive { card.archived = true; card.autoArchived = false }
                    if command == .restore && card.archived { card.restore() }
                    if let stage {
                        guard stage.boardID == card.boardID else { throw BoardError("不能跨看板移动") }
                        card.stageID = stage.id
                    }
                }
                if let value = options["title"] { card.title = value.trimmed }
                if let value = options["client"] { card.client = value.trimmed }
                if let value = options["brand"] { card.brand = value.trimmed }
                if let value = options["notes"] { card.notes = value }
                if let value = options["links"] ?? options["samples"] {
                    let ids = value.trimmed == "none" ? [] : value.components(separatedBy: ",").map(\.trimmed)
                    let valid = Set(data.cards.map(\.id)).subtracting([card.id])
                    guard ids.allSatisfy(valid.contains), Set(ids).count == ids.count else {
                        throw BoardError("关联卡片不存在、重复或指向自身。")
                    }
                    card.linkedCardIDs = ids
                }
                if let value = options["tags"] {
                    card.tags = Card.parseTags(value)
                }
                if let value = options["priority"] {
                    guard let priority = Priority(rawValue: value) else { throw BoardError("优先级无效") }
                    card.priority = priority
                }
                if let value = options["due"] {
                    if value == "none" { card.due = nil }
                    else if let date = dates.date(from: value), dates.string(from: date) == value { card.due = date }
                    else { throw BoardError("日期应为 YYYY-MM-DD 或 none") }
                }
                if let value = options["add-item"] {
                    guard !value.trimmed.isEmpty else { throw BoardError("事项不能为空") }
                    card.items.append(CheckItem(title: value.trimmed))
                }
                if let item = options["done"] ?? options["undo"] {
                    guard let index = card.items.firstIndex(where: { $0.id == item }) else {
                        throw BoardError("清单事项不存在")
                    }
                    card.items[index].done = options["done"] != nil
                }
                try db.save(card)
                guard let saved = try db.snapshot().cards.first(where: { $0.id == card.id }) else {
                    throw BoardError("无法回读订单")
                }
                return try encoder.encode(Output(saved, dates))
            }
        }
    }

    // Keep local file paths and bookmark data out of agent responses.
    private struct Output: Encodable {
        let id, boardID, stageID, title, client, brand, notes: String
        let priority: Priority
        let due: String?
        let archived: Bool
        let tags, linkedCardIDs: [String]
        let items: [CheckItem]
        let attachmentCount: Int
        let created, updated: Date

        init(_ card: Card, _ dates: DateFormatter) {
            id = card.id
            boardID = card.boardID
            stageID = card.stageID
            title = card.title
            client = card.client
            brand = card.brand
            notes = card.notes
            priority = card.priority
            due = card.due.map(dates.string)
            archived = card.archived
            tags = card.tags
            linkedCardIDs = card.linkedCardIDs
            items = card.items
            attachmentCount = card.files.count
            created = card.created
            updated = card.updated
        }
    }
}
