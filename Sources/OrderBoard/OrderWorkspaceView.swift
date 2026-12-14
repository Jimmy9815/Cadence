import SwiftUI

func orderPercent(_ value: Double, _ total: Double) -> String {
    guard total > 0, value.isFinite else { return "0%" }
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
            Circle().stroke(Color.secondary.opacity(0.12), lineWidth: width)
            Circle().trim(from: end, to: available).stroke(.orange, lineWidth: width)
            Circle().trim(from: 0, to: end).stroke(color, lineWidth: width)
        }
        .rotationEffect(.degrees(-90))
        .padding(width / 2)
        .animation(reduceMotion ? nil : .smooth, value: end)
        .animation(reduceMotion ? nil : .smooth, value: available)
    }
}

private extension View {
    func orderPanel() -> some View {
        background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.09), lineWidth: 0.7))
    }
}

struct OrderWorkspaceView: View {
    let store: Store
    let openCard: (Card) -> Void
    @ViewState private var search = ""

    var body: some View {
        if let order = store.selectedOrder {
            VStack(spacing: 12) {
                toolbar(order)
                ScrollView {
                    VStack(spacing: 14) {
                        HStack(spacing: 10) {
                            ProgressSummary(order: order, shipping: false)
                            ProgressSummary(order: order, shipping: true)
                            OrderLinks(store: store, order: order, openCard: openCard)
                        }
                        OrderSection(store: store, order: order, shipping: false, search: search)
                        OrderSection(store: store, order: order, shipping: true, search: search)
                    }.padding(.bottom, 16)
                }
            }.padding(.horizontal, 15).padding(.top, 6)
        } else {
            ContentUnavailableView {
                Label("暂无进行中的订单", systemImage: "list.clipboard")
            } actions: {
                HStack {
                    Button("导入新订单") { store.orderDialog = .upload }.buttonStyle(BoardButton(primary: true))
                    Button("手动新建空白订单") { store.orderDialog = .header(nil) }
                    if !store.archivedOrders.isEmpty {
                        Button("打开订单归档库") { store.orderDialog = .archive }
                    }
                }.buttonStyle(BoardButton())
            }
        }
    }

    private func toolbar(_ order: ProductionOrder) -> some View {
        HStack(spacing: 6) {
            Button { store.orderDialog = .header(order) } label: {
                Text(order.po).font(.headline).lineLimit(1).truncationMode(.middle)
            }.help("编辑订单信息")
            if !order.client.isEmpty { Text(order.client).badge(.blue).lineLimit(1) }
            if !order.brand.isEmpty { Text(order.brand).badge(.purple).lineLimit(1) }
            if let due = order.due { DueBadge(date: due).fixedSize() }
            Spacer(minLength: 0)
            TextField("搜索型号 / 规格", text: $search).dialogField().frame(minWidth: 105, maxWidth: 180)
            Button { store.orderDialog = .archive } label: {
                HStack(spacing: 4) {
                    Text("订单归档库")
                    Text("\(store.archivedOrders.count)").badge(.secondary)
                }
            }.fixedSize()
            Button("归档本单") { store.archiveOrder(order) }.fixedSize()
            Button("+ 新增明细") { store.orderDialog = .item(order, nil) }
                .buttonStyle(BoardButton(primary: true, inset: 8)).fixedSize()
        }.buttonStyle(BoardButton(inset: 7))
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
        HStack(spacing: 11) {
            OrderRing(value: value, total: total, color: color, stock: shipping ? order.stock : 0)
                .frame(width: 78, height: 78)
                .overlay {
                    VStack(spacing: 2) {
                        Text(orderPercent(value, total)).font(.system(size: 17, weight: .bold)).foregroundStyle(color)
                        Text(shipping ? "出货" : "制作").font(.caption).foregroundStyle(.secondary)
                    }
                }
            VStack(alignment: .leading, spacing: 8) {
                Text(shipping ? "出货进度" : "制作进度").font(.headline)
                metric(shipping ? "已出货" : "已制作", value, color)
                if shipping {
                    metric("已做待出（现货）", order.stock, .orange)
                    metric("总欠货", max(0, total - value), .primary)
                } else {
                    metric("待生产", max(0, total - value), .primary)
                    metric("订购总数", total, .primary)
                }
                Text("\(done)/\(order.items.count) 项" + (shipping ? "出齐" : "完成")).foregroundStyle(.secondary)
            }.font(.caption).lineLimit(1).minimumScaleFactor(0.75)
        }.padding(12).frame(maxWidth: .infinity).frame(height: 148).orderPanel()
    }

