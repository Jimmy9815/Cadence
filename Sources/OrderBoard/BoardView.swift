import SwiftUI

private enum Naming {
    case newBoard(BoardKind), renameBoard(Board), stage(Stage?)
    var originalName: String {
        switch self {
        case .newBoard: ""
        case .renameBoard(let board): board.name
        case .stage(let stage): stage?.name ?? ""
        }
    }

    var limit: TextLimit {
        switch self {
        case .newBoard, .renameBoard: .board
        case .stage: .stage
        }
    }

    var title: String {
        switch self {
        case .newBoard(let kind): "新建\(kind.label)"
        case .renameBoard: "重命名看板"
        case .stage(nil): "添加阶段"
        case .stage: "重命名阶段"
        }
    }
}

struct BoardView: View {
    @Bindable var store: Store
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var sidebarVisible = true
    @ViewState private var expandHovering = false
    @ViewState private var drag = CardDrag()
    @ViewState private var search = ""
    @ViewState private var client = ""
    @ViewState private var brand = ""
    @ViewState private var tag = ""
    @ViewState private var editor: Card?
    @ViewState private var archive: ArchiveFilters?
    @FocusState private var searchFocused: Bool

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
    @ViewState private var naming: Naming?
    @ViewState private var name = ""
    @FocusState private var nameFocused: Bool
    private var showingDialog: Bool { editor != nil || naming != nil || archive != nil }
    private var board: Board? { store.data.boards.first { $0.id == store.selected } }
    private var filtered: [Card] {
        store.active.filter {
            BoardFilter.matches($0, client: client, brand: brand, tag: tag) && $0.matches(search)
        }
    }

