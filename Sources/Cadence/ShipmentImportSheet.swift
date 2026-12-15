import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

struct ShipmentTarget: Hashable {
    let orderID: String
    let itemID: String
}

struct ShipmentOption: Identifiable {
    let id: ShipmentTarget
    let po: String
    let item: OrderItem
    var title: String { "\(po) · \(item.title)" }
}

struct ShipmentDraftLine: Identifiable {
    let source: ParsedShipmentLine
    var id: UUID { source.id }
    var included: Bool
    var target: ShipmentTarget?
    var amount: String
    var quantity: Double { max(0, Double.parseQty(amount) ?? 0) }

    init(_ line: ParsedShipmentLine) {
        source = line
        included = line.included
        if let orderID = line.matchedOrderID, let itemID = line.matchedItemID {
            target = ShipmentTarget(orderID: orderID, itemID: itemID)
        }
        amount = line.quantity.inputQty
    }
}

struct ShipmentReview {
    let options: [ShipmentOption]
    let items: [ShipmentTarget: ShipmentOption]
    var orderIDs = Set<String>()
    let selected: [ShipmentDraftLine]
    var total = 0.0
    var shortage = 0.0
    var excessive = Set<String>()
    var insufficient = Set<String>()
    var valid = true

    init(_ rows: [ShipmentDraftLine], order: ProductionOrder) {
        self.init(rows, orders: [order])
    }

    init(_ rows: [ShipmentDraftLine], orders: [ProductionOrder]) {
        options = orders.flatMap { order in
            order.items.map { item in
                ShipmentOption(id: ShipmentTarget(orderID: order.id, itemID: item.id), po: order.po, item: item)
            }
        }
        items = Dictionary(uniqueKeysWithValues: options.map { ($0.id, $0) })
        selected = rows.filter(\.included)
        var totals: [ShipmentTarget: Double] = [:]
        for row in selected {
            let quantity = row.quantity
            total += quantity
            guard quantity.isFinite, quantity > 0, let id = row.target, items[id] != nil else {
                valid = false
                continue
            }
            orderIDs.insert(id.orderID)
            totals[id, default: 0] += quantity
        }
        for (id, quantity) in totals {
            guard let item = items[id]?.item else { continue }
            let shipped = item.shipped + quantity
            if shipped > item.ordered + 1e-9 {
                excessive.insert(id.itemID)
            } else if shipped > item.produced + 1e-9 {
                insufficient.insert(id.itemID)
                shortage += shipped - item.produced
            }
        }
        valid = valid && !selected.isEmpty && excessive.isEmpty && total.isFinite
    }
}

extension ShipmentBatch {
    static func contentHash(data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func contentHash(text: String) -> String {
        let normalized = text.trimmed
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return contentHash(data: Data(normalized.utf8))
    }

    static func duplicateSummary(for hash: String, in batches: [ShipmentBatch]) -> String? {
        guard !hash.isEmpty else { return nil }
        let matches = batches.filter { $0.sourceHash == hash }
            .sorted { ($0.shippedAt ?? $0.created) > ($1.shippedAt ?? $1.created) }
        guard !matches.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var seen = Set<String>()
        let labels = matches.compactMap { batch -> String? in
            let label = "\(batch.number) · \(formatter.string(from: batch.shippedAt ?? batch.created))"
            return seen.insert(label).inserted ? label : nil
        }
        return "此内容已导入过（批次 \(labels.joined(separator: "、"))），请确认是否重复出货。"
    }
}

struct ShipmentImportSheet: View {
    let store: Store
    let order: ProductionOrder
    @ViewState private var paste = false
    @ViewState private var pasted = ""
    @ViewState private var instruction = ""
    @ViewState private var sheets: [ImportSheet] = []
    @ViewState private var index = 0
    @ViewState private var allSheets = false
    @ViewState private var fileName = ""
    @ViewState private var hash = ""
    @ViewState private var targeted = false
    @ViewState private var pendingDrop: UUID?
    @ViewState private var missingKey = false
    @ViewState private var operation: Task<Void, Never>?
    @ViewState private var progress = ""
    @ViewState private var message = ""
    @ViewState private var warnings: [String] = []
    @ViewState private var failed: ShipmentParseBatch?
    @ViewState private var rows: [ShipmentDraftLine] = []
    @ViewState private var number = ""
    @ViewState private var date: Date?
    @ViewState private var notes = ""
    @ViewState private var autoProduce = true
    @ViewState private var defaults: (number: String, date: Date, notes: String)?

