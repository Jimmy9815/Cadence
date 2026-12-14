import SwiftUI
import UniformTypeIdentifiers

func orderPercent(_ value: Double, _ total: Double) -> String {
    guard total > 0, value.isFinite else { return "0%" }
    if value > 0 && (value / total * 100).rounded() == 0 { return "<1%" }
    return value >= total ? "100%" : "\(min(99, Int((value / total * 100).rounded())))%"
}

extension Double {
    var qty: String { formatted(.number.precision(.fractionLength(0...6))) }
}

struct OrderRing: View {
    let value: Double
    let total: Double
    let color: Color
    var width: CGFloat = 8
    var stock = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let end = total > 0 ? min(1, value / total) : 0
        let available = total > 0 ? min(1, (value + stock) / total) : 0
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.12), lineWidth: width)
            if available > end {
                Circle()
                    .trim(from: end, to: available)
                    .stroke(.orange.opacity(0.85), style: StrokeStyle(lineWidth: width, lineCap: .butt))
            }
            if end > 0 {
                Circle()
                    .trim(from: 0, to: end)
                    .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
        }
        .rotationEffect(.degrees(-90))
        .padding(width / 2)
        .animation(reduceMotion ? nil : .smooth, value: end)
        .animation(reduceMotion ? nil : .smooth, value: available)
    }
}

private struct OrderPanelModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let fill = colorScheme == .dark ? Color.white.opacity(0.045) : Color.white
        let stroke = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
        let shadow = colorScheme == .dark ? Color.clear : Color.black.opacity(0.035)
        content
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(fill)
                    .shadow(color: shadow, radius: 6, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(stroke, lineWidth: 0.75)
            )
    }
}

private extension View {
    func orderPanel() -> some View {
        modifier(OrderPanelModifier())
    }
}