    private func toggleSidebar() {
        withAnimation(.easeOut(duration: 0.18)) {
            sidebarVisible.toggle()
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if sidebarVisible {
                SidebarView(
                    store: store,
                    onCollapse: toggleSidebar,
                    onExport: { store.export() }
                )
                .disabled(showingDialog)
                .accessibilityHidden(showingDialog)
                .transition(.move(edge: .leading))
            }

            Group {
                if store.section == .orders {
                    ordersContent
                } else {
                    boardContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .disabled(showingDialog)
            .accessibilityHidden(showingDialog)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background {
            Group {
                Button("切换侧边栏", action: toggleSidebar)
                    .keyboardShortcut("\\", modifiers: .command)
                Button("聚焦搜索") { searchFocused = true }
                    .keyboardShortcut("f", modifiers: .command)
            }
            .hidden()
            .accessibilityHidden(true)
        }
        .onChange(of: store.section) { reset() }
        .onChange(of: store.selected) { reset() }
        .overlay {
            if let editor {
                CardEditor(store: store, card: editor) { self.editor = nil }
                    .id(editor.id)
            } else if let naming {
                let canSaveName = !name.trimmed.isEmpty && !naming.limit.exceeds(name)
                BoardDialog(changed: name.trimmed != naming.originalName, canSave: canSaveName, save: saveName,
                            close: { self.naming = nil }) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(naming.title).font(.headline)
                        TextField("名称", text: $name).focused($nameFocused).onSubmit(saveName)
                        LimitWarning(limit: naming.limit, text: name)
                        Button("保存", action: saveName)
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
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(expandHovering ? .primary : .secondary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(expandHovering ? Color.primary.opacity(0.07) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { expandHovering = $0 }
        .help("展开侧边栏 (⌘\\)")
        .accessibilityLabel("展开侧边栏")
    }

    private var ordersContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if !sidebarVisible {
                    expandSidebarButton
                }
                Text("订单")
                    .font(.system(size: 15, weight: .semibold))
                Text("出货进度")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.leading, sidebarVisible ? 20 : 78)
            .padding(.trailing, 20)
            .frame(height: 46)
            .background(Color(nsColor: .windowBackgroundColor))

            hairline.frame(height: 1)

            ContentUnavailableView("订单", systemImage: "list.clipboard",
                description: Text("P1 将接入 Excel 订单导入与出货进度看板。"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var boardContent: some View {
        VStack(spacing: 0) {
            header
            hairline.frame(height: 1)
            filterBar
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                GeometryReader { proxy in
                    let rows = Dictionary(grouping: filtered, by: \.stageID)
                    let history = Dictionary(grouping: archived, by: \.stageID)
                    BoardScrollView(axes: .horizontal) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(Array(store.stages.enumerated()), id: \.element.id) { index, stage in
                                Lane(store: store, drag: drag, stage: stage, cards: rows[stage.id] ?? [],
                                     tint: stage.tint(at: index),
                                     editor: $editor, now: timeline.date, searching: !search.trimmed.isEmpty,
                                     historyCount: history[stage.id]?.count ?? 0,
                                     openHistory: { archive = filteredArchive(stageID: stage.id) }) { name = stage.name; naming = .stage(stage) }
                                    .frame(width: max(264, (proxy.size.width - 82) / 4))
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .padding(.bottom, 20)
                        .frame(height: proxy.size.height)
                    }
                    .coordinateSpace(name: "board")
                    .overlay(alignment: .topLeading) { DragPreview(drag: drag, stages: store.stages) }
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
        .dropdownHost()
    }

    private var header: some View {
        let boardName = board?.name ?? "看板"
        let displayName = boardName.count > 16 ? String(boardName.prefix(16)) + "…" : boardName
        return HStack(spacing: 8) {
            if !sidebarVisible {
                expandSidebarButton
            }
            BoardDropdown(width: 224) {
                HStack(spacing: 6) {
                    Text(displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    if store.boards.count > 1 {
                        Text("\(store.boards.count)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    DisclosureMark()
                }
                .padding(.horizontal, 6)
                .frame(height: 28)
                .contentShape(Rectangle())
            } content: { close in
                if store.boards.count > 1 {
                    PanelList(count: store.boards.count) {
                        ForEach(store.boards) { item in
                            PanelRow(title: item.name,
                                     icon: item.id == store.data.defaultBoardID ? "star.fill" : "rectangle.split.3x1",
                                     selected: item.id == store.selected) {
                                store.selected = item.id
                                close()
                            }
                        }
                    }
                    Divider()
                }
                PanelRow(title: "新建\(store.kind.label)", icon: "plus") {
                    close(); name = ""; naming = .newBoard(store.kind)
                }
                if let board {
                    PanelRow(title: "重命名看板", icon: "pencil") {
                        close(); name = board.name; naming = .renameBoard(board)
                    }
                    if board.id == store.data.defaultBoardID {
                        PanelRow(title: "当前为默认看板", icon: "star.fill", tint: .secondary) {}.disabled(true)
                    } else {
                        PanelRow(title: "设为默认看板", icon: "star") {
                            close()
                            store.change { try $0.setDefault(board) }
                        }
                        PanelRow(title: "删除看板", icon: "trash", tint: .red) {
                            close()
                            store.delete(board)
                        }
                    }
                }
            }
            .help(boardName)

            Spacer(minLength: 10)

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
            .frame(width: 196, height: 28)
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
                    Text("归档库")
                    if !store.archived.isEmpty {
                        Text("\(store.archived.count)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(BoardButton(height: 28))
            .help("当前看板归档库")

            Button("添加阶段") { name = ""; naming = .stage(nil) }
                .buttonStyle(BoardButton(height: 28))
            Button("新建订单", systemImage: "plus") {
                if let first = store.stages.first { editor = Card(boardID: first.boardID, stageID: first.id) }
            }
            .buttonStyle(BoardButton(primary: true, height: 28))
            .keyboardShortcut("n")
            .disabled(store.stages.isEmpty)
        }
        .padding(.leading, sidebarVisible ? 16 : 76)
        .padding(.trailing, 20)
        .frame(height: 46)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            filter("客户", store.active.map(\.client), $client)
            filter("品牌", store.active.map(\.brand), $brand)
            filter("标签", store.active.flatMap(\.tags), $tag)
            if !client.isEmpty || !brand.isEmpty || !tag.isEmpty || !search.isEmpty {
                if !search.trimmed.isEmpty && !archived.isEmpty {
                    Button("归档匹配 \(archived.count) 单") { archive = filteredArchive() }
                        .buttonStyle(.link)
                        .font(.system(size: 12.5))
                }
                Button("清除", action: reset)
                    .buttonStyle(.link)
                    .font(.system(size: 12.5))
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 2)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func filter(_ title: String, _ values: [String], _ value: Binding<String>) -> some View {
        let items = Set(values + [value.wrappedValue]).subtracting(["", BoardFilter.uncategorized]).sorted()
        let icon = title == "客户" ? "person" : title == "品牌" ? "building.2" : "tag"
        let label = value.wrappedValue.isEmpty ? "全部" + title
            : value.wrappedValue == BoardFilter.uncategorized ? "未分类" : value.wrappedValue
        return BoardDropdown {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11.5))
                Text(label).lineLimit(1)
                    .fixedSize(horizontal: value.wrappedValue.isEmpty, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                DisclosureMark()
            }
            .font(.system(size: 12.5))
            .frame(width: 100)
            .padding(.horizontal, 9)
            .frame(height: 27)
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
        case .renameBoard(let existing):
            saved = store.change { try $0.rename(existing, to: value) }
        case .newBoard(let kind):
            saved = store.createBoard(name: value, kind: kind)
        case .stage(let existing):
            var stage = existing ?? Stage(boardID: store.selected, name: value, order: (store.stages.last?.order ?? 0) + 1)
            stage.name = value
            saved = store.change { try $0.save(stage) }
        case nil: return
        }
        if saved { naming = nil }
    }
}

// Disabling a macOS ScrollView removes the space occupied by legacy scroll bars.
// Keep the scroll view enabled while blocking input and disabling its contents.
private struct BoardScrollView<Content: View>: View {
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
            Face(card: card, stage: stage)
                .contentShape(Rectangle())
                .onTapGesture { editor = card }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("order.\(card.id)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { editor = card }
                .modifier(CardMovement(card: card, store: store, drag: drag))
                .contextMenu {
                    Button("编辑订单") { editor = card }
                    Menu("移动到") {
                        ForEach(store.stages.filter { $0.id != stage.id }) { other in
                            Button(other.name) { store.update(card, stage: other.id) }
                        }
                    }
                    if let folder = card.files.first(where: \.project) {
                        Button("打开项目文件夹") {
                            do { NSWorkspace.shared.open(try folder.resolve()) }
                            catch { store.error = error.localizedDescription }
                        }
                    }
                    Divider()
                    Button("归档") { store.update(card, archived: true) }
                    Button("删除", role: .destructive) { store.delete(card) }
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
                    PanelRow(title: "删除阶段", icon: "trash", tint: .red) {
                        close()
                        store.change { try $0.remove(stage) }
                    }
                }.accessibilityLabel("阶段操作")
                Button { editor = Card(boardID: stage.boardID, stageID: stage.id) } label: {
                    Image(systemName: "plus")
                }.buttonStyle(.plain).help("在此阶段新建订单")
                    .accessibilityLabel("在\(stage.name)新建订单")
                    .accessibilityIdentifier("stage.\(stage.id).create")
            }.padding(.horizontal, 5)
            if stage.done { periodMenu }
            BoardScrollView {
                LazyVStack(spacing: 10) {
                    if cards.isEmpty {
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

    var body: some View {
        if let card = drag.card, let stage = stages.first(where: { $0.id == card.stageID }) {
            Face(card: card, stage: stage)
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

private struct Face: View {
    let card: Card
    let stage: Stage
    private var countdown: Date? { card.countdownDate(in: stage) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(card.title).font(.system(size: 15, weight: .semibold)).lineLimit(3)
                Spacer()
                if stage.done {
                    Image(systemName: "checkmark.circle").foregroundStyle(.green)
                } else {
                    Text(card.priority.label).badge(card.priority.tint).fixedSize()
                }
            }
            if !card.client.isEmpty || !card.brand.isEmpty || countdown != nil {
                HStack {
                    if !card.client.isEmpty { Text(card.client).badge(.indigo).lineLimit(1) }
                    if !card.brand.isEmpty { Text(card.brand).badge(.teal).lineLimit(1) }
                    Spacer()
                    if let date = countdown { DueBadge(date: date).fixedSize() }
                }
            }
            if !card.tags.isEmpty {
                Text(card.tags.map { "#" + $0 }.joined(separator: "  ")).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            if stage.done || !card.items.isEmpty || !card.files.isEmpty || !card.linkedSampleCardIDs.isEmpty {
                HStack(spacing: 14) {
                    if !card.linkedSampleCardIDs.isEmpty {
                        Text("样品×\(card.linkedSampleCardIDs.count)").foregroundStyle(Color.accentColor)
                    }
                    if !card.items.isEmpty { Label("\(card.items.filter(\.done).count)/\(card.items.count)", systemImage: "checklist") }
                    if !card.files.isEmpty { Label("\(card.files.count)", systemImage: "paperclip") }
                    Spacer()
                    if let completed = card.completedAt, stage.done {
                        let date = Calendar.current.isDateInToday(completed) ? "今天" :
                            Calendar.current.isDateInYesterday(completed) ? "昨天" : completed.formatted(.dateTime.month().day())
                        Text((card.restoredAt == nil ? "" : "已恢复 · ") + date + "完成").foregroundStyle(.green)
                    }
                    if card.files.contains(where: \.project) { Image(systemName: "folder.fill") }
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
            .saturation(stage.done ? 0.4 : 1)
            .opacity(stage.done ? 0.65 : 1)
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
                TextField("搜索当前看板", text: $filters.query)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding()
            let summary = filters.summary
            if !summary.isEmpty || !filters.query.trimmed.isEmpty {
                HStack {
                    Text(summary).foregroundStyle(.secondary).lineLimit(2).help(summary)
                    Spacer()
                    Button("清除筛选") { filters = ArchiveFilters(stageID: filters.stageID) }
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
                }.padding(.vertical, 5)
            }.overlay { if rows.isEmpty { ContentUnavailableView("暂无匹配订单", systemImage: "archivebox") } }
        }.frame(width: 630, height: 440)
    }
}