    private var busy: Bool { operation != nil }
    private var orders: [ProductionOrder] {
        var candidates = store.data.orders.filter { !$0.archived && !$0.items.isEmpty }
        if let index = candidates.firstIndex(where: { $0.id == order.id }), index != 0 {
            let current = candidates.remove(at: index)
            candidates.insert(current, at: 0)
        }
        return candidates
    }

    private var sourceHash: String {
        guard paste else { return hash }
        return pasted.trimmed.isEmpty ? "" : ShipmentBatch.contentHash(text: pasted)
    }

    private func canSave(_ review: ShipmentReview) -> Bool {
        !busy && !number.trimmed.isEmpty && date != nil && review.valid && (autoProduce || review.shortage == 0)
    }

    var body: some View {
        let review = ShipmentReview(rows, orders: orders)
        BoardDialog(changed: !rows.isEmpty || !pasted.isEmpty, canSave: canSave(review), save: save, close: close) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(rows.isEmpty ? "导入出货" : "核对出货明细").font(.headline)
                    Text(order.po).badge(.blue).lineLimit(1)
                    Spacer()
                    if busy {
                        ProgressView().controlSize(.small)
                        Text(progress).font(.caption)
                    } else if !rows.isEmpty {
                        Button("返回修改") {
                            rows = []
                            resetMessages()
                        }.buttonStyle(BoardButton(height: 28, inset: 10))
                    }
                    Button("取消", action: close).buttonStyle(BoardButton(height: 28, inset: 10))
                }
                if missingKey {
                    HStack {
                        Text("未配置 API Key，出货明细需要 AI 解析。").foregroundStyle(.orange)
                        Button("前往设置") {
                            close()
                            store.openAISettings = true
                        }.buttonStyle(.link)
                    }.font(.caption)
                }
                if let warning = ShipmentBatch.duplicateSummary(for: sourceHash, in: store.data.batches) {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout.weight(.medium)).foregroundStyle(.orange)
                        .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
                }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.red) }
                if !warnings.isEmpty || failed != nil {
                    HStack {
                        ScrollView {
                            let errors = failed?.failures.map { "分片 \($0.index + 1) 失败 · \($0.message)" } ?? []
                            Text((errors + warnings).joined(separator: "\n"))
                                .font(.caption).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 40)
                        if let failed {
                            Button("重试失败分片") { recognize(retry: failed) }
                                .buttonStyle(BoardButton(height: 28, inset: 10)).disabled(busy)
                        }
                    }
                }
                Group {
                    if rows.isEmpty { input } else { preview(review) }
                }.disabled(busy)
            }
            .padding(22).frame(width: rows.isEmpty ? 500 : 820)
            .onAppear { missingKey = DeepSeekKey.resolve().source == .none }
            .onDisappear { pendingDrop = nil; operation?.cancel() }
        }
    }

    private var input: some View {
        VStack(spacing: 12) {
            Text("支持单 PO 或多 PO 合并出货，自动匹配全部进行中订单。未标注 PO 时优先匹配当前订单。")
                .font(.callout).foregroundStyle(.secondary)
            BoardSegments(first: "上传表格", second: "粘贴文本", selection: $paste)
                .onChange(of: paste) { pendingDrop = nil; resetMessages() }
            TextField("整理指令（可选） · 如双转 PCS", text: $instruction).dialogField()
                .onChange(of: instruction) { resetMessages() }
            if paste {
                TextEditor(text: $pasted).font(.body).frame(height: 160).padding(6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(alignment: .topLeading) {
                        if pasted.isEmpty {
                            Text("粘贴出货明细文本").foregroundStyle(.secondary).padding(10).allowsHitTesting(false)
                        }
                    }
                    .onChange(of: pasted) { resetMessages() }
            } else {
                upload
                if sheets.count > 1 {
                    BoardSegments(first: "当前工作表", second: "全部工作表", selection: $allSheets)
                        .onChange(of: allSheets) { resetMessages() }
                    if !allSheets {
                        dropdown(sheets[index].name, count: sheets.count) { close in
                            ForEach(sheets.indices, id: \.self) { i in
                                PanelRow(title: sheets[i].name, selected: i == index) {
                                    close()
                                    index = i
                                    resetMessages()
                                }
                            }
                        }
                    }
                }
            }
            Button("AI 解析出货") { recognize() }
                .buttonStyle(BoardButton(primary: true, height: 30, inset: 14))
                .disabled(missingKey || (paste ? pasted.trimmed.isEmpty : sheets.isEmpty))
            Text("AI 解析会将原文、文件名、指令和全部候选进行中订单的明细、PO、客户及品牌发送至配置的 API。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var upload: some View {
        Button(action: choose) {
            VStack(spacing: 10) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 20, weight: .medium)).foregroundStyle(Color.accentColor)
                    .frame(width: 48, height: 48).background(Color.accentColor.opacity(0.11), in: Circle())
                Text(fileName.isEmpty ? "拖入出货明细表，或点击选择文件" : fileName)
                    .font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(fileName.isEmpty ? "XLSX  ·  CSV  ·  XLS" : "点击或拖入新文件替换")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).frame(height: 160)
            .background(Color.accentColor.opacity(targeted ? 0.08 : 0.022), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.accentColor.opacity(targeted ? 0.85 : 0.3),
                                                                      style: StrokeStyle(lineWidth: 1, dash: [6, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            guard !busy, let first = providers.first else { return false }
            let token = UUID()
            pendingDrop = token
            first.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                let url = data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                Task { @MainActor in
                    guard pendingDrop == token else { return }
                    pendingDrop = nil
                    if let url { load(url) } else { message = "无法读取拖入的文件，请点击选择。" }
                }
            }
            return true
        }
    }

    private func dropdown<Content: View>(_ label: String, count: Int,
                                         @ViewBuilder content: @escaping (@escaping () -> Void) -> Content) -> some View {
        BoardDropdown(width: 390) {
            HStack {
                Text(label).font(.system(size: 12)).lineLimit(1)
                Spacer(minLength: 4)
                DisclosureMark()
            }
            .padding(8).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        } content: { close in
            ScrollView {
                LazyVStack(spacing: 2) { content(close) }
            }.frame(height: min(220, CGFloat(count) * 34))
        }
    }

    private func preview(_ review: ShipmentReview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("批次号")
                TextField("批次号", text: $number).dialogField().frame(width: 175)
                Text("出货日期")
                BoardDatePicker(selection: $date)
                TextField("备注（可选）", text: $notes).dialogField()
            }.font(.system(size: 12))
            HStack {
                Text("来源 PO · 型号 / 规格").frame(width: 180, alignment: .leading)
                Text("目标订单明细")
                Spacer()
                Text("出货数量").frame(width: 130)
                Text("状态").frame(width: 80)
            }.font(.caption).foregroundStyle(.secondary).padding(.leading, 36)
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach($rows) { $row in
                        line($row, review: review)
                    }
                }
            }.frame(height: 290)
            Divider()
            HStack {
                if review.orderIDs.count > 1 {
                    Text("涉及 \(review.orderIDs.count) 个 PO ·")
                }
                Text("已选 \(review.selected.count) 行 · 出货 \(review.total.qty)").monospacedDigit()
                Spacer()
                if review.shortage > 0 {
                    Toggle("自动补齐缺失产量（+\(review.shortage.qty)）", isOn: $autoProduce)
                        .toggleStyle(BoardCheckbox())
                }
                Button("确认导入出货", action: save)
                    .buttonStyle(BoardButton(primary: true, height: 30, inset: 14)).disabled(!canSave(review))
            }
        }
    }

    private func line(_ binding: Binding<ShipmentDraftLine>, review: ShipmentReview) -> some View {
        let row = binding.wrappedValue
        let selected = row.target.flatMap { review.items[$0] }
        let item = selected?.item
        let po = row.source.sourcePO.isEmpty ? (selected?.po ?? "未标注 PO") : row.source.sourcePO
        let source = [row.source.sourceCode, row.source.sourceSpec].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 8) {
            Toggle("导入", isOn: binding.included).labelsHidden().toggleStyle(BoardCheckbox())
            VStack(alignment: .leading, spacing: 3) {
                Text(po).badge(.blue).lineLimit(1)
                Text(source.isEmpty ? "—" : source).lineLimit(1)
            }
            .frame(width: 180, alignment: .leading)
            .help([po, source, row.source.notes].joined(separator: " "))
            dropdown(selected?.title ?? "选择订单明细", count: review.options.count + 1) { close in
                PanelRow(title: "清除匹配", selected: item == nil) { close(); binding.target.wrappedValue = nil }
                ForEach(review.options) { option in
                    let remaining = max(0, option.item.ordered - option.item.shipped)
                    PanelRow(title: "\(option.title) · 欠 \(remaining.qty) \(option.item.unit)", selected: row.target == option.id) {
                        close()
                        binding.target.wrappedValue = option.id
                    }
                }
            }
            TextField("数量", text: binding.amount).dialogField().frame(width: 90)
            Text(row.source.unit.isEmpty ? item?.unit ?? "" : row.source.unit).lineLimit(1).frame(width: 40)
            Group {
                if !row.included { Text("未选").badge(.secondary) }
                else if row.quantity <= 0 { Text("数量无效").badge(.red) }
                else if let item {
                    if review.excessive.contains(item.id) { Text("超欠货").badge(.red) }
                    else if review.insufficient.contains(item.id) { Text("缺现货").badge(.orange) }
                    else { Text("正常").badge(.green) }
                } else { Text("未匹配").badge(.orange) }
            }.frame(width: 74)
        }
        .font(.system(size: 12)).padding(7)
        .background(Color.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
    }

    private func resetMessages() {
        failed = nil
        warnings = []
        message = ""
    }

    private func choose() {
        pendingDrop = nil
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["xlsx", "csv", "xls"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }

    private func load(_ url: URL) {
        resetMessages()
        sheets = []
        fileName = ""
        hash = ""
        index = 0
        allSheets = false
        progress = "正在读取表格…"
        operation = Task {
            defer { operation = nil }
            do {
                let worker = Task.detached {
                    let sheets = try OrderImportParser.parse(url)
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    return (sheets, ShipmentBatch.contentHash(data: data))
                }
                let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                sheets = result.0
                hash = result.1
                fileName = url.lastPathComponent
            } catch { message = error.localizedDescription }
        }
    }

    private func updateProgress(_ completed: Int, _ total: Int) {
        progress = "正在解析分片 \(completed)/\(total)…"
    }

    private func recognize(retry: ShipmentParseBatch? = nil) {
        pendingDrop = nil
        let key = DeepSeekKey.resolve()
        missingKey = key.source == .none
        guard !missingKey, !busy else { return }
        let service = store.preferences.deepSeekService(key: key)
        progress = "正在解析…"
        message = ""
        operation = Task {
            defer { operation = nil }
            do {
                let shipment: ParsedShipment
                if paste {
                    let result = try await service.parseShipmentText(pasted, orders: orders, defaultOrderID: order.id, instruction: instruction)
                    shipment = result.shipment
                    warnings = result.warnings
                } else {
                    let result: ShipmentParseBatch
                    if let retry {
                        result = try await service.retryFailedShipment(retry, progress: updateProgress)
                    } else {
                        result = try await service.parseShipmentSheets(allSheets ? sheets : [sheets[index]],
                            orders: orders, defaultOrderID: order.id,
                            fileName: fileName, instruction: instruction, progress: updateProgress)
                    }
                    failed = result.failures.isEmpty ? nil : result
                    warnings = result.warnings
                    shipment = result.shipment
                }
                try Task.checkCancellation()
                let previous = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
                if !shipment.lines.isEmpty {
                    if previous.isEmpty {
                        defaults = nil
                        autoProduce = true
                    }
                    applyHeader(shipment)
                }
                rows = shipment.lines.map { previous[$0.id] ?? ShipmentDraftLine($0) }
            } catch { message = error.localizedDescription }
        }
    }

    private func applyHeader(_ shipment: ParsedShipment) {
        let shippedAt = shipment.shippedAt ?? defaults?.date ?? .now
        var batchNumber = shipment.batchNumber
        if batchNumber.isEmpty && !paste { batchNumber = (fileName as NSString).deletingPathExtension }
        if batchNumber.isEmpty {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyMMdd"
            batchNumber = "SH-" + formatter.string(from: shippedAt) + "-" + UUID().uuidString.prefix(4)
        }
        // A recovered earlier chunk can supply missing fields. Keep edits made during review.
        if defaults == nil || number == defaults?.number { number = batchNumber }
        if defaults == nil || date == defaults?.date { date = shippedAt }
        if defaults == nil || notes == defaults?.notes { notes = shipment.notes }
        defaults = (batchNumber, shippedAt, shipment.notes)
    }

    private func save() {
        let review = ShipmentReview(rows, orders: orders)
        guard canSave(review) else { return }
        let batch = ShipmentBatch(number: number.trimmed, client: order.client, shippedAt: date,
                                  sourceName: paste ? nil : fileName, sourceHash: sourceHash, notes: notes.trimmed)
        let allocations = review.selected.map { row in
            let automatic = row.target?.orderID == row.source.matchedOrderID && row.target?.itemID == row.source.matchedItemID
            return (orderID: row.target?.orderID ?? "", itemID: row.target?.itemID ?? "", quantity: row.quantity,
                    mode: automatic ? "ai" : "manual", notes: row.source.notes)
        }
        if store.change({ try $0.importShipments(batch, allocations: allocations, orders: orders, autoProduce: autoProduce) }) {
            close()
        }
    }

    private func close() {
        pendingDrop = nil
        operation?.cancel()
        store.orderDialog = nil
    }
}
