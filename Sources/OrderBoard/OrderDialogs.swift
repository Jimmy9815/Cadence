import SwiftUI

enum OrderDialog {
    case upload, header(ProductionOrder?), item(ProductionOrder, OrderItem?), bulk(ProductionOrder)
    case logs(String), batches(String), archive
}

struct OrderHeaderFields: View {
    @Binding var order: ProductionOrder
    var body: some View {
        HStack {
            TextField("PO 号（必填）", text: $order.po).dialogField()
            TextField("客户", text: $order.client).dialogField()
            TextField("品牌", text: $order.brand).dialogField()
            BoardDatePicker(selection: $order.due)
        }
    }
}

struct OrderDialogs: View {
    let store: Store
    let dialog: OrderDialog
    @ViewState private var deleting: ProductionOrder?
    private func close() { store.orderDialog = nil }

    var body: some View {
        switch dialog {
        case .upload: OrderImportSheet(store: store)
        case .header(let order): OrderEditor(store: store, original: order)
        case let .item(order, item): ItemEditor(store: store, order: order, original: item)
        case .bulk(let order): BulkProduction(store: store, order: order)
        case .archive:
            list("订单归档库", empty: store.archivedOrders.isEmpty) {
                ForEach(store.archivedOrders) { order in
                    HStack {
                        Text(order.po).bold()
                        Text(order.client).foregroundStyle(.secondary)
                        Spacer()
                        Button("恢复到侧边栏") { store.archiveOrder(order, restore: true) }
                        Button("永久删除") { deleting = order }
                    }
                    Divider()
                }
            }.alert("永久删除「\(deleting?.po ?? "")」？", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { order in
                    Button("取消", role: .cancel) {}
                    Button("永久删除", role: .destructive) { store.change { try $0.deleteOrder(order) } }
                } message: { _ in Text("订单明细、产量及出货记录将一起删除，无法撤销。") }
        case .logs(let id):
            let items = store.data.orders.first { $0.id == id }?.items ?? []
            let logs = items.flatMap { item in item.logs.map { (item, $0) } }.sorted { $0.1.loggedAt > $1.1.loggedAt }
            list("产量记录", empty: logs.isEmpty) {
                ForEach(logs, id: \.1.id) { item, log in
                    HStack {
                        Text(log.loggedAt.formatted()).foregroundStyle(.secondary)
                        Text(item.title)
                        Spacer()
                        Text("+\(log.delta.qty) \(item.unit)").bold()
                        Button("撤销") { store.change { try $0.undoProduction(log.id) } }
                    }
                    Divider()
                }
            }
        case .batches(let id):
            let order = store.data.orders.first { $0.id == id }
            let ids = order?.batchIDs ?? []
            list("出货批次", empty: ids.isEmpty) {
                ForEach(store.data.batches.filter { ids.contains($0.id) }) { batch in
                    HStack {
                        Text(batch.number).bold()
                        Spacer()
                        Text((batch.shippedAt ?? batch.created).formatted()).foregroundStyle(.secondary)
                    }
                    ForEach(order?.items ?? []) { item in
                        ForEach(item.allocations.filter { $0.batchID == batch.id }) { allocation in
                            HStack {
                                Text(item.title)
                                Spacer()
                                Text("\(allocation.quantity.qty) \(item.unit)")
                            }
                        }
                    }
                    Divider()
                }
            }
        }
    }

    private func list<Rows: View>(_ title: String, empty: Bool, @ViewBuilder rows: @escaping () -> Rows) -> some View {
        BoardDialog(close: close) {
            VStack(spacing: 14) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Button("关闭", action: close)
                }
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if empty { Text("暂无记录").foregroundStyle(.secondary).padding() }
                        rows()
                    }
                }.frame(maxHeight: 340)
            }.buttonStyle(BoardButton()).padding(20).frame(width: 650)
        }
    }
}

private struct OrderEditor: View {
    let store: Store
    let original: ProductionOrder?
    @ViewState private var draft: ProductionOrder
    init(store: Store, original: ProductionOrder?) {
        self.store = store
        self.original = original
        _draft = ViewState(initialValue: original ?? ProductionOrder())
    }
    private var valid: Bool { !draft.po.trimmed.isEmpty }
    private func save() {
        if store.change({ try $0.saveOrder(draft, new: original == nil) }) {
            store.selectOrder(draft.id)
            store.orderDialog = nil
        }
    }

