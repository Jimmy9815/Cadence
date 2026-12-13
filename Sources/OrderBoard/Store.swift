import SwiftUI
import UserNotifications

enum AppSection: Hashable, CaseIterable {
    case sample, production, orders

    var title: String {
        switch self {
        case .sample: BoardKind.sample.label
        case .production: BoardKind.production.label
        case .orders: "订单"
        }
    }

    var icon: String {
        switch self {
        case .sample: "square.stack.3d.up"
        case .production: "shippingbox"
        case .orders: "list.clipboard"
        }
    }
}

@MainActor @Observable
final class Store {
    private var database: Database?
    var data = Snapshot()
    var section: AppSection = .sample {
        didSet {
            if section != .orders { kind = section == .production ? .production : .sample }
        }
    }
    private(set) var kind: BoardKind = .sample
    private var selections: [BoardKind: String] = [:]

    var boards: [Board] { boards(of: kind) }
    func boards(of kind: BoardKind) -> [Board] {
        data.boards.filter { $0.kind == kind }
    }

    func activeCardCount(for boardID: String) -> Int {
        data.cards.filter { $0.boardID == boardID && !$0.archived }.count
    }

    func selectBoard(_ board: Board) {
        section = board.kind == .production ? .production : .sample
        selected = board.id
    }

    var selected: String {
        get {
            let choices = boards
            return choices.first { $0.id == selections[kind] }?.id
                ?? choices.first { $0.id == data.defaultBoardID }?.id
                ?? choices.first?.id ?? ""
        }
        set {
            if boards.contains(where: { $0.id == newValue }) { selections[kind] = newValue }
        }
    }

    var archived: [Card] { cards(archived: true) }
    private func cards(archived: Bool) -> [Card] {
        let id = selected
        return data.cards.filter { $0.boardID == id && $0.archived == archived }
    }

    func createBoard(name: String, kind targetKind: BoardKind? = nil) -> Bool {
        let boardKind = targetKind ?? kind
        let board = Board(name: name, order: (data.boards.last?.order ?? -1) + 1, kind: boardKind)
        guard change({ try $0.create(board) }) else { return false }
        selectBoard(board)
        return true
    }

    var error: String?
    var hotkeyAvailable = false
    var stages: [Stage] {
        let id = selected
        return data.stages.filter { $0.boardID == id }
    }
    var active: [Card] { cards(archived: false) }
    var upcoming: [Card] {
        let done = Set(data.stages.filter(\.done).map(\.id))
        return data.cards.filter { !$0.archived && !done.contains($0.stageID) && $0.due != nil }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }

    private var version = 0
    private var snapshotDay = Calendar.current.startOfDay(for: .now)

    func refreshIfChanged() {
        guard let database else { return }
        do {
            let current = try database.dataVersion()
            let day = Calendar.current.startOfDay(for: .now)
            guard current != version || day != snapshotDay else { return }
            data = try database.snapshot()
            version = current
            snapshotDay = day
            remind()
        } catch { self.error = error.localizedDescription }
    }

    func watchChanges() async {
        while !Task.isCancelled {
            refreshIfChanged()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    init(_ provider: any DatabasePathProvider = ApplicationSupportPath()) {
        do {
            database = try Database(provider)
            version = try database!.dataVersion()
            data = try database!.snapshot()
            if data.boards.first(where: { $0.id == data.defaultBoardID })?.kind == .production {
                section = .production
                kind = .production
            }
            selected = data.defaultBoardID ?? ""
            remind()
        } catch { self.error = error.localizedDescription }
    }

    @discardableResult
    func change(_ action: (Database) throws -> Void) -> Bool {
        do {
            guard let database else { throw BoardError("数据库不可用") }
            try action(database)
            data = try database.snapshot()
            remind()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func update(_ card: Card, stage: String? = nil, archived: Bool? = nil) -> Bool {
        var copy = card
        copy.stageID = stage ?? card.stageID
        if archived == false { copy.restore() }
        if archived == true { copy.archived = true; copy.autoArchived = false }
        return change { try $0.applyDraft(copy) }
    }

    func delete(_ board: Board) {
        let count = data.cards.filter { $0.boardID == board.id }.count
        let alert = NSAlert()
        alert.messageText = "永久删除看板「\(board.name)」？"
        alert.informativeText = "将删除全部阶段和 \(count) 个订单（含归档），无法撤销。关联的本地文件将保留。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "永久删除").hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { change { try $0.remove(board) } }
    }

    func delete(_ card: Card) {
        let alert = NSAlert()
        alert.messageText = "永久删除「\(card.title)」？"
        alert.informativeText = "此操作无法撤销。关联的本地文件将保留。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "永久删除").hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { change { try $0.applyDraft(card, deleting: true) } }
    }

    func confirmRemoval(kind: String, name: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "从\(kind)库删除「\(name)」？"
        alert.informativeText = "将从所有订单（含归档）中移除该\(kind)，无法撤销。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "删除").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        let format = DateFormatter()
        format.dateFormat = "yyyyMMdd-HHmmss"
        panel.nameFieldStringValue = "业务看板-\(format.string(from: .now)).json"
        if panel.runModal() == .OK, let url = panel.url {
            do { try data.export(to: url) } catch { self.error = error.localizedDescription }
        }
    }

    private var reminders: Task<Void, Never>?
    private func remind() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        reminders?.cancel()
        let previous = reminders
        let cards = upcoming
        reminders = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let center = UNUserNotificationCenter.current()
            center.removeAllPendingNotificationRequests()
            let calendar = Calendar.current
            let dates = cards.compactMap { card -> (Card, Date)? in
                guard let due = card.due,
                      let date = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: due),
                      date > Date.now else { return nil }
                return (card, date)
            }
            guard !dates.isEmpty else { return }
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else { return }
                for (card, date) in dates.prefix(64) {
                    guard !Task.isCancelled else { return }
                    let content = UNMutableNotificationContent()
                    content.title = "订单今日到期"
                    content.body = card.title
                    content.sound = .default
                    let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                    try await center.add(UNNotificationRequest(identifier: card.id, content: content,
                        trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
                }
            } catch { NSLog("提醒设置失败 %@", error.localizedDescription) }
        }
    }
}