struct OrderWorkspaceView: View {
    let store: Store
    let openCard: (Card) -> Void
    var searchFocusTick: Int = 0
    @ViewState private var search = ""
    @ViewState private var narrow = false
    @ViewState private var editing: String?
    @ViewState private var entryFrame = CGRect.zero
    @ViewState private var dropTargeted = false
    @ViewState private var poHovering = false
    @FocusState private var searchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var hairline: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)
    }

    var body: some View {
        Group {
            if let order = store.selectedOrder {
                VStack(spacing: 0) {
                    toolbar(order)
                        .padding(.horizontal, 20)
                        .frame(height: WorkspaceLayout.toolbarHeight)

                    ScrollView {
                        VStack(spacing: 16) {
                            let layout = narrow ? AnyLayout(VStackLayout(spacing: 12))
                                                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                            layout {
                                HStack(spacing: 12) {
                                    ProgressSummary(order: order, shipping: false)
                                    ProgressSummary(order: order, shipping: true)
                                }
                                OrderLinks(store: store, order: order, openCard: openCard)
                                    .id(order.id)
                                    .frame(maxWidth: narrow ? .infinity : 290)
                            }
                            .fixedSize(horizontal: false, vertical: true)

                            OrderSection(store: store, order: order, shipping: false, search: search,
                                         editing: $editing, entryFrame: $entryFrame)
                            OrderSection(store: store, order: order, shipping: true, search: search,
                                         editing: .constant(nil), entryFrame: .constant(.zero))
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        .padding(.bottom, 24)
                    }
                }
                .onGeometryChange(for: Bool.self) { $0.size.width < 960 } action: { narrow = $0 }
                .onChange(of: order.id) { editing = nil }
                .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { [previous = editing] tap in
                    if previous != nil, editing == previous, !entryFrame.contains(tap.location) {
                        editing = nil
                    }
                })
                .onChange(of: searchFocusTick) { searchFocused = true }
            } else {
                VStack(spacing: 0) {
                    Color.clear.frame(height: WorkspaceLayout.toolbarHeight).allowsHitTesting(false)
                    emptyState.frame(maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(dropTargeted ? 0.18 : 0.10))
                        .frame(width: 56, height: 56)
                    Image(systemName: dropTargeted ? "arrow.down.doc.fill" : "list.clipboard")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(spacing: 6) {
                    Text(dropTargeted ? "松开以导入订单表格" : "暂无进行中的订单")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("导入 Excel / CSV 采购单即可自动识别明细，集中跟踪生产进度与出货情况")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }

                HStack(spacing: 10) {
                    Button {
                        store.orderDialog = .upload
                    } label: {
                        Label("导入新订单", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(BoardButton(primary: true, height: 32, inset: 14))

                    Button("新建空白订单") {
                        store.orderDialog = .header(nil)
                    }
                    .buttonStyle(BoardButton(height: 32, inset: 14))
                }
                .padding(.top, 4)

                Text("支持直接将 .xlsx / .csv / .xls 文件拖入此区域")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 32)
            .frame(maxWidth: 440)
            .orderPanel()
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        Color.accentColor.opacity(dropTargeted ? 0.75 : 0),
                        style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                    )
            )

            if !store.archivedOrders.isEmpty {
                Button {
                    store.orderDialog = .archive
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "archivebox")
                            .font(.system(size: 11.5))
                        Text("查看已归档订单 (\(store.archivedOrders.count))")
                            .font(.system(size: 12.5))
                    }
                }
                .buttonStyle(.link)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let first = providers.first else { return false }
            first.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                let url = data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                Task { @MainActor in
                    if let url {
                        store.orderDialog = .uploadFile(url)
                    } else {
                        store.orderDialog = .upload
                    }
                }
            }
            return true
        }
    }

    private func toolbar(_ order: ProductionOrder) -> some View {
        HStack(spacing: 8) {
            Button {
                store.orderDialog = .header(order)
            } label: {
                HStack(spacing: 6) {
                    Text(order.po)
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "pencil")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .opacity(poHovering ? 1 : 0.45)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(poHovering ? Color.primary.opacity(0.06) : .clear)
                )
            }
            .buttonStyle(.plain)
            .onHover { poHovering = $0 }
            .help("点击编辑订单信息")

            if !order.client.isEmpty {
                Text(order.client).badge(.blue).lineLimit(1)
            }
            if !order.brand.isEmpty {
                Text(order.brand).badge(.purple).lineLimit(1)
            }
            if let due = order.due {
                DueBadge(date: due).fixedSize()
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField("搜索型号、规格…", text: $search)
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
            .frame(minWidth: 130, idealWidth: 186, maxWidth: 220)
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
                store.orderDialog = .item(order, nil)
            } label: {
                Label("新增明细", systemImage: "plus")
            }
            .buttonStyle(BoardButton(primary: true, height: 28, inset: 10))
            .fixedSize()

            BoardDropdown(width: 184, alignment: .trailing) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 28, height: 28)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            } content: { close in
                VStack(spacing: 2) {
                    PanelRow(title: "编辑订单信息", icon: "pencil") {
                        close()
                        store.orderDialog = .header(order)
                    }
                    PanelRow(
                        title: store.archivedOrders.isEmpty ? "订单归档库" : "订单归档库 (\(store.archivedOrders.count))",
                        icon: "archivebox"
                    ) {
                        close()
                        store.orderDialog = .archive
                    }
                    Divider().padding(.vertical, 2)
                    PanelRow(title: "归档本单", icon: "tray.and.arrow.down", tint: .orange) {
                        close()
                        store.archiveOrder(order)
                    }
                }
            }
            .help("更多订单操作")
        }
    }
}

private struct ProgressSummary: View {
    let order: ProductionOrder
    let shipping: Bool