    private func metric(_ title: String, _ value: Double, _ color: Color) -> some View {
        HStack(spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 1)
            Text(value.qty).monospacedDigit().bold().foregroundStyle(color).layoutPriority(1)
        }
    }
}

private struct OrderLinks: View {
    let store: Store
    let order: ProductionOrder
    let openCard: (Card) -> Void

    var body: some View {
        let boards = Set(store.boards.filter { $0.kind == .production }.map(\.id))
        let linked = Set(order.links.map(\.cardID))
        let available = store.data.cards.filter { boards.contains($0.boardID) && !$0.archived && !linked.contains($0.id) }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("交期与量产联动").fontWeight(.semibold)
                Spacer(minLength: 2)
                Text(order.due?.formatted(date: .numeric, time: .omitted) ?? "未设交期").foregroundStyle(.secondary)
            }
            HStack {
                if linked.isEmpty {
                    Button("+ 生成量产卡") { store.change { try $0.generateCard(order) } }
                }
                BoardDropdown(width: 245, alignment: .trailing) {
                    Label("关联已有量产卡", systemImage: "link").font(.caption).padding(4)
                } content: { close in
                    ScrollView {
                        if available.isEmpty { Text("暂无可关联的量产卡").padding() }
                        ForEach(available) { card in
                            PanelRow(title: card.title) {
                                close()
                                store.change { try $0.linkCard(card.id, orderID: order.id) }
                            }
                        }
                    }.frame(height: min(240, CGFloat(max(2, available.count)) * 34))
                }
            }
            if !linked.isEmpty {
                ScrollView {
                    ForEach(store.data.cards.filter { linked.contains($0.id) }) { card in
                        HStack {
                            Button(card.title) { openCard(card) }
                            Spacer()
                            Button("解绑") { store.change { try $0.linkCard(card.id, orderID: order.id, remove: true) } }
                        }
                    }
                }.frame(height: 30)
            }
            Spacer(minLength: 0)
            Button { store.orderDialog = .header(order) } label: {
                Label(order.notes.isEmpty ? "添加订单备注" : order.notes, systemImage: "note.text")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.help(order.notes)
        }
        .lineLimit(1).font(.callout).buttonStyle(BoardButton(height: 26, inset: 6))
        .padding(12).frame(maxWidth: .infinity).frame(height: 148).orderPanel()
    }
}

private struct OrderSection: View {
    let store: Store
    let order: ProductionOrder
    let shipping: Bool
    let search: String
    @ViewState private var editing: String?
    @ViewState private var amount = ""
    @FocusState private var focused: Bool
    @ViewState private var p2 = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var expanded: Bool { shipping ? store.preferences.shippingExpanded : store.preferences.productionExpanded }
    private var color: Color { shipping ? (order.overdue ? .red : .green) : .blue }
    private var value: Double { shipping ? order.shipped : order.produced }
    private func current(_ item: OrderItem) -> Double { shipping ? item.shipped : item.produced }

