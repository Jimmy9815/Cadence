import SwiftUI
import UniformTypeIdentifiers

func orderPercent(_ value: Double, _ total: Double) -> String {
    guard total > 0, value.isFinite else { return "0%" }
    if value > 0 && (value / total * 100).rounded() == 0 { return "<1%" }
    return value >= total ? "100%" : "\(min(99, Int((value / total * 100).rounded())))%"
}

extension Double {
    var orderFractionDigits: Int {
        var scaled = self
        for digits in 0..<6 {
            if abs(scaled - scaled.rounded()) < 0.0000001 { return digits }
            scaled *= 10
        }
        return 6
    }

    var qty: String { formatted(.number.precision(.fractionLength(0...6))) }
}

struct OrderRing: View {
    let value: Double
    let total: Double
    let color: Color
    var width: CGFloat = 8
    var stock = 0.0
    var animateChanges = true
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
        .animation(reduceMotion || !animateChanges ? nil : .smooth, value: end)
        .animation(reduceMotion || !animateChanges ? nil : .smooth, value: available)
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
    @ViewState private var shipping = false
    @ViewState private var narrow = false
    @ViewState private var editing: String?
    @ViewState private var entryFrame = CGRect.zero
    @ViewState private var dropTargeted = false
    @ViewState private var poHovering = false
    @ViewState private var scrolled = false
    @ViewState private var headerPinned = false
    @FocusState private var searchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hairline: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)
    }

    var body: some View {
        Group {
            if let order = store.selectedOrder {
                VStack(spacing: 0) {
                    toolbar(order)
                        .zIndex(2)

                    OrderSection(
                        store: store,
                        order: order,
                        shipping: shipping,
                        search: $search,
                        editing: $editing,
                        entryFrame: $entryFrame,
                        scrolled: $scrolled,
                        headerPinned: $headerPinned
                    ) {
                        let layout = narrow ? AnyLayout(VStackLayout(spacing: 12))
                                            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                        layout {
                            HStack(spacing: 12) {
                                ProgressSummary(order: order, shipping: false)
                                ProgressSummary(order: order, shipping: true)
                            }
                            .id(order.id)
                            OrderLinks(store: store, order: order, openCard: openCard)
                                .id(order.id)
                                .frame(maxWidth: narrow ? .infinity : 290)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } header: {
                        detailToolbar(order)
                    }
                    .id(order.id)
                }
                .onGeometryChange(for: Bool.self) { $0.size.width < 960 } action: { narrow = $0 }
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
        .onChange(of: store.selectedOrder?.id) {
            editing = nil
            shipping = false
            search = ""
            scrolled = false
            headerPinned = false
        }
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
        HStack(spacing: 12) {
            Image(systemName: "list.clipboard")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.blue)
                .frame(width: 44, height: 44)
                .background(Color.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(order.po)
                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(order.po)
                    Button {
                        store.orderDialog = .header(order)
                    } label: {
                        Label("编辑", systemImage: "pencil")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.blue)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color.blue.opacity(poHovering ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .onHover { poHovering = $0 }
                }
                HStack(spacing: 6) {
                    if !order.client.trimmed.isEmpty { metadata("客户", order.client) }
                    if !order.brand.trimmed.isEmpty { metadata("品牌", order.brand) }
                    metadata("明细", "\(order.items.count) 项").fixedSize()
                }
            }
            Spacer(minLength: 0)
            if headerPinned && !narrow {
                compactProgress(order)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
            }
            HStack(spacing: 7) {
                Image(systemName: "calendar").foregroundStyle(.secondary)
                if let due = order.due {
                    Text("交期").foregroundStyle(.secondary)
                    Text(due.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()))
                        .monospacedDigit()
                    DueBadge(date: due)
                } else {
                    Text("未设交期").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12, weight: .medium))
            .fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.secondary.opacity(0.08), in: Capsule())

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
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) {
            hairline.frame(height: 1)
                .opacity(scrolled || headerPinned ? 1 : 0.7)
        }
        .shadow(
            color: (scrolled && !headerPinned) ? Color.black.opacity(colorScheme == .dark ? 0.24 : 0.06) : .clear,
            radius: (scrolled && !headerPinned) ? 5 : 0,
            y: (scrolled && !headerPinned) ? 2 : 0
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: headerPinned)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: scrolled)
    }

    private func compactProgress(_ order: ProductionOrder) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color.blue)
                    .frame(width: 6, height: 6)
                Text("制作")
                    .foregroundStyle(.secondary)
                Text(orderPercent(order.produced, order.total))
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
            Text("·")
                .foregroundStyle(.tertiary)
            HStack(spacing: 5) {
                Circle()
                    .fill(order.overdue ? Color.red : Color.green)
                    .frame(width: 6, height: 6)
                Text("出货")
                    .foregroundStyle(.secondary)
                Text(orderPercent(order.shipped, order.total))
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
        }
        .font(.system(size: 12, weight: .medium))
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.08), in: Capsule())
    }

    private func metadata(_ label: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Text("\(label) ·").foregroundStyle(.secondary)
            Text(value).help(value)
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
    }

    private func detailToolbar(_ order: ProductionOrder) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                detailFilters
                Spacer(minLength: 0)
                detailActions(order)
            }
            VStack(spacing: 8) {
                detailFilters.frame(maxWidth: .infinity, alignment: .leading)
                detailActions(order).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var detailFilters: some View {
        HStack(spacing: 10) {
            DetailModeSwitch(shipping: $shipping)
            searchField
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            TextField("搜索明细、备注…", text: $search)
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
    }

    private func detailActions(_ order: ProductionOrder) -> some View {
        HStack(spacing: 8) {
            Button {
                store.orderDialog = .item(order, nil)
            } label: {
                Label("新增明细", systemImage: "plus")
            }
            .buttonStyle(BoardButton(primary: order.items.isEmpty, height: 28, inset: 10))

            if !order.items.isEmpty {
                Group {
                    if shipping {
                        HStack(spacing: 8) {
                            Button("出货批次 (\(order.batchIDs.count))") {
                                store.orderDialog = .batches(order.id)
                            }
                            Button("导入出货") { store.orderDialog = .shipmentImport(order) }
                                .disabled(order.archived)
                                .buttonStyle(BoardButton(primary: true, height: 28, inset: 10))
                        }
                        .transition(.opacity)
                    } else {
                        HStack(spacing: 8) {
                            Button("产量记录 (\(order.items.reduce(0) { $0 + $1.logs.count }))") {
                                store.orderDialog = .logs(order.id)
                            }
                            Button {
                                store.orderDialog = .bulk(order)
                            } label: {
                                Label("批量录今日产量", systemImage: "plus")
                            }
                            .buttonStyle(BoardButton(primary: true, height: 28, inset: 10))
                        }
                        .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: shipping)
            }
        }
        .buttonStyle(BoardButton(height: 28, inset: 10))
        .fixedSize()
    }
}

private struct DetailModeSwitch: View {
    @Binding var shipping: Bool
    @Namespace private var tabNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered: Bool?

    var body: some View {
        HStack(spacing: 2) {
            tab("制作明细", value: false)
            tab("出货明细", value: true)
        }
        .padding(2.5)
        .frame(width: 176, height: 28)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.06), lineWidth: 0.75)
        )
    }

    private func tab(_ title: String, value: Bool) -> some View {
        let selected = shipping == value
        let isHovered = hovered == value && !selected
        return Button {
            guard shipping != value else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.26, extraBounce: 0.04)) {
                shipping = value
            }
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.primary : (isHovered ? Color.primary.opacity(0.82) : Color.secondary))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.white)
                            .shadow(
                                color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.08),
                                radius: 2, y: 1
                            )
                            .matchedGeometryEffect(id: "detailTab", in: tabNamespace)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hovered = hovering ? value : (hovered == value ? nil : hovered)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ProgressSummary: View {
    let order: ProductionOrder
    let shipping: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var appeared = false
    @ViewState private var highlighted = false
    @ViewState private var revision = 0

    var body: some View {
        let value = shipping ? order.shipped : order.produced
        let total = order.total
        let stock = shipping ? order.stock : 0
        let color: Color = shipping ? (order.overdue ? .red : .green) : .blue
        let done = order.items.filter { (shipping ? $0.shipped : $0.produced) >= $0.ordered }.count
        let target = ProgressMetrics.Values(
            .init(total > 0 ? value / total : 0, total > 0 ? stock / total : 0),
            .init(.init(value, total), stock)
        )
        let animation = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.65)

        ProgressMetrics(shipping: shipping, color: color,
                        completion: "\(done)/\(order.items.count) 项" + (shipping ? "出齐" : "完成"),
                        digits: max(value.orderFractionDigits, total.orderFractionDigits, stock.orderFractionDigits),
                        animatableData: appeared || reduceMotion ? target : .zero)
            .animation(reduceMotion ? nil : animation, value: target)
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .orderPanel()
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(color.opacity(highlighted ? 0.48 : 0), lineWidth: 1.25)
                    .allowsHitTesting(false)
            }
            .onAppear {
                withAnimation(reduceMotion ? nil : animation.delay(shipping ? 0.07 : 0)) {
                    appeared = true
                }
            }
            .onDisappear { appeared = false }
            .onChange(of: target) {
                highlighted = true
                revision += 1
            }
            .task(id: revision) {
                guard highlighted else { return }
                try? await Task.sleep(for: .milliseconds(650))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { highlighted = false }
            }
    }
}