    var body: some View {
        let value = shipping ? order.shipped : order.produced
        let total = order.total
        let color: Color = shipping ? (order.overdue ? .red : .green) : .blue
        let done = order.items.filter { (shipping ? $0.shipped : $0.produced) >= $0.ordered }.count

        HStack(spacing: 12) {
            OrderRing(value: value, total: total, color: color, width: 8.5, stock: shipping ? order.stock : 0)
                .frame(width: 74, height: 74)
                .overlay {
                    VStack(spacing: 1) {
                        Text(orderPercent(value, total))
                            .font(.system(size: 18, weight: .bold).monospacedDigit())
                            .foregroundStyle(color)
                        Text(shipping ? "出货" : "制作")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(shipping ? "出货进度" : "制作进度")
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer(minLength: 4)
                    Text("\(done)/\(order.items.count) 项" + (shipping ? "出齐" : "完成"))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.09), in: Capsule())
                }

                .lineLimit(1)
                .minimumScaleFactor(0.85)
                if !order.unitLabel.isEmpty {
                    Text("单位 · " + order.unitLabel)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                VStack(spacing: 6) {
                    metric(shipping ? "已出货" : "已制作", value, color, dot: color)
                    if shipping {
                        metric("在库现货", order.stock, order.stock > 0 ? .orange : .secondary, dot: .orange)
                        metric("总欠货", max(0, total - value), max(0, total - value) > 0 ? .primary : .secondary, dot: .secondary.opacity(0.45))
                    } else {
                        metric("待生产", max(0, total - value), max(0, total - value) > 0 ? .primary : .secondary, dot: .secondary.opacity(0.45))
                        metric("订购总数", total, .secondary, dot: .secondary.opacity(0.25))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .orderPanel()
    }

    private func metric(_ title: String, _ value: Double, _ color: Color, dot: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dot)
                .frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value.qty)
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(color)
        }
        .lineLimit(1)
    }
}

private struct OrderLinks: View {
    let store: Store
    let order: ProductionOrder
    let openCard: (Card) -> Void
    @ViewState private var showAll = false
    @ViewState private var notesHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let boards = Set(store.boards.filter { $0.kind == .production }.map(\.id))
        let linked = Set(order.links.map(\.cardID))
        let linkedCards = store.data.cards.filter { linked.contains($0.id) }
        let available = store.data.cards.filter { boards.contains($0.boardID) && !$0.archived && !linked.contains($0.id) }

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("量产联动与备注")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer(minLength: 4)
                if let due = order.due {
                    Label(due.formatted(date: .numeric, time: .omitted), systemImage: "calendar")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("未设交期")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
            }

