import SwiftUI

private enum Naming {
    case board(Board?)
    case stage(String, Stage?)
    var originalName: String {
        switch self {
        case .board(let board): board?.name ?? ""
        case .stage(_, let stage): stage?.name ?? ""
        }
    }

    var limit: TextLimit {
        if case .board = self { return .board }
        return .stage
    }

    var title: String {
        switch self {
        case .board(nil): "新建看板"
        case .board: "重命名看板"
        case .stage(_, nil): "添加阶段"
        case .stage: "重命名阶段"
        }
    }
}

enum BoardLaneLayout {
    static let minWidth: CGFloat = 264
    static let maxWidth: CGFloat = 420
    static let spacing: CGFloat = 14
    static let horizontalPadding: CGFloat = 20
    static let minDivisor: Int = 3

    static func laneWidth(containerWidth: CGFloat, stageCount: Int) -> CGFloat {
        let divisor = max(stageCount, minDivisor)
        let gaps = spacing * CGFloat(divisor - 1)
        let available = containerWidth - horizontalPadding * 2 - gaps
        let ideal = floor(available / CGFloat(divisor))
        return min(maxWidth, max(minWidth, ideal))
    }
}

enum WorkspaceLayout {
    static let toolbarHeight: CGFloat = 40
}

private struct MenuScope: Equatable {
    let section: AppSection
    let board: String?
    let order: String?
    let settings: Bool
    let settingsID: UUID
    let sidebar: Bool
    let dialog: Bool
}

struct BoardView: View {
    static func dismissEditor(_ current: inout Card?, id: String) -> Bool {
        guard current?.id == id else { return false }
        current = nil
        return true
    }

    @Bindable var store: Store
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("sidebarVisible") private var sidebarVisible = true
    @ViewState private var expandHovering = false
    @ViewState private var drag = CardDrag()
    @ViewState private var search = ""
    @ViewState private var client = ""
    @ViewState private var brand = ""
    @ViewState private var tag = ""
    @ViewState private var editor: Card?
    @ViewState private var archive: ArchiveFilters?
    @ViewState private var orderSearchFocusTick = 0
    @FocusState private var searchFocused: Bool

    private var workspaceTitle: String {
        if store.section == .boards {
            return store.board?.name ?? AppSection.boards.title
        }
        return store.selectedOrder?.po ?? store.section.title
    }