private struct ProgressMetrics: View, Animatable {
    // Interpolate the ratios separately so the ring also starts at zero when the total rolls up.
    typealias Pair = AnimatablePair<Double, Double>
    typealias Values = AnimatablePair<Pair, AnimatablePair<Pair, Double>>
    let shipping: Bool
    let color: Color
    let completion: String
    let digits: Int
    var animatableData: Values

    var body: some View {
        let ratio = animatableData.first.first
        let value = animatableData.second.first.first
        let total = animatableData.second.first.second
        let stock = animatableData.second.second
        HStack(spacing: 14) {
            OrderRing(value: ratio, total: 1, color: color, width: 7,
                      stock: animatableData.first.second, animateChanges: false)
                .frame(width: 64, height: 64)
                .overlay {
                    Text(orderPercent(ratio, 1))
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundStyle(color)
                }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(shipping ? "出货进度" : "制作进度")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(completion)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    metric(shipping ? "已出货" : "已制作", value, color)
                    metric(shipping ? "欠货" : "待产", max(0, total - value), .primary)
                    if shipping {
                        metric("在库", stock, stock > 0 ? .orange : .secondary)
                    } else {
                        metric("订单", total, .secondary)
                    }
                }
            }
        }
    }

    private func metric(_ title: String, _ value: Double, _ tint: Color) -> some View {
        GridRow {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(value.formatted(.number.precision(.fractionLength(0...digits))))
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
                .frame(minWidth: 58, alignment: .trailing)
                .gridColumnAlignment(.trailing)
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

    private var hairline: Color {
        colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.06)
    }

    var body: some View {
        let boards = Set(store.boards.filter { $0.kind == .production }.map(\.id))
        let linked = Set(order.links.map(\.cardID))
        let linkedCards = store.data.cards.filter { linked.contains($0.id) }
        let pendingCards = order.isFullyShipped ? store.data.pendingLinkedCards(for: order) : []
        let available = store.data.cards.filter { boards.contains($0.boardID) && !$0.archived && !linked.contains($0.id) }

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("量产关联")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer(minLength: 4)
                if linkedCards.isEmpty {
                    Text("未关联")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                } else {
                    linkPicker(available, compact: true)
                }
            }

            if linkedCards.isEmpty {
                HStack(spacing: 8) {
                    Button {
                        store.change { try $0.generateCard(order) }
                    } label: {
                        Label("生成量产卡", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BoardButton(height: 28, inset: 8))

                    linkPicker(available, compact: false)
                }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(linkedCards.prefix(showAll ? linkedCards.count : 2)) { card in
                        LinkedCardChip(card: card, open: { openCard(card) }) {
                            store.change { try $0.linkCard(card.id, orderID: order.id, remove: true) }
                        }
                    }
                    // Keep the action row stable when the last pending card moves.
                    if linkedCards.count > 2 || order.isFullyShipped {
                        HStack(spacing: 6) {
                            if linkedCards.count > 2 {
                                Button(showAll ? "收起关联卡片" : "另有 \(linkedCards.count - 2) 张关联卡片") {
                                    showAll.toggle()
                                }
                                .buttonStyle(.link)
                                .font(.system(size: 11))
                            }
                            if !pendingCards.isEmpty {
                                Button {
                                    store.change { _ = try $0.completeLinkedCards(for: order.id) }
                                } label: {
                                    Label(pendingCards.count == 1 ? "移入已完成" : "全部移入已完成 (\(pendingCards.count))",
                                          systemImage: "checkmark.circle")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 7)
                                        .frame(height: 22)
                                        .background(Color.green.opacity(0.11), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .layoutPriority(1)
                            }
                        }
                        .lineLimit(1)
                        .frame(height: 22)
                    }
                }
            }

            Spacer(minLength: 2)

            hairline.frame(height: 1)

            Button {
                store.orderDialog = .header(order)
            } label: {
                HStack(alignment: order.notes.trimmed.isEmpty ? .center : .top, spacing: 6) {
                    Image(systemName: "note.text")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.top, order.notes.trimmed.isEmpty ? 0 : 2)
                    if order.notes.trimmed.isEmpty {
                        Text("添加备注…")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(order.notes)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Image(systemName: "pencil")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .opacity(notesHovering ? 1 : 0)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .contentShape(Rectangle())
                .background(Color.primary.opacity(notesHovering ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { notesHovering = $0 }
            .help(order.notes.trimmed.isEmpty ? "编辑订单备注" : order.notes)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .orderPanel()
    }

    private func linkPicker(_ available: [Card], compact: Bool = false) -> some View {
        BoardDropdown(width: 300, alignment: .trailing) {
            HStack(spacing: 4) {
                Image(systemName: "link")
                    .font(.system(size: 11))
                Text(compact ? "关联" : "关联已有")
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
            }
            .foregroundStyle(compact ? .secondary : .primary)
            .padding(.horizontal, compact ? 7 : 8)
            .frame(maxWidth: compact ? nil : .infinity)
            .frame(height: compact ? 22 : 28)
            .background(
                Color.secondary.opacity(compact ? 0.06 : 0.08),
                in: RoundedRectangle(cornerRadius: compact ? 6 : 7, style: .continuous)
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

private struct CardTopBorder: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(270),
            endAngle: .degrees(0),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return p
    }
}

private struct CardBottomBorder: Shape {
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r))
        p.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(90),
            clockwise: true
        )
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
        p.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(0),
            clockwise: true
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return p
    }
}

private struct OrderSection<Summary: View, Header: View>: View {
    let store: Store
    let order: ProductionOrder
    let shipping: Bool
    @Binding var search: String
    @Binding var editing: String?
    @Binding var entryFrame: CGRect
    @Binding var scrolled: Bool
    @Binding var headerPinned: Bool
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let header: () -> Header
    @ViewState private var drafts: [String: String] = [:]
    @ViewState private var shipment: OrderItem?
    @ViewState private var submitted: String?
    @FocusState private var focused: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var color: Color { shipping ? (order.overdue ? .red : .green) : .blue }
    private func current(_ item: OrderItem) -> Double { shipping ? item.shipped : item.produced }

    private var hairline: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.06)
    }

    private var panelFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.045) : Color.white
    }

    private var panelStroke: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
    }

    private var windowBg: Color {
        Color(nsColor: .windowBackgroundColor)
    }

    private var rows: [OrderItem] {
        func rank(_ item: OrderItem) -> Int {
            current(item) >= item.ordered ? 2 : current(item) > 0 ? 0 : 1
        }
        return order.items
            .filter { search.trimmed.isEmpty || $0.title.localizedCaseInsensitiveContains(search.trimmed) ||
                $0.notes.localizedCaseInsensitiveContains(search.trimmed) }
            .sorted { rank($0) < rank($1) }
    }

    private var stickyHeader: some View {
        let pinned = headerPinned
        return VStack(spacing: 0) {
            header()
                .padding(.horizontal, pinned ? 34 : 14)
                .padding(.vertical, 11)

            hairline.frame(height: 1)

            HStack(spacing: OrderTableLayout.columnSpacing) {
                Text("型号 / 料号").frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                Text("规格").frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                Text(shipping ? "已出货 / 订单" : "已制作 / 订单")
                    .contentTransition(.opacity)
                    .frame(width: OrderTableLayout.quantityWidth, alignment: .leading)
                Text(shipping ? "欠货" : "待产")
                    .contentTransition(.opacity)
                    .frame(width: OrderTableLayout.remainingWidth, alignment: .leading)
                Text("进度").frame(width: OrderTableLayout.progressWidth, alignment: .leading)
                Text(shipping ? "在库 / 操作" : "操作")
                    .contentTransition(.opacity)
                    .frame(width: OrderTableLayout.actionWidth, alignment: .trailing)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, pinned ? 36 : 16)
            .frame(height: 32)
            .background(colorScheme == .dark ? Color.white.opacity(0.025) : Color.black.opacity(0.022))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: shipping)

            hairline.frame(height: 1)
        }
        .background {
            ZStack {
                windowBg
                UnevenRoundedRectangle(
                    topLeadingRadius: pinned ? 0 : 12,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: pinned ? 0 : 12,
                    style: .continuous
                )
                .fill(panelFill)
            }
        }
        .overlay {
            if !pinned {
                CardTopBorder(radius: 12)
                    .stroke(panelStroke, lineWidth: 0.75)
            }
        }
        .padding(.horizontal, pinned ? 0 : 20)
        .background(windowBg)
        .shadow(
            color: pinned ? Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08) : .clear,
            radius: pinned ? 6 : 0,
            y: pinned ? 3 : 0
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: pinned)
        .zIndex(1)
    }

    private var cardBottomCap: some View {
        UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: 12,
            bottomTrailingRadius: 12,
            topTrailingRadius: 0,
            style: .continuous
        )
        .fill(panelFill)
        .frame(height: 12)
        .overlay {
            CardBottomBorder(radius: 12)
                .stroke(panelStroke, lineWidth: 0.75)
        }
        .padding(.horizontal, 20)
    }

    var body: some View {
        let filtered = rows
        let firstID = filtered.first?.id
        BoardScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Color.clear
                    .frame(height: 0)
                    .onGeometryChange(for: Bool.self) {
                        $0.frame(in: .named("orderScroll")).minY < -4
                    } action: { scrolled = $0 }

                summary()
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 16)

                Color.clear
                    .frame(height: 0)
                    .onGeometryChange(for: Bool.self) {
                        $0.frame(in: .named("orderScroll")).minY <= 1
                    } action: { headerPinned = $0 }

                Section {
                    if filtered.isEmpty {
                        VStack(spacing: 6) {
                            Text(order.items.isEmpty ? "暂无订单明细" : "未找到匹配明细")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                            if !order.items.isEmpty {
                                Button("清除搜索") { search = "" }.buttonStyle(.link)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                        .background(panelFill)
                        .overlay(alignment: .leading) { panelStroke.frame(width: 0.75) }
                        .overlay(alignment: .trailing) { panelStroke.frame(width: 0.75) }
                        .padding(.horizontal, 20)
                    } else {
                        ForEach(filtered) { item in
                            VStack(spacing: 0) {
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
                                if !shipping && editing == item.id {
                                    quickEntry(item)
                                        .transition(.opacity.combined(with: .move(edge: .top)))
                                }
                            }
                            .overlay(alignment: .top) {
                                if item.id != firstID {
                                    hairline.frame(height: 1).padding(.horizontal, 16)
                                }
                            }
                            .background(panelFill)
                            .overlay(alignment: .leading) { panelStroke.frame(width: 0.75) }
                            .overlay(alignment: .trailing) { panelStroke.frame(width: 0.75) }
                            .padding(.horizontal, 20)
                        }
                    }

                    cardBottomCap
                } header: {
                    stickyHeader
                }

                Color.clear.frame(height: 24)
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.28, extraBounce: 0.02), value: shipping)
        }
        .coordinateSpace(name: "orderScroll")
        .onChange(of: shipping) { editing = nil }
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