            if linkedCards.isEmpty {
                HStack(spacing: 6) {
                    Button {
                        store.change { try $0.generateCard(order) }
                    } label: {
                        Label("生成量产卡", systemImage: "plus")
                    }
                    .buttonStyle(BoardButton(height: 26, inset: 9))

                    linkPicker(available)
                }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(linkedCards.prefix(showAll ? linkedCards.count : 2)) { card in
                        LinkedCardChip(card: card, open: { openCard(card) }) {
                            store.change { try $0.linkCard(card.id, orderID: order.id, remove: true) }
                        }
                    }
                    HStack(spacing: 6) {
                        if linkedCards.count > 2 {
                            Button(showAll ? "收起关联卡片" : "另有 \(linkedCards.count - 2) 张关联卡片") {
                                showAll.toggle()
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 11))
                        }
                        Spacer(minLength: 0)
                        linkPicker(available, compact: true)
                    }
                }
            }

            Spacer(minLength: 0)

            Button {
                store.orderDialog = .header(order)
            } label: {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "note.text")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .padding(.top, 1.5)
                    Text(order.notes.trimmed.isEmpty ? "点击添加订单备注…" : order.notes)
                        .font(.system(size: 12))
                        .foregroundStyle(order.notes.trimmed.isEmpty ? .tertiary : .secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(colorScheme == .dark
                              ? Color.white.opacity(notesHovering ? 0.06 : 0.035)
                              : Color.black.opacity(notesHovering ? 0.05 : 0.03))
                )
            }
            .buttonStyle(.plain)
            .onHover { notesHovering = $0 }
            .help(order.notes.trimmed.isEmpty ? "编辑订单备注" : order.notes)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .orderPanel()
    }

    private func linkPicker(_ available: [Card], compact: Bool = false) -> some View {
        BoardDropdown(width: 300, alignment: .trailing) {
            HStack(spacing: 4) {
                Image(systemName: "link")
                    .font(.system(size: 11))
                Text(compact ? "关联更多" : "关联已有量产卡")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(compact ? .secondary : .primary)
            .padding(.horizontal, compact ? 6 : 9)
            .frame(height: compact ? 22 : 26)
            .background(
                Color.secondary.opacity(compact ? 0.06 : 0.08),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
        } content: { close in
            LinkCandidates(cards: available, stages: store.data.stages) { card in
                close()
                store.change { try $0.linkCard(card.id, orderID: order.id) }
            }
        }
    }
}

private struct LinkCandidates: View {
    let cards: [Card]
    let stages: [Stage]
    let select: (Card) -> Void
    @ViewState private var query = ""

    var body: some View {
        let matches = cards.filter { card in
            query.trimmed.isEmpty || [card.title, card.client, card.brand].contains {
                $0.localizedCaseInsensitiveContains(query.trimmed)
            }
        }
        VStack {
            TextField("搜索标题、客户或品牌", text: $query)
                .textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if matches.isEmpty {
                        Text(cards.isEmpty ? "暂无可关联的量产卡" : "没有匹配的卡片")
                            .foregroundStyle(.secondary).padding(8)
                    }
                    ForEach(matches) { card in
                        let stage = stages.first { $0.id == card.stageID }?.name ?? "未知阶段"
                        Button { select(card) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(card.title)
                                Text([card.client.isEmpty ? "未设客户" : card.client,
                                      card.brand.isEmpty ? "未设品牌" : card.brand, stage].joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: min(220, CGFloat(max(1, matches.count)) * 50))
        }
    }
}

private struct LinkedCardChip: View {
    let card: Card
    let open: () -> Void
    let unlink: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Button(action: open) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                    Text(card.title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: unlink) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .opacity(hovering ? 1 : 0)
            .allowsHitTesting(hovering)
            .help("解除关联")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.accentColor.opacity(hovering ? 0.11 : 0.07))
        )
        .onHover { hovering = $0 }
    }
}

private struct OrderSection: View {
    let store: Store
    let order: ProductionOrder
    let shipping: Bool
    let search: String
    @Binding var editing: String?
    @Binding var entryFrame: CGRect
    @ViewState private var drafts: [String: String] = [:]
    @ViewState private var shipment: OrderItem?
    @ViewState private var submitted: String?
    @ViewState private var p2 = false
    @FocusState private var focused: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var expanded: Bool { shipping ? store.preferences.shippingExpanded : store.preferences.productionExpanded }
    private var color: Color { shipping ? (order.overdue ? .red : .green) : .blue }
    private var value: Double { shipping ? order.shipped : order.produced }
    private func current(_ item: OrderItem) -> Double { shipping ? item.shipped : item.produced }

