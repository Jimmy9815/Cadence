import SwiftUI

enum OrderDialog {
    case upload, uploadFile(URL), header(ProductionOrder?), item(ProductionOrder, OrderItem?), bulk(ProductionOrder)
    case shipmentImport(ProductionOrder)
    case logs(String), batches(String), archive
}

private struct FieldGroup<Content: View>: View {
    let label: String
    var required: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                if required {
                    Text("*")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.red)
                }
            }
            content()
        }
    }
}

struct OrderHeaderFields: View {
    @Environment(Store.self) private var store
    @Binding var order: ProductionOrder

    var body: some View {
        let directory = ClientBrandDirectory(store.data.cards, orders: store.data.orders)
        let client = Binding(get: { order.client }, set: { name in
            guard name != order.client else { return }
            var updated = order
            updated.client = name
            if name.trimmed.isEmpty || !directory.brands(for: name).contains(updated.brand.trimmed) {
                updated.brand = ""
            }
            order = updated
        })
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                FieldGroup(label: "订单名称", required: true) {
                    TextField("例如 PO-2026-001", text: $order.po).dialogField()
                }
                FieldGroup(label: "客户") {
                    NamePicker(label: "客户", value: client, names: directory.clients)
                }
            }
            HStack(spacing: 12) {
                FieldGroup(label: "品牌") {
                    NamePicker(label: "品牌", value: $order.brand, names: directory.brands(for: order.client),
                               requiresClient: order.client.trimmed.isEmpty)
                }
                FieldGroup(label: "交期") {
                    BoardDatePicker(selection: $order.due)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

struct OrderDialogs: View {
    let store: Store
    let dialog: OrderDialog
    @ViewState private var deleting: ProductionOrder?
    private func close() { store.orderDialog = nil }

    var body: some View {
        dialogContent.environment(store)
    }

    @ViewBuilder private var dialogContent: some View {
        switch dialog {
        case .upload:
            OrderImportSheet(store: store)
        case .uploadFile(let url):
            OrderImportSheet(store: store, initialURL: url)
        case .shipmentImport(let order):
            ShipmentImportSheet(store: store, order: order)
        case .header(let order):
            OrderEditor(store: store, original: order)
        case let .item(order, item):
            ItemEditor(store: store, order: order, original: item)
        case .bulk(let order):
            BulkProduction(store: store, order: order)
        case .archive:
            list("订单归档库", subtitle: "已归档的订单可随时恢复到侧边栏", empty: store.archivedOrders.isEmpty, emptyText: "暂无已归档的订单") {
                ForEach(store.archivedOrders) { order in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(order.po).font(.system(size: 13, weight: .semibold))
                                if !order.client.isEmpty {
                                    Text(order.client).badge(.blue)
                                }
                            }
                            Text("共 \(order.items.count) 项 · 制作 \(orderPercent(order.produced, order.total)) · 出货 \(orderPercent(order.shipped, order.total))")
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("恢复到侧边栏") {
                            store.archiveOrder(order, restore: true)
                        }
                        .buttonStyle(BoardButton(height: 27, inset: 10))
                        Button {
                            deleting = order
                        } label: {
                            Text("永久删除").foregroundStyle(.red)
                        }
                        .buttonStyle(BoardButton(height: 27, inset: 10))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
            .alert("永久删除「\(deleting?.po ?? "")」？", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { order in
                    Button("取消", role: .cancel) {}
                    Button("永久删除", role: .destructive) { store.change { try $0.deleteOrder(order) } }
                } message: { _ in Text("订单明细、产量及出货记录将一起删除，无法撤销。") }
        case .logs(let id):
            let items = store.data.orders.first { $0.id == id }?.items ?? []
            let logs = items.flatMap { item in item.logs.map { (item, $0) } }.sorted { $0.1.loggedAt > $1.1.loggedAt }
            list("产量记录", subtitle: "按录入时间倒序显示，可单条撤销", empty: logs.isEmpty, emptyText: "暂无产量录入记录") {
                ForEach(logs, id: \.1.id) { item, log in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Text(log.loggedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Text("+\(log.delta.qty) \(item.unit)")
                            .badge(.blue)
                            .monospacedDigit()
                        Button("撤销") {
                            store.change { try $0.undoProduction(log.id) }
                        }
                        .buttonStyle(BoardButton(height: 26, inset: 9))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        case .batches(let id):
            let order = store.data.orders.first { $0.id == id }
            let ids = order?.batchIDs ?? []
            list("出货批次", subtitle: "记录每次发出的现货明细", empty: ids.isEmpty, emptyText: "暂无出货批次记录") {
                ForEach(store.data.batches.filter { ids.contains($0.id) }) { batch in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(batch.number, systemImage: "shippingbox")
                                .font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Text((batch.shippedAt ?? batch.created).formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 11.5).monospacedDigit())
                                .foregroundStyle(.secondary)
                            if let order {
                                Button("撤销") {
                                    store.change { try $0.undoShipment(batch.id, in: order) }
                                }
                                .buttonStyle(BoardButton(height: 26, inset: 9))
                            }
                        }
                        let detail = [batch.sourceName ?? "", batch.notes].filter { !$0.trimmed.isEmpty }.joined(separator: " · ")
                        if !detail.isEmpty {
                            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(detail)
                        }
                        VStack(spacing: 5) {
                            ForEach(order?.items ?? []) { item in
                                ForEach(item.allocations.filter { $0.batchID == batch.id }) { allocation in
                                    HStack {
                                        Text(item.title)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(allocation.quantity.qty) \(item.unit)")
                                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    }
                                }
                            }
                        }
                    }
                    .padding(12)
                    .background(Color.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        }
    }

    private func list<Rows: View>(
        _ title: String,
        subtitle: String,
        empty: Bool,
        emptyText: String,
        @ViewBuilder rows: @escaping () -> Rows
    ) -> some View {
        BoardDialog(close: close) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.system(size: 15, weight: .semibold))
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("关闭", action: close)
                        .buttonStyle(BoardButton(height: 27, inset: 10))
                }

                ScrollView {
                    LazyVStack(spacing: 8) {
                        if empty {
                            Text(emptyText)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 36)
                        } else {
                            rows()
                        }
                    }
                }
                .frame(maxHeight: 360)
            }
            .padding(20)
            .frame(width: 620)
        }
    }
}

private struct OrderDraftDialog<Content: View>: View {
    let store: Store
    let changed: () -> Bool
    let valid: () -> Bool
    let save: () -> Void
    @ViewBuilder let content: (@escaping () -> Void) -> Content
    @ViewState private var owner = UUID().uuidString

    private func confirmClose() -> Bool {
        if changed() {
            let alert = NSAlert()
            alert.messageText = "要保存更改吗？"
            alert.informativeText = valid() ? "放弃后将丢失本次更改。" : "请先补全或修正输入后再保存。"
            alert.addButton(withTitle: "保存").isEnabled = valid()
            alert.addButton(withTitle: "放弃").hasDestructiveAction = true
            alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                save()
                return store.orderDialog == nil
            case .alertSecondButtonReturn: break
            default: return false
            }
        }
        store.orderDialog = nil
        return true
    }

    private func cancel() { _ = confirmClose() }

    var body: some View {
        BoardDialog(close: cancel) {
            content(cancel)
        }
        .onAppear {
            store.draftOwnerID = owner
            store.unsavedDraftGuard = confirmClose
        }
        .onDisappear {
            if store.draftOwnerID == owner {
                store.unsavedDraftGuard = nil
                store.draftOwnerID = nil
            }
        }
    }
}

private struct OrderEditor: View {
    let store: Store
    let original: ProductionOrder?
    @ViewState private var initial: ProductionOrder
    @ViewState private var draft: ProductionOrder

    init(store: Store, original: ProductionOrder?) {
        self.store = store
        self.original = original
        let initial = original ?? ProductionOrder()
        _initial = ViewState(initialValue: initial)
        _draft = ViewState(initialValue: initial)
    }

    private var valid: Bool { !draft.po.trimmed.isEmpty }

    private func save() {
        if store.change({ try $0.saveOrder(draft, new: original == nil) }) {
            store.selectOrder(draft.id)
            store.orderDialog = nil
        }
    }

    var body: some View {
        OrderDraftDialog(store: store, changed: { draft != initial }, valid: { valid }, save: save) { cancel in
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(original == nil ? "新建空白订单" : "编辑订单信息")
                        .font(.system(size: 15, weight: .semibold))
                    Text("填写订单名称、客户、品牌与交期，方便在侧边栏与看板中联动追踪")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                OrderHeaderFields(order: $draft)

                FieldGroup(label: "订单备注") {
                    TextField("补充交货要求、包装说明或其他注意事项…", text: $draft.notes, axis: .vertical)
                        .lineLimit(3...6)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(10)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                HStack(spacing: 8) {
                    Spacer()
                    Button("取消", action: cancel)
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(BoardButton(height: 30, inset: 12))
                    Button("保存", action: save)
                        .buttonStyle(BoardButton(primary: true, height: 30, inset: 14))
                        .keyboardShortcut(.defaultAction)
                        .disabled(!valid)
                }
            }
            .padding(22)
            .frame(width: 540)
        }
    }
}

private struct ItemEditor: View {
    let store: Store
    let order: ProductionOrder
    let original: OrderItem?
    @ViewState private var initial: OrderItem
    @ViewState private var item: OrderItem
    @ViewState private var quantity: String
    @ViewState private var confirming = false

    init(store: Store, order: ProductionOrder, original: OrderItem?) {
        self.store = store
        self.order = order
        self.original = original
        let initial = original ?? OrderItem()
        _initial = ViewState(initialValue: initial)
        _item = ViewState(initialValue: initial)
        _quantity = ViewState(initialValue: original.map { $0.ordered.inputQty } ?? "")
    }

    private var valid: Bool {
        guard let amount = Double.parseQty(quantity) else { return false }
        return amount > 0 && amount >= item.produced && !item.title.isEmpty
    }

    private func save() {
        guard valid, let amount = Double.parseQty(quantity) else { return }
        var copy = item
        copy.ordered = amount
        if store.change({ try $0.saveItem(copy, in: order) }) { store.orderDialog = nil }
    }

    var body: some View {
        OrderDraftDialog(store: store, changed: {
            item != initial || quantity != (original?.ordered.inputQty ?? "")
        }, valid: { valid }, save: save) { cancel in
            VStack(alignment: .leading, spacing: 14) {
                Text(original == nil ? "新增明细" : "编辑明细")
                    .font(.system(size: 15, weight: .semibold))

                FieldGroup(label: "型号 / 品名") {
                    TextField("例如 FX1 后胸壳", text: $item.model).dialogField()
                }
                HStack(spacing: 12) {
                    FieldGroup(label: "料号") {
                        TextField("ERP / 客户料号（选填）", text: $item.code).dialogField()
                    }
                    FieldGroup(label: "尺码 / 码数") {
                        TextField("例如 SM/MD/LG 或全段共用", text: $item.size).dialogField()
                        if item.size.trimmed.isEmpty {
                            HStack(spacing: 6) {
                                Text("未匹配到尺码，请人工确认：")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                Button("全段共用") { item.size = "全段共用" }
                                    .buttonStyle(.link)
                                    .font(.caption)
                            }
                        }
                    }
                }
                FieldGroup(label: "颜色 / 材质说明") {
                    TextField("颜色、厚度、工艺等，成品可留空", text: $item.spec).dialogField()
                }
                HStack(spacing: 12) {
                    FieldGroup(label: "订购数", required: true) {
                        TextField("0", text: $quantity).dialogField()
                        if !quantity.isEmpty {
                            let amount = Double.parseQty(quantity) ?? 0
                            if amount <= 0 || amount < item.produced {
                                Text(amount <= 0 ? "请输入有效正数" : "不能低于已制作数量")
                                    .font(.caption).foregroundStyle(.red)
                            }
                        }
                    }
                    FieldGroup(label: "单位") {
                        TextField("双、件、套、PCS", text: $item.unit).dialogField()
                    }
                }
                FieldGroup(label: "备注") {
                    TextField("可选备注", text: $item.notes).dialogField()
                }

                if original != nil {
                    HStack(spacing: 12) {
                        Text("已制作 \(item.produced.qty) \(item.unit)")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text("·").foregroundStyle(.tertiary)
                        Text("已出货 \(item.shipped.qty) \(item.unit)")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                HStack(spacing: 8) {
                    if original != nil {
                        Button {
                            confirming = true
                        } label: {
                            Text("删除明细").foregroundStyle(item.produced > 0 ? Color.secondary : Color.red)
                        }
                        .buttonStyle(BoardButton(height: 30, inset: 10))
                        .disabled(item.produced > 0)
                        .help(item.produced > 0 ? "已有生产记录的明细不可删除" : "删除该明细")
                    }
                    Spacer()
                    Button("取消", action: cancel)
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(BoardButton(height: 30, inset: 12))
                    Button("保存", action: save)
                        .buttonStyle(BoardButton(primary: true, height: 30, inset: 14))
                        .keyboardShortcut(.defaultAction)
                        .disabled(!valid)
                }
            }
            .padding(22)
            .frame(width: 460)
        }
        .alert("删除该明细？", isPresented: $confirming) {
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

    private var hasInput: Bool {
        values.values.contains { !$0.trimmed.isEmpty }
    }

    private var valid: Bool {
        order.canRecordProduction(values)
    }

    private func save() {
        guard valid else { return }
        if store.recordProduction(order, values: values) { store.orderDialog = nil }
    }

    var body: some View {
        let pending = order.items.filter { $0.produced < $0.ordered }
        OrderDraftDialog(store: store, changed: { hasInput }, valid: { valid }, save: save) { cancel in
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("批量录今日产量")
                        .font(.system(size: 15, weight: .semibold))
                    Text("至少填写一项正数，留空或填 0 的条目会跳过")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                ScrollView {
                    LazyVStack(spacing: 7) {
                        if pending.isEmpty {
                            Text("本单所有明细均已生产完成")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 32)
                        } else {
                            ForEach(pending) { item in
                                let left = item.pending
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(item.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .lineLimit(1)
                                        Text("待产 \(left.qty) \(item.unit)")
                                            .font(.system(size: 11).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    if let error = item.productionError(values[item.id] ?? "", bulk: true) {
                                        Text(error).font(.caption).foregroundStyle(.red).fixedSize()
                                    }
                                    Button("填满") {
                                        values[item.id] = left.inputQty
                                    }
                                    .buttonStyle(BoardButton(height: 26, inset: 8))
                                    TextField("新增数量", text: Binding(
                                        get: { values[item.id] ?? "" },
                                        set: { values[item.id] = $0 }
                                    ))
                                    .dialogField()
                                    .frame(width: 108)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                }
                .frame(maxHeight: 340)

                HStack(spacing: 8) {
                    Spacer()
                    Button("取消", action: cancel)
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(BoardButton(height: 30, inset: 12))
                    Button("保存产量", action: save)
                        .buttonStyle(BoardButton(primary: true, height: 30, inset: 14))
                        .disabled(!valid)
                }
            }
            .padding(22)
            .frame(width: 580)
        }
    }
}