struct OrderModelCell: View {
    let item: OrderItem

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.displayModel.isEmpty ? "—" : item.displayModel)
                .font(.system(size: 13.5, weight: .semibold))
            if !item.displayCode.isEmpty {
                Text(item.displayCode)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

struct OrderSpecCell: View {
    let item: OrderItem
    var onConfirmMissingSize: (() -> Void)? = nil

    var body: some View {
        Group {
            if !item.displaySize.isEmpty {
                Text(item.displaySize)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Color.blue.opacity(0.1), in: Capsule())
                    .help(item.displaySize)
            } else if let onConfirmMissingSize {
                Button(action: onConfirmMissingSize) {
                    missingSizeBadge
                }
                .buttonStyle(.plain)
                .help("未匹配到尺码/规格，点击手动填写或确认为全段共用")
            } else {
                missingSizeBadge
                    .help("未匹配到尺码/规格，请人工填写或确认为全段共用")
            }
        }
        .lineLimit(1)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private var missingSizeBadge: some View {
        Label("待确认尺码", systemImage: "exclamationmark.circle")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.orange)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Color.orange.opacity(0.12), in: Capsule())
    }
}

private enum OrderTableLayout {
    static let columnSpacing: CGFloat = 16
    static let quantityWidth: CGFloat = 120
    static let remainingWidth: CGFloat = 72
    static let progressWidth: CGFloat = 152
    static let percentWidth: CGFloat = 38
    static let actionWidth: CGFloat = 124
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var quantity: Double { shipping ? item.shipped : item.produced }
    private var completed: Bool { quantity >= item.ordered && item.ordered > 0 }
    private var remaining: Double { max(0, item.ordered - quantity) }