    private var hairline: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.06)
    }

    private var rows: [OrderItem] {
        func rank(_ item: OrderItem) -> Int {
            current(item) >= item.ordered ? 2 : current(item) > 0 ? 0 : 1
        }
        return order.items
            .filter { search.trimmed.isEmpty || $0.title.localizedCaseInsensitiveContains(search.trimmed) }
            .sorted { rank($0) < rank($1) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

            if expanded {
                hairline.frame(height: 1)

                HStack(spacing: 12) {
                    Text("型号 / 料号与规格").frame(maxWidth: .infinity, alignment: .leading)
                    Text(shipping ? "已出货 / 订购" : "已制作 / 订购").frame(width: 136, alignment: .trailing)
                    Text(shipping ? "欠货" : "待产").frame(width: 74, alignment: .trailing)
                    Text("进度").frame(width: 148, alignment: .leading)
                    Text(shipping ? "在库 / 操作" : "操作").frame(width: 144, alignment: .trailing)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background(colorScheme == .dark ? Color.white.opacity(0.025) : Color.black.opacity(0.022))

                let filtered = rows
                if filtered.isEmpty {
                    VStack(spacing: 6) {
                        Text(search.isEmpty ? "暂无订单明细" : "没有匹配的明细")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                        if search.isEmpty {
                            Text("点击右上角「新增明细」添加生产条目")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                hairline.frame(height: 1).padding(.horizontal, 16)
                            }
                            OrderItemRow(
                                item: item,
                                shipping: shipping,
                                color: color,
                                isEditing: editing == item.id,
                                onEditItem: { store.orderDialog = .item(order, item) },
                                onShipStock: { shipment = item },
                                onToggleEntry: { [previous = editing] in
                                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.18)) {
                                        editing = previous == item.id ? nil : item.id
                                        submitted = nil
                                    }
                                }
                            )
                            if editing == item.id {
                                quickEntry(item)
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                    }
                    .padding(.bottom, 4)
                }
            }
        }
        .orderPanel()
        .onChange(of: expanded) { if !expanded { editing = nil } }
        .onChange(of: search) { editing = nil }
        .alert("确认发出现货？", isPresented: Binding(
            get: { shipment != nil }, set: { if !$0 { shipment = nil } }
        ), presenting: shipment) { item in
            Button("取消", role: .cancel) {}
            Button("确认出货") {
                guard order.items.first(where: { $0.id == item.id })?.stock == item.stock else {
                    store.error = "现货数量已变化，请重新确认。"
                    return
                }
                store.change { try $0.shipStock(order, itemID: item.id) }
            }
        } message: { item in
            Text("款号：\(item.title)\n本次出货：\(item.stock.qty) \(item.unit)")
        }
        .alert("导入出货", isPresented: $p2) {
            Button("知道了") {}
        } message: {
            Text("批量导入将在 P2 上线，目前可点击「发出现货」逐项出货。")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
                    if shipping { store.preferences.shippingExpanded.toggle() }
                    else { store.preferences.productionExpanded.toggle() }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                        .frame(width: 14)
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(shipping ? "出货进度" : "制作进度")
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()

            Text(orderPercent(value, order.total)).badge(color)

            OrderProgressBar(value: value, total: order.total, color: color)
                .frame(width: 76)

            Text("\(value.qty) / \(order.total.qty) · \(shipping ? "欠货" : "待产") \(max(0, order.total - value).qty)")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if shipping && order.stock > 0 {
                Text("可发现货 \(order.stock.qty)").badge(.orange).fixedSize()
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if shipping {
                    Button("出货批次 (\(order.batchIDs.count))") {
                        store.orderDialog = .batches(order.id)
                    }
                    .buttonStyle(BoardButton(height: 27, inset: 9))
                    Button("导入出货 (P2)") { p2 = true }
                        .buttonStyle(BoardButton(height: 27, inset: 9))
                } else {
                    Button("产量记录 (\(order.items.reduce(0) { $0 + $1.logs.count }))") {
                        store.orderDialog = .logs(order.id)
                    }
                    .buttonStyle(BoardButton(height: 27, inset: 9))
                    Button {
                        store.orderDialog = .bulk(order)
                    } label: {
                        Label("批量录今日产量", systemImage: "plus")
                    }
                    .buttonStyle(BoardButton(primary: true, height: 27, inset: 10))
                }
            }
            .fixedSize()
        }
        .lineLimit(1)
    }

    private func quickEntry(_ item: OrderItem) -> some View {
        let left = item.pending
        let amount = drafts[item.id] ?? ""
        let error = item.productionError(amount)
        func record(_ text: String) {
            submitted = item.id
            guard item.productionError(text) == nil else { return }
            if store.recordProduction(order, values: [item.id: text]) {
                editing = nil
                drafts[item.id] = nil
                submitted = nil
            }
        }
        func submit() { record(drafts[item.id] ?? "") }

        return VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 8) {
                Text("录今日产量")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                HStack(spacing: 5) {
                    ForEach([50, 100, 200], id: \.self) { n in
                        if Double(n) < left {
                            Button("+\(n)") { record(String(n)) }
                                .buttonStyle(BoardButton(height: 25, inset: 8))
                        }
                    }
                    Button("全部完成 (+\(left.qty))") { record(left.inputQty) }
                        .buttonStyle(BoardButton(height: 25, inset: 9))
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    TextField("输入数量", text: Binding(
                        get: { drafts[item.id] ?? "" },
                        set: { drafts[item.id] = $0 }
                    ))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5).monospacedDigit())
                        .frame(width: 88)
                        .focused($focused, equals: item.id)
                        .onAppear { focused = item.id }
                        .onExitCommand { editing = nil }
                        .onSubmit(submit)
                    if !item.unit.isEmpty {
                        Text(item.unit)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 27)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(colorScheme == .dark ? Color.black.opacity(0.25) : Color.white)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.75)
                )

                Button("确认", action: submit)
                    .buttonStyle(BoardButton(primary: true, height: 27, inset: 11))
                    .disabled(error != nil)

                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.16)) {
                        editing = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("收起")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.12 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 0.75)
            )
            if let error, !amount.isEmpty || submitted == item.id {
                Text(error).font(.caption).foregroundStyle(.red).padding(.trailing, 100)
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { entryFrame = $0 }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }
}