    private var rows: [OrderItem] {
        func rank(_ item: OrderItem) -> Int {
            current(item) >= item.ordered ? 2 : current(item) > 0 ? 0 : 1
        }
        return order.items.filter { search.trimmed.isEmpty || $0.title.localizedCaseInsensitiveContains(search.trimmed) }
            .sorted { rank($0) < rank($1) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(10)
            if expanded {
                Divider()
                HStack(spacing: 10) {
                    Text("型号 / 料号与规格").frame(maxWidth: .infinity, alignment: .leading)
                    Text(shipping ? "已出货 / 订购" : "已制作 / 订购").frame(width: 132, alignment: .trailing)
                    Text(shipping ? "欠货" : "待产").frame(width: 80, alignment: .trailing)
                    Text("进度").frame(width: 146)
                    Text(shipping ? "在库 / 操作" : "操作").frame(width: 150, alignment: .trailing)
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 32)
                    .background(.secondary.opacity(0.05))
                let filtered = rows
                if filtered.isEmpty {
                    Text(search.isEmpty ? "暂无明细，请点击「新增明细」" : "本单没有匹配的明细").foregroundStyle(.secondary).padding()
                }
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { item in
                        Divider()
                        line(item)
                        if editing == item.id {
                            quickEntry(item).transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
            }
        }.buttonStyle(BoardButton(height: 27, inset: 7)).orderPanel()
            .alert("导入出货", isPresented: $p2) {
                Button("知道了") {}
            } message: { Text("批量导入将在 P2 上线，目前可点击「发出现货」逐项出货。") }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
                    if shipping { store.preferences.shippingExpanded.toggle() }
                    else { store.preferences.productionExpanded.toggle() }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption)
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(shipping ? "出货进度" : "制作进度").bold()
                }
            }.fixedSize()
            Text(orderPercent(value, order.total)).badge(color)
            bar(value, order.total).frame(minWidth: 44, maxWidth: 100)
            Text("\(value.qty) / \(order.total.qty) · \(shipping ? "欠货" : "待产") \(max(0, order.total - value).qty)")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if shipping && order.stock > 0 { Text("在库可发 \(order.stock.qty)").badge(.orange).fixedSize() }
            Spacer(minLength: 0)
            if shipping {
                Button("出货批次 (\(order.batchIDs.count))") { store.orderDialog = .batches(order.id) }
                Button("导入出货 (P2)") { p2 = true }
            } else {
                Button("产量记录 (\(order.items.reduce(0) { $0 + $1.logs.count }))") { store.orderDialog = .logs(order.id) }
                Button("+ 批量录今日产量") { store.orderDialog = .bulk(order) }
                    .buttonStyle(BoardButton(primary: true, height: 27, inset: 8))
            }
        }.lineLimit(1)
    }

    private func bar(_ value: Double, _ total: Double) -> some View {
        GeometryReader { g in
            Capsule().fill(.secondary.opacity(0.13)).overlay(alignment: .leading) {
                Capsule().fill(color).frame(width: g.size.width * (total > 0 ? min(1, value / total) : 0))
            }
        }.frame(height: 6)
    }

    private func line(_ item: OrderItem) -> some View {
        let quantity = current(item)
        return HStack(spacing: 10) {
            Button { store.orderDialog = .item(order, item) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.code.isEmpty ? item.spec : item.code).fontWeight(.semibold)
                    Text([item.code.isEmpty ? "" : item.spec, item.notes].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(BoardButton(height: 36, inset: 5, subtle: true)).help("编辑明细 · " + item.title)
            Text("\(quantity.qty) / \(item.ordered.qty) \(item.unit)").frame(width: 132, alignment: .trailing)
            Text(max(0, item.ordered - quantity).qty).frame(width: 80, alignment: .trailing)
            HStack {
                bar(quantity, item.ordered)
                Text(orderPercent(quantity, item.ordered)).frame(width: 40, alignment: .trailing)
            }.frame(width: 146)
            Group {
                if quantity >= item.ordered {
                    Text(shipping ? "已出齐" : "已做完").badge(.green)
                } else if shipping {
                    if item.stock > 0 {
                        Button("发出现货 (\(item.stock.qty))") { store.change { try $0.shipStock(order, itemID: item.id) } }
                    } else { Text("暂无现货").foregroundStyle(.secondary) }
                } else {
                    Button(editing == item.id ? "收起" : "+ 今日新增") {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
                            editing = editing == item.id ? nil : item.id
                            amount = ""
                        }
                    }
                }
            }.frame(width: 150, alignment: .trailing)
        }.font(.callout).monospacedDigit().lineLimit(1).padding(.horizontal, 14).frame(height: 46)
    }

    private func quickEntry(_ item: OrderItem) -> some View {
        let left = item.ordered - item.produced
        func record(_ text: String) {
            if store.recordProduction(order, values: [item.id: text]) { editing = nil; amount = "" }
        }
        func submit() { record(amount) }
        return HStack {
            Text("今日新增").font(.callout)
            ForEach([100, 200], id: \.self) { n in
                Button("+\(n)") { record(String(n)) }.disabled(Double(n) > left)
            }
            Button("全部做完 (+\(left.qty))") { record(String(left)) }
            TextField("数量", text: $amount).dialogField().frame(width: 125).focused($focused)
                .onAppear { focused = true }.onSubmit(submit)
            Text(item.unit)
            Button("确认", action: submit).buttonStyle(BoardButton(primary: true)).disabled(amount.trimmed.isEmpty)
        }.padding(9).frame(maxWidth: .infinity).background(.blue.opacity(0.05))
    }
}