    var body: some View {
        HStack(spacing: OrderTableLayout.columnSpacing) {
            Button(action: onEditItem) {
                OrderModelCell(item: item)
                    .foregroundStyle(completed ? .secondary : .primary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .help("点击编辑明细 · " + item.title)
            OrderSpecCell(item: item, onConfirmMissingSize: onEditItem)

            HStack(spacing: 3) {
                Text(quantity.qty)
                    .fontWeight(.semibold)
                    .foregroundStyle(completed ? .secondary : .primary)
                    .contentTransition(.numericText())
                Text("/ \(item.ordered.qty)")
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12.5).monospacedDigit())
            .frame(width: OrderTableLayout.quantityWidth, alignment: .leading)
            .animation(reduceMotion ? nil : .snappy(duration: 0.26, extraBounce: 0.02), value: quantity)

            Text(remaining > 0 ? remaining.qty : "—")
                .font(.system(size: 12.5, weight: remaining > 0 ? .medium : .regular).monospacedDigit())
                .foregroundStyle(remaining > 0 ? .primary : .tertiary)
                .contentTransition(.numericText())
                .frame(width: OrderTableLayout.remainingWidth, alignment: .leading)
                .animation(reduceMotion ? nil : .snappy(duration: 0.26, extraBounce: 0.02), value: remaining)

            HStack(spacing: 8) {
                OrderProgressBar(value: quantity, total: item.ordered, color: completed ? .green : color)
                Text(orderPercent(quantity, item.ordered))
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(completed ? .green : .secondary)
                    .contentTransition(.numericText())
                    .frame(width: OrderTableLayout.percentWidth, alignment: .leading)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.26, extraBounce: 0.02), value: quantity)
            }
            .frame(width: OrderTableLayout.progressWidth, alignment: .leading)

            Group {
                if completed {
                    Text(shipping ? "已出齐" : "已做完").badge(.green)
                        .transition(.opacity)
                } else if shipping {
                    if item.stock > 0 {
                        Button("发出现货 (\(item.stock.qty))", action: onShipStock)
                            .buttonStyle(BoardButton(height: 26, inset: 9))
                            .transition(.opacity)
                    } else {
                        Text("暂无现货")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .transition(.opacity)
                    }
                } else {
                    Button(isEditing ? "收起" : "+ 今日新增", action: onToggleEntry)
                        .buttonStyle(BoardButton(height: 26, inset: 9))
                        .transition(.opacity)
                }
            }
            .frame(width: OrderTableLayout.actionWidth, alignment: .trailing)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: shipping)
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(hovering ? Color.primary.opacity(0.025) : .clear)
        .onHover { hovering = $0 }
    }
}

private struct OrderProgressBar: View {
    let value: Double
    let total: Double
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ratio = total > 0 ? min(1, max(0, value / total)) : 0
        GeometryReader { g in
            Capsule()
                .fill(Color.secondary.opacity(0.13))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(color)
                        .frame(width: ratio > 0 ? min(g.size.width, max(3, g.size.width * ratio)) : 0)
                        .opacity(ratio > 0 ? 1 : 0)
                        .animation(reduceMotion ? nil : .snappy(duration: 0.30, extraBounce: 0.02), value: ratio)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: color)
                }
        }
        .frame(height: 6)
    }
}