private struct OrderItemRow: View {
    let item: OrderItem
    let shipping: Bool
    let color: Color
    let isEditing: Bool
    let onEditItem: () -> Void
    let onShipStock: () -> Void
    let onToggleEntry: () -> Void
    @ViewState private var hovering = false

    private var quantity: Double { shipping ? item.shipped : item.produced }
    private var completed: Bool { quantity >= item.ordered && item.ordered > 0 }
    private var remaining: Double { max(0, item.ordered - quantity) }

    private var subtitle: String {
        [item.code.isEmpty ? "" : item.spec, item.notes]
            .map(\.trimmed)
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onEditItem) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(item.code.isEmpty ? item.spec : item.code)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(completed ? .secondary : .primary)
                            if hovering {
                                Image(systemName: "pencil")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击编辑明细 · " + item.title)

            HStack(spacing: 3) {
                Text(quantity.qty)
                    .fontWeight(.semibold)
                    .foregroundStyle(completed ? .secondary : .primary)
                Text("/ \(item.ordered.qty) \(item.unit)")
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12.5).monospacedDigit())
            .frame(width: 136, alignment: .trailing)

            Text(remaining > 0 ? remaining.qty : "—")
                .font(.system(size: 12.5, weight: remaining > 0 ? .medium : .regular).monospacedDigit())
                .foregroundStyle(remaining > 0 ? .primary : .tertiary)
                .frame(width: 74, alignment: .trailing)

            HStack(spacing: 8) {
                OrderProgressBar(value: quantity, total: item.ordered, color: completed ? .green : color)
                Text(orderPercent(quantity, item.ordered))
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(completed ? .green : .secondary)
                    .frame(width: 36, alignment: .trailing)
            }
            .frame(width: 148)

            Group {
                if completed {
                    Text(shipping ? "已出齐" : "已做完").badge(.green)
                } else if shipping {
                    if item.stock > 0 {
                        Button("发出现货 (\(item.stock.qty))", action: onShipStock)
                            .buttonStyle(BoardButton(height: 26, inset: 9))
                    } else {
                        Text("暂无现货")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                } else {
                    Button(isEditing ? "收起" : "+ 今日新增", action: onToggleEntry)
                        .buttonStyle(BoardButton(height: 26, inset: 9))
                }
            }
            .frame(width: 144, alignment: .trailing)
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(hovering ? Color.primary.opacity(0.025) : .clear)
        .onHover { hovering = $0 }
    }
}

private struct OrderProgressBar: View {
    let value: Double
    let total: Double
    let color: Color

    var body: some View {
        let ratio = total > 0 ? min(1, max(0, value / total)) : 0
        GeometryReader { g in
            Capsule()
                .fill(Color.secondary.opacity(0.13))
                .overlay(alignment: .leading) {
                    if ratio > 0 {
                        Capsule()
                            .fill(color)
                            .frame(width: min(g.size.width, max(3, g.size.width * ratio)))
                    }
                }
        }
        .frame(height: 6)
    }
}
