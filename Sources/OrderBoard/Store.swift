import SwiftUI
import UserNotifications

enum AppSection: String, Hashable, CaseIterable {
    case sample, production, orders

    var title: String {
        switch self {
        case .sample: BoardKind.sample.label
        case .production: BoardKind.production.label
        case .orders: "订单"
        }
    }

    func initialKind(in data: Snapshot) -> BoardKind {
        let fallback = data.boards.first { $0.id == data.defaultBoardID } ?? data.boards.first
        let desired: BoardKind = self == .production ? .production : .sample
        if self != .orders, data.boards.contains(where: { $0.kind == desired }) { return desired }
        return fallback?.kind ?? .sample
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
    @ObservationIgnored var draftOwnerID: String?
    @ObservationIgnored var unsavedDraftGuard: (() -> Bool)?
    private var database: Database?
    var data = Snapshot()
    let preferences: AppPreferences
    var showingSettings = false
    var section: AppSection = .sample {
        didSet {
            showingSettings = false
            if section != .orders { kind = section == .production ? .production : .sample }
        }
    }
    private(set) var kind: BoardKind = .sample
    private var selections: [BoardKind: String] = [:]

    var board: Board? { boards.first { $0.id == selected } }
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

    var menuBarUpcoming: [Card] {
        upcoming.filter { ($0.due?.daysLeft() ?? Int.max) <= preferences.menuBarUpcomingDays }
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

    init(_ provider: any DatabasePathProvider = ApplicationSupportPath(), preferences: AppPreferences = AppPreferences()) {
        self.preferences = preferences
        do {
            database = try Database(provider)
            version = try database!.dataVersion()
            data = try database!.snapshot()
            kind = preferences.defaultSection.initialKind(in: data)
            section = kind == .production ? .production : .sample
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

    func isOnlyDoneStage(_ stage: Stage) -> Bool {
        stage.done && !data.stages.contains { $0.boardID == stage.boardID && $0.done && $0.id != stage.id }
    }

    func delete(_ stage: Stage) {
        let alert = NSAlert()
        alert.messageText = "删除阶段「\(stage.name)」？"
        alert.informativeText = "此操作无法撤销。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "删除").hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { change { try $0.remove(stage) } }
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

    func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url))
            try snapshot.validateBackup()
            let alert = NSAlert()
            alert.messageText = "恢复备份并覆盖当前看板数据？"
            alert.informativeText = "恢复前会自动将当前数据库备份到同目录的 orderboard.sqlite.bak，替换上一次备份。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "覆盖并恢复").hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn,
                  change({ try $0.restore(from: snapshot, keepingBackup: true) }) else { return }
            selections.removeAll()
            if let board = data.boards.first(where: { $0.id == data.defaultBoardID }) { selectBoard(board) }
        } catch { self.error = error.localizedDescription }
    }

    private var reminders: Task<Void, Never>?
    var notificationStatus = "尚未请求"

    func refreshNotificationStatus() async {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: notificationStatus = "已开启"
        case .notDetermined: notificationStatus = "尚未请求"
        default: notificationStatus = "未授权"
        }
    }

    func remind() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        reminders?.cancel()
        let previous = reminders
        let cards = preferences.notificationsEnabled ? upcoming : []
        let lead = preferences.reminderLeadDays
        reminders = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let center = UNUserNotificationCenter.current()
            center.removeAllPendingNotificationRequests()
            let calendar = Calendar.current
            let now = Date.now
            let dates = cards.compactMap { card -> (Card, ReminderSchedule)? in
                guard let due = card.due,
                      let plan = ReminderSchedule.plan(for: due, leadDays: lead, now: now, calendar: calendar)
                else { return nil }
                return (card, plan)
            }.sorted { $0.1.date < $1.1.date }
            guard !dates.isEmpty else { return }
            do {
                let granted = try await center.requestAuthorization(options: [.alert, .sound])
                await self.refreshNotificationStatus()
                guard granted else { return }
                for (card, plan) in dates.prefix(64) {
                    guard !Task.isCancelled else { return }
                    let content = UNMutableNotificationContent()
                    content.title = plan.title
                    content.body = card.title
                    content.sound = .default
                    let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: plan.date)
                    try await center.add(UNNotificationRequest(identifier: card.id, content: content,
                        trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
                }
            } catch { NSLog("提醒设置失败 %@", error.localizedDescription) }
        }
    }
}