    private var hairline: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)
    }

    private func filteredArchive(stageID: String? = nil) -> ArchiveFilters {
        ArchiveFilters(stageID: stageID, query: search, client: client, brand: brand, tag: tag)
    }

    private var archived: [Card] {
        store.archived.filter {
            $0.matches(search)
            && BoardFilter.matches($0, client: client, brand: brand, tag: tag)
        }
    }
    @ViewState private var settingsBoard: String?
    @ViewState private var settingsPage = SettingsPage.general
    @ViewState private var settingsID = UUID()

    private func openSettings(_ board: Board? = nil) {
        settingsPage = board == nil ? .general : .boards
        settingsBoard = board?.id
        settingsID = UUID()
        store.showingSettings = true
    }

    @ViewState private var naming: Naming?
    @ViewState private var name = ""
    @FocusState private var nameFocused: Bool
    private var showingDialog: Bool { editor != nil || naming != nil || archive != nil || store.orderDialog != nil }
    private var filtered: [Card] {
        store.active.filter {
            BoardFilter.matches($0, client: client, brand: brand, tag: tag) && $0.matches(search)
        }
    }

    private func toggleSidebar() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.24)) {
            sidebarVisible.toggle()
        }
        if sidebarVisible {
            expandHovering = false
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(
                store: store,
                onCollapse: toggleSidebar,
                onExport: { store.export() },
                onName: { board in
                    name = board?.name ?? ""
                    naming = .board(board)
                },
                onSettings: openSettings
            )
            .frame(width: 212)
            .opacity(sidebarVisible ? 1 : 0)
            .frame(width: sidebarVisible ? 212 : 0, alignment: .trailing)
            .clipped()
            .allowsHitTesting(sidebarVisible && !showingDialog)
            .disabled(showingDialog || !sidebarVisible)
            .accessibilityHidden(showingDialog || !sidebarVisible)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if !sidebarVisible {
                        expandSidebarButton
                            .allowsHitTesting(!showingDialog)
                            .accessibilityHidden(showingDialog)
                    }
                    if !sidebarVisible || store.showingSettings {
                        let fullTitle = store.showingSettings ? "设置" : workspaceTitle
                        Text(fullTitle)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(fullTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.leading, sidebarVisible ? 20 : 0)
                    }
                    Spacer()
                }
                .padding(.leading, sidebarVisible ? 0 : 76)
                .padding(.trailing, 12)
                .frame(height: 29)
                .background(Color(nsColor: .windowBackgroundColor))
                .overlay(alignment: .bottom) {
                    if store.showingSettings {
                        hairline.frame(height: 1)
                    }
                }

                Group {
                    if store.showingSettings {
                        SettingsView(store: store, boardID: settingsBoard ?? "",
                                     page: settingsPage, openArchive: { board in
                            store.selectBoard(board)
                            archive = ArchiveFilters()
                        }, editStage: { boardID, stage in
                            name = stage?.name ?? ""
                            naming = .stage(boardID, stage)
                        }).id(settingsID)
                    } else if store.section == .orders {
                        OrderWorkspaceView(store: store, openCard: openCard, searchFocusTick: orderSearchFocusTick)
                            .id(store.selectedOrder?.id)
                    } else {
                        boardContent
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .disabled(showingDialog)
            .accessibilityHidden(showingDialog)
        }
        .ignoresSafeArea(.container, edges: .top)
        .dropdownHost(dismissOn: MenuScope(section: store.section, board: store.selection,
                                           order: store.selectedOrderID, settings: store.showingSettings,
                                           settingsID: settingsID, sidebar: sidebarVisible, dialog: showingDialog))
        .background {
            Group {
                Button("切换侧边栏", action: toggleSidebar)
                    .keyboardShortcut("s", modifiers: [.command, .option])
                    .disabled(showingDialog)
                Button("设置") { openSettings() }
                    .keyboardShortcut(",", modifiers: .command)
                    .disabled(showingDialog)
                Button("聚焦搜索") {
                    if store.section == .orders {
                        orderSearchFocusTick += 1
                    } else {
                        searchFocused = true
                    }
                }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(showingDialog || store.showingSettings || (store.section == .orders && store.selectedOrder == nil))
            }
            .hidden()
            .accessibilityHidden(true)
        }
        .onChange(of: store.openAISettings) {
            guard store.openAISettings else { return }
            store.openAISettings = false
            openSettings()
            settingsPage = .ai
        }
        .onChange(of: store.section) { reset() }
        .onChange(of: store.selected) { reset() }
        .overlay {
            if let dialog = store.orderDialog {
                OrderDialogs(store: store, dialog: dialog).dropdownHost()
            } else if let editor {
                CardEditor(store: store, card: editor, onOpenCard: openCard) {
                    guard Self.dismissEditor(&self.editor, id: editor.id) else { return }
                    store.returnToOrder()
                }
                .id(editor.id)
            } else if let naming {
                let canSaveName = !name.trimmed.isEmpty && !naming.limit.exceeds(name)
                BoardDialog(changed: name.trimmed != naming.originalName, canSave: canSaveName, save: saveName,
                            close: { self.naming = nil }) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(naming.title).font(.headline)
                        TextField("名称", text: $name).dialogField().focused($nameFocused).onSubmit(saveName)
                        LimitWarning(limit: naming.limit, text: name)
                        Button("保存", action: saveName)
                            .buttonStyle(BoardButton(primary: true))
                            .keyboardShortcut(.defaultAction).disabled(!canSaveName)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }.padding(20).frame(width: 340).onAppear { nameFocused = true }
                }
            } else if let filters = archive {
                BoardDialog(close: { archive = nil }) {
                    Archive(store: store, filters: filters) { archive = nil }
                }
            }
        }
        .alert("操作失败", isPresented: Binding(get: { store.error != nil && editor == nil },
                                              set: { if !$0 { store.error = nil } })) {
            Button("好") {}
        } message: { Text(store.error ?? "") }
    }

    private var expandSidebarButton: some View {
        Button(action: toggleSidebar) {
            Image(systemName: "sidebar.left")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(expandHovering ? Color.primary : Color.secondary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(expandHovering ? Color.primary.opacity(0.07) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { expandHovering = $0 }
        .help("展开侧边栏 (⌥⌘S)")
        .accessibilityLabel("展开侧边栏")
    }

    private var boardContent: some View {
        VStack(spacing: 0) {
            GeometryReader { toolbar(compact: $0.size.width < 950) }.frame(height: WorkspaceLayout.toolbarHeight)
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                GeometryReader { proxy in
                    let rows = Dictionary(grouping: filtered, by: \.stageID)
                    let history = Dictionary(grouping: archived, by: \.stageID)
                    let laneWidth = BoardLaneLayout.laneWidth(containerWidth: proxy.size.width,
                                                              stageCount: store.stages.count)
                    BoardScrollView(axes: .horizontal) {
                        HStack(alignment: .top, spacing: BoardLaneLayout.spacing) {
                            ForEach(Array(store.stages.enumerated()), id: \.element.id) { index, stage in
                                Lane(store: store, drag: drag, stage: stage, cards: rows[stage.id] ?? [],
                                     tint: stage.tint(at: index),
                                     editor: $editor, now: timeline.date, searching: !search.trimmed.isEmpty,
                                     historyCount: history[stage.id]?.count ?? 0,
                                     openHistory: { archive = filteredArchive(stageID: stage.id) }) { name = stage.name; naming = .stage(stage.boardID, stage) }
                                    .frame(width: laneWidth)
                                    .id(stage.id)
                            }
                        }
                        .padding(.horizontal, BoardLaneLayout.horizontalPadding)
                        .padding(.top, 10)
                        .padding(.bottom, 20)
                        .frame(height: proxy.size.height)
                    }
                    .coordinateSpace(name: "board")
                    .overlay(alignment: .topLeading) { DragPreview(drag: drag, stages: store.stages, store: store) }
                    .clipped()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { drag.size = $0 }
                    .onDisappear { drag.reset() }
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                        drag.cancel()
                    }
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func toolbar(compact: Bool) -> some View {
        HStack(spacing: compact ? 5 : 8) {
            let directory = ClientBrandDirectory(store.data.cards)
            filter("客户", directory.clients, $client)
                .onChange(of: client) { brand = directory.validFilter(brand, for: client) }
            filter("品牌", directory.brands(for: client), $brand)
            filter("标签", store.active.flatMap(\.tags), $tag)
            if !search.trimmed.isEmpty && !archived.isEmpty {
                Button("归档匹配 \(archived.count) 单") { archive = filteredArchive() }
                    .buttonStyle(.link)
                    .font(.system(size: 12.5))
                    .fixedSize()
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField("搜索订单、客户、品牌…", text: $search)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($searchFocused)
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 9)
            .frame(minWidth: 110, idealWidth: 186, maxWidth: 210)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(searchFocused ? Color.accentColor.opacity(0.65) : hairline, lineWidth: 0.75)
            )

            Button {
                archive = ArchiveFilters()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "archivebox")
                        .font(.system(size: 12))
                    if !compact { Text("归档库") }
                    if !store.archived.isEmpty {
                        Text("\(store.archived.count)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(BoardButton(height: 28))
            .fixedSize()
            .help("当前看板归档库")

            Button("新建订单", systemImage: "plus") {
                if let first = store.stages.first { editor = Card(boardID: first.boardID, stageID: first.id) }
            }
            .buttonStyle(BoardButton(primary: true, height: 28))
            .fixedSize()
            .keyboardShortcut("n")
            .disabled(store.stages.isEmpty)
        }
        .padding(.horizontal, compact ? 10 : 20)
        .frame(height: WorkspaceLayout.toolbarHeight)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func filter(_ title: String, _ values: [String], _ value: Binding<String>) -> some View {
        let items = Set(values + [value.wrappedValue]).subtracting(["", BoardFilter.uncategorized]).sorted()
        let icon = title == "客户" ? "person" : title == "品牌" ? "building.2" : "tag"
        let label = value.wrappedValue.isEmpty ? "全部" + title
            : value.wrappedValue == BoardFilter.uncategorized ? "未分类" : value.wrappedValue
        return BoardDropdown {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 11.5))
                Text(label).lineLimit(1)
                    .fixedSize(horizontal: value.wrappedValue.isEmpty, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                DisclosureMark()
            }
            .font(.system(size: 12.5))
            .padding(.horizontal, 4)
            .frame(width: 88)
            .frame(height: 28)
            .background(
                value.wrappedValue.isEmpty
                    ? (colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.045))
                    : Color.accentColor.opacity(0.14),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
        } content: { close in
            PanelList(count: items.count + 2) {
                PanelRow(title: "全部" + title, selected: value.wrappedValue.isEmpty) {
                    value.wrappedValue = ""
                    close()
                }
                ForEach(items, id: \.self) { item in
                    PanelRow(title: item, selected: value.wrappedValue == item) {
                        value.wrappedValue = item
                        close()
                    }
                }
                PanelRow(title: "未分类", selected: value.wrappedValue == BoardFilter.uncategorized) {
                    value.wrappedValue = BoardFilter.uncategorized
                    close()
                }
            }
        }
    }

    private func openCard(_ target: Card) {
        guard let current = store.data.cards.first(where: { $0.id == target.id }),
              let board = store.data.boards.first(where: { $0.id == current.boardID }) else {
            store.error = "该卡片已不存在。"
            return
        }
        if store.section == .orders { store.returnOrderID = store.selectedOrder?.id }
        store.selectBoard(board)
        editor = current
    }

    private func reset() { search = ""; client = ""; brand = ""; tag = "" }

    private func saveName() {
        let value = name.trimmed
        guard !value.isEmpty else {
            nameFocused = true
            store.error = "请先填写名称。"
            return
        }
        guard naming?.limit.exceeds(value) == false else { nameFocused = true; return }
        let saved: Bool
        switch naming {
        case .board(let board):
            if let board {
                saved = store.change { try $0.rename(board, to: value) }
            } else {
                saved = store.createBoard(name: value)
            }
        case .stage(let boardID, let existing):
            let stages = store.data.stages.filter { $0.boardID == boardID }
            guard store.data.boards.contains(where: { $0.id == boardID }),
                  existing == nil || stages.contains(where: { $0.id == existing?.id }) else {
                store.error = "看板或阶段已不存在。"
                return
            }
            var stage = existing ?? Stage(boardID: boardID, name: value, order: (stages.last?.order ?? 0) + 1)
            stage.name = value
            saved = store.change { try $0.save(stage) }
        case nil: return
        }
        if saved { naming = nil }
    }
}

// Disabling a macOS ScrollView removes the space occupied by legacy scroll bars.
// Keep the scroll view enabled while blocking input and disabling its contents.
struct BoardScrollView<Content: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    var axes: Axis.Set = .vertical
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(axes) {
            content().disabled(!isEnabled)
        }
        .environment(\.isEnabled, true)
        .allowsHitTesting(isEnabled)
    }
}

private struct Lane: View {
    let store: Store
    let drag: CardDrag
    let stage: Stage
    let cards: [Card]
    let tint: Color
    @Binding var editor: Card?
    let now: Date
    let searching: Bool
    let historyCount: Int
    let openHistory: () -> Void
    @ViewState private var expanded = false
    let rename: () -> Void
    @AppStorage private var sort: CardSort
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var targeted: Bool { drag.target == stage.id }

    init(store: Store, drag: CardDrag, stage: Stage, cards: [Card], tint: Color,
         editor: Binding<Card?>, now: Date, searching: Bool, historyCount: Int,
         openHistory: @escaping () -> Void, rename: @escaping () -> Void) {
        self.store = store
        self.drag = drag
        self.stage = stage
        self.cards = cards
        self.tint = tint
        _editor = editor
        self.now = now
        self.searching = searching
        self.historyCount = historyCount
        self.openHistory = openHistory
        self.rename = rename
        _sort = AppStorage(wrappedValue: .created, "stage.\(stage.id).sort")
    }

    private var sortMenu: some View {
        BoardDropdown(width: 198) {
            Image(systemName: "arrow.up.arrow.down")
                .frame(width: 24, height: 24)
        } content: { close in
            Text("卡片排序").font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 9).padding(.vertical, 4)
            ForEach(CardSort.allCases, id: \.self) { option in
                PanelRow(title: stage.done && option == .created ? "完成或恢复时间 · 最新在前" : option.label, selected: sort == option) {
                    sort = option
                    close()
                }
            }
        }
        .help(stage.done && sort == .created ? "完成或恢复时间 · 最新在前" : sort.label)
        .accessibilityLabel("\(stage.name)卡片排序")
        .accessibilityValue("\(sort.label)")
        .accessibilityIdentifier("stage.\(stage.id).sort")
    }

    private func orderCards(_ orders: [Card]) -> some View {
        ForEach(orders) { card in
            Face(card: card, stage: stage, store: store)
                .contentShape(Rectangle())
                .onTapGesture { editor = card }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("order.\(card.id)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { editor = card }
                .modifier(CardMovement(card: card, store: store, drag: drag))
                .boardContextMenu(width: 188) { close in
                    let folder = card.files.first(where: \.project)
                    CardContextMenu(stage: stage, stages: store.stages,
                                    onEdit: { close(); editor = card },
                                    onMove: { other in close(); store.update(card, stage: other.id) },
                                    onOpenFolder: folder.map { link in
                                        {
                                            close()
                                            do { NSWorkspace.shared.open(try link.resolve()) }
                                            catch { store.error = error.localizedDescription }
                                        }
                                    },
                                    onArchive: { close(); store.update(card, archived: true) },
                                    onDelete: { close(); store.delete(card) })
                }
        }
    }

    private var periodMenu: some View {
        let days = store.data.boards.first { $0.id == stage.boardID }?.archiveDays ?? 30
        return HStack(spacing: 4) {
            Text(searching ? "搜索结果" : cards.contains(where: { $0.restoredAt != nil }) ? "近 7 天及已恢复" : "最近 7 天")
            Spacer(minLength: 0)
            BoardDropdown(width: 176) {
                HStack(spacing: 4) {
                    Text("\(days) 天后自动归档")
                    DisclosureMark()
                }.foregroundStyle(.green)
            } content: { close in
                Text("当前看板 · 完成后归档").font(.caption).foregroundStyle(.secondary).padding(6)
                ForEach(Board.archivePeriods, id: \.self) { period in
                    PanelRow(title: "\(period) 天", icon: "archivebox", selected: period == days) {
                        close()
                        store.change { try $0.setArchiveDays(period, boardID: stage.boardID) }
                    }
                }
            }.help("按完成日期重新分组，手动恢复的订单将保留在看板上")
        }.font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 5)
    }

    private func historyControls(_ count: Int) -> some View {
        VStack(spacing: 0) {
            if count > 0 {
                Button { expanded.toggle() } label: {
                    HStack {
                        Label("更早完成", systemImage: "clock")
                        Spacer()
                        Text("\(count) 单").foregroundStyle(.secondary)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }.padding(12).contentShape(Rectangle())
                }
                Divider()
            }
            Button(action: openHistory) {
                HStack {
                    Label("历史归档", systemImage: "archivebox")
                    Spacer()
                    Text("\(historyCount) 单").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                }.padding(12).contentShape(Rectangle())
            }
        }.buttonStyle(.plain).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
    }

    var body: some View {
        let ordered = stage.done && sort == .created ? cards.sorted {
            ($0.restoredAt ?? $0.completedAt ?? $0.created) > ($1.restoredAt ?? $1.completedAt ?? $1.created)
        } : sort.ordered(cards)
        let group = stage.done && !searching
        let earlier = group ? ordered.filter { $0.isEarlier(at: now) } : []
        let recent = group ? ordered.filter { !$0.isEarlier(at: now) } : ordered
        VStack(spacing: 12) {
            HStack {
                Circle().fill(tint).frame(width: 9, height: 9)
                Text(stage.name).font(.headline).lineLimit(1)
                Text("\(cards.count)").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                sortMenu
                BoardDropdown(width: 168) {
                    Image(systemName: "ellipsis").frame(width: 24, height: 24)
                } content: { close in
                    PanelRow(title: "重命名", icon: "pencil") { close(); rename() }
                    let protected = store.isOnlyDoneStage(stage)
                    PanelRow(title: "删除阶段", icon: "trash", tint: .red) {
                        close()
                        store.delete(stage)
                    }
                    .disabled(protected)
                    .help(protected ? "请至少保留一个完成阶段。" : "删除阶段")
                }.accessibilityLabel("阶段操作")
                if !stage.done {
                    Button { editor = Card(boardID: stage.boardID, stageID: stage.id) } label: {
                        Image(systemName: "plus")
                    }.buttonStyle(.plain).help("在此阶段新建订单")
                        .accessibilityLabel("在\(stage.name)新建订单")
                        .accessibilityIdentifier("stage.\(stage.id).create")
                }
            }.padding(.horizontal, 5)
            if stage.done { periodMenu }
            BoardScrollView {
                LazyVStack(spacing: 10) {
                    if cards.isEmpty && !stage.done {
                        Button { editor = Card(boardID: stage.boardID, stageID: stage.id) } label: {
                            Label("新建订单", systemImage: "plus")
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .contentShape(Rectangle())
                                .overlay(RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(tint.opacity(0.32), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                        }.buttonStyle(.plain).foregroundStyle(.secondary).help("新建或拖入订单")
                    }
                    orderCards(recent)
                    if stage.done {
                        historyControls(earlier.count)
                        if expanded && !searching { orderCards(earlier) }
                    }
                }.padding(2)
            }
        }.padding(12)
            .background(tint.opacity(targeted ? 0.16 : 0.055), in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(targeted ? tint : .secondary.opacity(0.12)))
            .contentShape(Rectangle())
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: {
                drag.lanes[stage.id] = $0
            }
            .overlay {
                if !reduceMotion, let launch = drag.launch, launch.stageID == stage.id {
                    GoldenWillow(start: launch.start)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .task(id: launch.start) {
                            do { try await Task.sleep(for: .seconds(GoldenWillow.duration)) }
                            catch { return }
                            if drag.launch?.start == launch.start { drag.launch = nil }
                        }
                }
            }
            .onDisappear { drag.lanes[stage.id] = nil }
    }
}

@MainActor @Observable
final class CardDrag {
    var lanes: [String: CGRect] = [:]
    var size = CGSize.zero
    private(set) var card: Card?
    private(set) var target: String?
    private(set) var frame = CGRect.zero
    var launch: (stageID: String, start: Date)?
    private var cancelled = false
    private var monitor: Any?

    func destination(at point: CGPoint) -> String? {
        guard CGRect(origin: .zero, size: size).contains(point) else { return nil }
        return lanes.first { $0.value.contains(point) }?.key
    }

    func move(_ source: Card, from bounds: CGRect, value: DragGesture.Value) {
        guard !cancelled else { return }
        if card == nil {
            card = source
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return event }
                self?.cancel()
                return nil
            }
        }
        frame = bounds.offsetBy(dx: value.translation.width, dy: value.translation.height)
        let next = destination(at: value.location)
        if next != target { target = next }
    }

    func drop(_ current: Card, into id: String, store: Store) {
        guard current.stageID != id,
              let source = store.stages.first(where: { $0.id == current.stageID }),
              let target = store.stages.first(where: { $0.id == id }),
              store.update(current, stage: id) else { return }
        if !source.done && target.done { launch = (id, .now) }
    }

    func cancel() {
        guard card != nil else { return }
        reset()
        cancelled = true
    }

    func reset() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        card = nil
        target = nil
        cancelled = false
    }
}