    var body: some View {
        BoardDialog(changed: draft != original, canSave: valid, save: save, close: { store.orderDialog = nil }) {
            VStack(alignment: .leading, spacing: 15) {
                Text(original == nil ? "新建空白订单" : "编辑订单信息").font(.headline)
                OrderHeaderFields(order: $draft)
                TextField("订单备注", text: $draft.notes, axis: .vertical).lineLimit(2...6).textFieldStyle(.plain)
                    .padding(10).background(.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                HStack {
                    Spacer()
                    Button("取消") { store.orderDialog = nil }.buttonStyle(BoardButton())
                    Button("保存", action: save).buttonStyle(BoardButton(primary: true))
                        .keyboardShortcut(.defaultAction).disabled(!valid)
                }
            }.padding(20).frame(width: 650)
        }
    }
}

private struct ItemEditor: View {
    let store: Store
    let order: ProductionOrder
    let original: OrderItem?
    @ViewState private var item: OrderItem
    @ViewState private var quantity: String
    @ViewState private var confirming = false

    init(store: Store, order: ProductionOrder, original: OrderItem?) {
        self.store = store
        self.order = order
        self.original = original
        _item = ViewState(initialValue: original ?? OrderItem())
        _quantity = ViewState(initialValue: original.map { String($0.ordered) } ?? "")
    }

    private func save() {
        var copy = item
        copy.ordered = Double(quantity.trimmed) ?? 0
        if store.change({ try $0.saveItem(copy, in: order) }) { store.orderDialog = nil }
    }

    var body: some View {
        BoardDialog(changed: item != original || Double(quantity) != original?.ordered,
                    save: save, close: { store.orderDialog = nil }) {
            VStack(alignment: .leading, spacing: 12) {
                Text(original == nil ? "新增明细" : "编辑明细").font(.headline)
                TextField("型号 / 料号", text: $item.code).dialogField()
                TextField("品名 / 规格尺码", text: $item.spec).dialogField()
                HStack {
                    TextField("订购数", text: $quantity).dialogField()
                    TextField("单位（双、件、套、PCS）", text: $item.unit).dialogField()
                }
                Text("已制作 \(item.produced.qty)  ·  已出货 \(item.shipped.qty)").foregroundStyle(.secondary)
                TextField("备注", text: $item.notes).dialogField()
                HStack {
                    if original != nil {
                        Button("删除明细") { confirming = true }.disabled(item.produced > 0)
                    }
                    Spacer()
                    Button("取消") { store.orderDialog = nil }
                    Button("保存", action: save).buttonStyle(BoardButton(primary: true)).keyboardShortcut(.defaultAction)
                }
            }.buttonStyle(BoardButton()).padding(20).frame(width: 460)
        }.alert("删除该明细？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if store.change({ try $0.saveItem(item, in: order, deleting: true) }) { store.orderDialog = nil }
            }
        }
    }
}

private struct BulkProduction: View {
    let store: Store
    let order: ProductionOrder
    @ViewState private var values: [String: String] = [:]
    private func save() {
        if store.recordProduction(order, values: values) { store.orderDialog = nil }
    }

    var body: some View {
        let pending = order.items.filter { $0.produced < $0.ordered }
        BoardDialog(changed: !values.isEmpty, save: save, close: { store.orderDialog = nil }) {
            VStack(spacing: 14) {
                Text("批量录今日产量").font(.headline)
                ScrollView {
                    LazyVStack {
                        if pending.isEmpty { Text("暂无待产明细") }
                        ForEach(pending) { item in
                            HStack {
                                Text(item.title)
                                Spacer()
                                Text("待产 \((item.ordered - item.produced).qty) \(item.unit)").foregroundStyle(.secondary)
                                TextField("新增数量", text: Binding(get: { values[item.id] ?? "" }, set: { values[item.id] = $0 })).dialogField().frame(width: 110)
                            }
                        }
                    }
                }.frame(maxHeight: 320)
                HStack {
                    Spacer()
                    Button("取消") { store.orderDialog = nil }.buttonStyle(BoardButton())
                    Button("保存产量", action: save).buttonStyle(BoardButton(primary: true)).disabled(values.isEmpty)
                }
            }.padding(20).frame(width: 590)
        }
    }
}
