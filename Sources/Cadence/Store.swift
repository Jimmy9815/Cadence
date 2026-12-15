import SwiftUI
import UserNotifications

enum AppSection: String, Hashable, CaseIterable {
    case boards, orders

    var title: String { self == .boards ? "进度管理" : "订单管理" }
}

@MainActor @Observable
final class Store {
    @ObservationIgnored var draftOwnerID: String?
    @ObservationIgnored var unsavedDraftGuard: (() -> Bool)?
    private var database: Database?
    var data = Snapshot()
    let preferences: AppPreferences
    var showingSettings = false
    var openAISettings = false
    var section: AppSection = .boards {
        didSet { showingSettings = false }
    }
    private(set) var selection: String?
    var returnOrderID: String?

    func returnToOrder() {
        guard let id = returnOrderID else { return }
        returnOrderID = nil
        section = .orders
        selectedOrderID = activeOrders.first { $0.id == id }?.id ?? activeOrders.first?.id
    }

    private func applySnapshot(_ snapshot: Snapshot) {
        data = snapshot
        selection = board?.id
        selectedOrderID = selectedOrder?.id
    }

    var selectedOrderID: String?
    var orderDialog: OrderDialog?
    var activeOrders: [ProductionOrder] { data.orders.filter { !$0.archived } }
    var archivedOrders: [ProductionOrder] { data.orders.filter(\.archived) }
    var selectedOrder: ProductionOrder? {
        activeOrders.first { $0.id == selectedOrderID } ?? activeOrders.first
    }

    func selectOrder(_ id: String) {
        section = .orders
        selectedOrderID = id
    }

    func archiveOrder(_ order: ProductionOrder, restore: Bool = false) {
        var copy = order
        copy.archived = !restore
        copy.autoArchived = false
        copy.restoredAt = restore ? Date() : nil
        if change({ try $0.saveOrder(copy) }) {
            if restore { selectOrder(order.id); orderDialog = nil }
        }
    }

    func recordProduction(_ order: ProductionOrder, values: [String: String]) -> Bool {
        change { db in
            var quantities: [String: Double] = [:]
            for (id, text) in values where !text.trimmed.isEmpty {
                guard let amount = Double.parseQty(text) else { throw BoardError("请填写有效的产量。") }
                if amount != 0 { quantities[id] = amount }
            }
            try db.produce(order.id, quantities: quantities)
        }
    }

    var boards: [Board] { data.boards }
    var board: Board? {
        boards.first { $0.id == selection }
            ?? boards.first { $0.id == data.defaultBoardID }
            ?? boards.first
    }

    func activeCardCount(for boardID: String) -> Int {
        data.cards.filter { $0.boardID == boardID && !$0.archived }.count
    }

    func selectBoard(_ board: Board) {
        section = .boards
        selected = board.id
    }

    var selected: String {
        get { board?.id ?? "" }
        set {
            if boards.contains(where: { $0.id == newValue }) { selection = newValue }
        }
    }

    var archived: [Card] { cards(archived: true) }
    private func cards(archived: Bool) -> [Card] {
        let id = selected
        return data.cards.filter { $0.boardID == id && $0.archived == archived }
    }

    func createBoard(name: String, kind targetKind: BoardKind? = nil) -> Bool {
        let boardKind = targetKind ?? .custom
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
            applySnapshot(try database.snapshot())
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
            applySnapshot(try database!.snapshot())
            section = preferences.defaultSection
            remind()
        } catch { self.error = error.localizedDescription }
    }

    @discardableResult
    func change(_ action: (Database) throws -> Void) -> Bool {
        do {
            guard let database else { throw BoardError("数据库不可用") }
            try action(database)
            applySnapshot(try database.snapshot())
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

    func isLastProductionBoard(_ board: Board) -> Bool {
        board.kind == .production && !boards.contains { $0.kind == .production && $0.id != board.id }
    }

    func delete(_ board: Board) {
        guard !isLastProductionBoard(board) else {
            error = "请至少保留一个量产看板。"
            return
        }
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
        panel.nameFieldStringValue = "Cadence-\(format.string(from: .now)).json"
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
            alert.messageText = "恢复备份并覆盖当前看板及订单数据？"
            alert.informativeText = "恢复前会自动将当前数据库备份到同目录的 cadence.sqlite.bak，替换上一次备份。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "覆盖并恢复").hasDestructiveAction = true
            guard alert.runModal() == .alertSecondButtonReturn,
                  change({ try $0.restore(from: snapshot, keepingBackup: true) }) else { return }
            selection = data.boards.first?.id
            selectedOrderID = activeOrders.first?.id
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