private struct CardMovement: ViewModifier {
    let card: Card
    let store: Store
    let drag: CardDrag
    @ViewState private var bounds = CGRect.zero
    @GestureState private var moving = false

    func body(content: Content) -> some View {
        content
            .opacity(drag.card?.id == card.id ? 0 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { bounds = $0 }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("board"))
                .updating($moving) { _, moving, _ in moving = true }
                .onChanged { drag.move(card, from: bounds, value: $0) }
                .onEnded { value in
                    defer { drag.reset() }
                    guard drag.card?.id == card.id,
                          let id = drag.destination(at: value.location),
                          let current = store.active.first(where: { $0.id == card.id }) else { return }
                    drag.drop(current, into: id, store: store)
                })
            .onChange(of: moving) { if !moving { drag.reset() } }
            .onDisappear { if moving || drag.card?.id == card.id { drag.reset() } }
    }
}

// Only the overlay observes frame changes during pointer movement.
private struct DragPreview: View {
    let drag: CardDrag
    let stages: [Stage]
    let store: Store

    var body: some View {
        if let card = drag.card, let stage = stages.first(where: { $0.id == card.stageID }) {
            Face(card: card, stage: stage, store: store)
                .frame(width: drag.frame.width, height: drag.frame.height)
                .offset(x: drag.frame.minX, y: drag.frame.minY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension Text {
    func badge(_ color: Color) -> some View {
        self.font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4).background(color.opacity(0.11), in: Capsule())
    }
}

struct DueBadge: View {
    let date: Date
    var body: some View {
        let n = date.daysLeft()
        let urgency = Urgency(days: n)
        Text(n < 0 ? "逾期 \(-n) 天" : n == 0 ? "今天到期" : "剩 \(n) 天")
            .badge(urgency == .critical ? .red : urgency == .soon ? .orange : .green)
            .help(date.formatted(date: .long, time: .omitted))
    }
}

private struct CardDueLabel: View {
    let date: Date
    var body: some View {
        let n = date.daysLeft()
        let urgency = Urgency(days: n)
        let label = n < 0 ? "逾期 \(-n) 天" : n == 0 ? "今天到期" : "剩 \(n) 天"
        let content = HStack(spacing: 3) {
            Image(systemName: "clock")
                .font(.system(size: 10, weight: .medium))
            Text(label)
                .monospacedDigit()
        }
        .font(.caption.weight(urgency == .later ? .regular : .medium))
        .fixedSize()

        Group {
            switch urgency {
            case .critical:
                content
                    .foregroundStyle(.red)
                    .padding(.horizontal, 6).padding(.vertical, 2.5)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            case .soon:
                content
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6).padding(.vertical, 2.5)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            case .later:
                content
                    .foregroundStyle(.secondary)
            }
        }
        .help(date.formatted(date: .long, time: .omitted))
    }
}

private struct Face: View {
    let card: Card
    let stage: Stage
    let store: Store
    private var countdown: Date? { card.countdownDate(in: stage) }
    private var boardKind: BoardKind {
        store.data.boards.first(where: { $0.id == card.boardID })?.kind ?? .sample
    }

    var body: some View {
        let orders = store.data.orders.filter { order in order.links.contains { $0.cardID == card.id } }
        let firstShippedID = orders.first(where: \.isFullyShipped)?.id
        let showChecklistInFooter = !orders.isEmpty && !card.items.isEmpty
        let hasFooter = !card.linkedCardIDs.isEmpty || !card.files.isEmpty || showChecklistInFooter
            || countdown != nil || (stage.done && card.completedAt != nil)

        VStack(alignment: .leading, spacing: 10) {
            // Slot 1: Header (Title + Non-default Priority / Done Check)
            HStack(alignment: .top, spacing: 6) {
                Text(card.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .lineLimit(3)
                    .foregroundStyle(Color.primary.opacity(stage.done ? 0.65 : 1))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                if stage.done {
                    Image(systemName: "checkmark.circle")
                        .foregroundStyle(.green)
                        .fixedSize()
                } else if card.priority != .medium {
                    priorityBadge(card.priority)
                }
            }

            // Slot 2: Identity (Client & Brand)
            if !card.client.isEmpty || !card.brand.isEmpty {
                names
            }

            // Slot 3: Progress (Production Dual-Layer Order Bar OR Sample/Custom Checklist Bar)
            if !orders.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(orders) { order in
                        orderProgressRow(
                            order,
                            totalOrders: orders.count,
                            showMoveAction: !stage.done && !card.archived && order.id == firstShippedID
                        )
                    }
                }
            } else if !card.items.isEmpty {
                checklistProgressRow(card.items)
            }

            // Slot 4: Tags (Dedicated flow so multiple tags never get clipped)
            if !card.tags.isEmpty {
                Text(card.tags.map { "#" + $0 }.joined(separator: "  "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            // Slot 5: Unified Footer (Links, Files, Project Folder & Countdown / Completed)
            if hasFooter {
                VStack(spacing: 8) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: 1)
                    HStack(spacing: 8) {
                        HStack(spacing: 9) {
                            if !card.linkedCardIDs.isEmpty {
                                HStack(spacing: 3) {
                                    Image(systemName: "link")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("关联 \(card.linkedCardIDs.count)")
                                        .monospacedDigit()
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                                .fixedSize()
                                .help("已关联 \(card.linkedCardIDs.count) 张跨看板卡片")
                            }
                            if showChecklistInFooter {
                                HStack(spacing: 3) {
                                    Image(systemName: "checklist")
                                    Text("\(card.items.filter(\.done).count)/\(card.items.count)")
                                        .monospacedDigit()
                                }
                                .fixedSize()
                            }
                            if !card.files.isEmpty {
                                HStack(spacing: 3) {
                                    Image(systemName: "paperclip")
                                    Text("\(card.files.count)")
                                        .monospacedDigit()
                                }
                                .fixedSize()
                            }
                            if card.files.contains(where: \.project) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 11))
                                    .help("已绑定项目文件夹")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        Spacer(minLength: 4)

                        if stage.done, let completed = card.completedAt {
                            let date = Calendar.current.isDateInToday(completed) ? "今天" :
                                Calendar.current.isDateInYesterday(completed) ? "昨天" : completed.formatted(.dateTime.month().day())
                            Text((card.restoredAt == nil ? "" : "已恢复 · ") + date + "完成")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.green)
                                .fixedSize()
                        } else if let date = countdown {
                            CardDueLabel(date: date)
                        }
                    }
                }
                .padding(.top, 1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if stage.done {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.green.opacity(0.035))
                    .strokeBorder(Color.green.opacity(0.2))
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.primary.opacity(0.06))
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .leading) {
            if !stage.done && card.priority == .urgent {
                Rectangle()
                    .fill(Color.red)
                    .frame(width: 3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.07), radius: 2.5, y: 1)
    }

    @ViewBuilder
    private func priorityBadge(_ priority: Priority) -> some View {
        switch priority {
        case .urgent, .high:
            let color: Color = priority == .urgent ? .red : .orange
            HStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 5.5, height: 5.5)
                Text(priority.label)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .fixedSize()
        case .low:
            Text(priority.label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                .fixedSize()
        case .medium:
            EmptyView()
        }
    }

    @ViewBuilder
    private func orderProgressRow(_ order: ProductionOrder, totalOrders: Int, showMoveAction: Bool) -> some View {
        let producedRatio: Double = order.isFullyShipped
            ? 1
            : (order.total > 0 && order.produced.isFinite ? min(max(order.produced / order.total, 0), 1) : 0)
        let shippedRatio: Double = order.isFullyShipped
            ? 1
            : (order.total > 0 && order.shipped.isFinite ? min(max(order.shipped / order.total, 0), 1) : 0)
        let outerRatio = max(producedRatio, shippedRatio)
        let isIdle = outerRatio == 0

        let shipBarColor: Color = order.isFullyShipped ? .green : (order.overdue ? .red : .accentColor)
        let prodBarColor: Color = order.isFullyShipped
            ? Color.green.opacity(0.28)
            : (order.overdue ? Color.red.opacity(0.24) : Color.accentColor.opacity(0.28))

        let tooltip = [
            order.po.isEmpty ? nil : order.po,
            "已生产 \(orderPercent(order.produced, order.total))",
            "已出货 \(orderPercent(order.shipped, order.total))"
        ].compactMap { $0 }.joined(separator: " · ")

        VStack(alignment: .leading, spacing: 5) {
            if totalOrders > 1, !order.po.isEmpty {
                Text(order.po)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                if order.isFullyShipped {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("已出齐")
                            .fontWeight(.medium)
                            .foregroundStyle(.green)
                    }
                    .font(.caption)
                    Spacer(minLength: 4)
                    if showMoveAction,
                       let doneStage = store.data.stages.first(where: { $0.boardID == card.boardID && $0.done }) {
                        Button {
                            store.update(card, stage: doneStage.id)
                        } label: {
                            Text("移入已完成")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 7).padding(.vertical, 2.5)
                                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text("100%")
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(.green)
                    }
                } else if isIdle {
                    Text("待排产")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text("0%")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(shipBarColor)
                            .frame(width: 6, height: 6)
                        Text("出货")
                            .foregroundStyle(.secondary)
                        Text(orderPercent(order.shipped, order.total))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                            .foregroundStyle(order.overdue ? .red : .primary)
                    }
                    .font(.caption)
                    .fixedSize()
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(prodBarColor)
                            .frame(width: 6, height: 6)
                        Text("生产")
                            .foregroundStyle(.secondary)
                        Text(orderPercent(order.produced, order.total))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .fixedSize()
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    if outerRatio > 0 {
                        Capsule()
                            .fill(prodBarColor)
                            .frame(width: max(4, geo.size.width * outerRatio))
                    }
                    if shippedRatio > 0 {
                        Capsule()
                            .fill(shipBarColor)
                            .frame(width: max(4, geo.size.width * shippedRatio))
                    }
                }
            }
            .frame(height: 5)
        }
        .help(tooltip)
    }

    @ViewBuilder
    private func checklistProgressRow(_ items: [CheckItem]) -> some View {
        let doneCount = items.filter(\.done).count
        let totalCount = items.count
        let ratio = totalCount > 0 ? Double(doneCount) / Double(totalCount) : 0
        let allDone = totalCount > 0 && doneCount == totalCount
        let label = boardKind == .sample ? "打样清单" : "子任务"

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "checklist")
                        .font(.system(size: 10.5))
                    Text(label)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text("\(doneCount)/\(totalCount)")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(allDone ? .green : .primary)
                    .fixedSize()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    if ratio > 0 {
                        Capsule()
                            .fill(allDone ? Color.green : Color.indigo)
                            .frame(width: max(4, geo.size.width * ratio))
                    }
                }
            }
            .frame(height: 5)
        }
    }

    private var names: some View {
        HStack(spacing: 6) {
            if !card.client.isEmpty {
                Text(card.client)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary.opacity(0.78))
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    .help(card.client)
            }
            if !card.client.isEmpty && !card.brand.isEmpty {
                Text("·")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            if !card.brand.isEmpty {
                Text(card.brand)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(card.brand)
            }
        }
    }
}

private struct ArchiveFilters {
    var stageID: String?
    var query = ""
    var client = ""
    var brand = ""
    var tag = ""

    var summary: String {
        [("客户", client), ("品牌", brand), ("标签", tag)]
            .filter { !$0.1.isEmpty }
            .map { label, value in "\(label) \(value == BoardFilter.uncategorized ? "未分类" : value)" }
            .joined(separator: " · ")
    }
}

private struct Archive: View {
    let store: Store
    @ViewState var filters: ArchiveFilters
    let dismiss: () -> Void
    var body: some View {
        VStack {
            HStack {
                Text(filters.stageID == nil ? "归档库" : "历史归档").font(.title2.bold())
                TextField("搜索当前看板", text: $filters.query).dialogField()
                Button("完成", action: dismiss).buttonStyle(BoardButton(primary: true)).keyboardShortcut(.cancelAction)
            }.padding()
            let summary = filters.summary
            if !summary.isEmpty || !filters.query.trimmed.isEmpty {
                HStack {
                    Text(summary).foregroundStyle(.secondary).lineLimit(2).help(summary)
                    Spacer()
                    Button("清除筛选") { filters = ArchiveFilters(stageID: filters.stageID) }
                        .buttonStyle(BoardButton(height: 28))
                }.padding(.horizontal)
            }
            let rows = store.archived.filter {
                $0.matches(filters.query)
                && (filters.stageID == nil || $0.stageID == filters.stageID)
                && BoardFilter.matches($0, client: filters.client, brand: filters.brand, tag: filters.tag)
            }.sorted { ($0.completedAt ?? $0.updated) > ($1.completedAt ?? $1.updated) }
            List(rows) { card in
                HStack {
                    Text(card.title).bold()
                    Text([card.client, card.brand].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary)
                    Spacer()
                    if let completed = card.completedAt {
                        Text(completed, style: .date).foregroundStyle(.secondary)
                    }
                    Button("恢复") { if store.update(card, archived: false) { dismiss() } }
                    Button("永久删除", role: .destructive) { store.delete(card) }
                }.buttonStyle(BoardButton(height: 28)).padding(.vertical, 5)
            }.overlay { if rows.isEmpty { ContentUnavailableView("暂无匹配订单", systemImage: "archivebox") } }
        }.frame(width: 630, height: 440)
    }
}

private struct CardContextMenu: View {
    let stage: Stage
    let stages: [Stage]
    let onEdit: () -> Void
    let onMove: (Stage) -> Void
    let onOpenFolder: (() -> Void)?
    let onArchive: () -> Void
    let onDelete: () -> Void
    @ViewState private var showStages = false

    var body: some View {
        let targets = Array(stages.enumerated()).filter { $0.element.id != stage.id }
        PanelRow(title: "编辑订单", icon: "pencil", action: onEdit)
        if !targets.isEmpty {
            Button { showStages.toggle() } label: {
                HStack(spacing: 9) {
                    Image(systemName: "arrow.right.square").frame(width: 16)
                    Text("移动到").lineLimit(1)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showStages ? 90 : 0))
                }
                .padding(.horizontal, 9).frame(height: 32).contentShape(Rectangle())
            }
            .buttonStyle(PanelButton(selected: showStages))
            if showStages {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(targets, id: \.element.id) { index, other in
                        PanelRow(title: other.name, dot: other.tint(at: index)) {
                            onMove(other)
                        }
                    }
                }
                .padding(.leading, 10)
            }
        }
        if let onOpenFolder {
            PanelRow(title: "打开项目文件夹", icon: "folder", action: onOpenFolder)
        }
        Divider().padding(.vertical, 2)
        PanelRow(title: "归档", icon: "archivebox", action: onArchive)
        PanelRow(title: "删除", icon: "trash", tint: .red, action: onDelete)
    }
}
