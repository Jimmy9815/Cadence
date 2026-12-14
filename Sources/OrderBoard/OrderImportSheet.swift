import SwiftUI
import UniformTypeIdentifiers

struct OrderImportSheet: View {
    let store: Store
    @ViewState private var sheets: [ImportSheet] = []
    @ViewState private var index = 0
    @ViewState private var mapping = OrderMapping()
    @ViewState private var draft = ProductionOrder()
    @ViewState private var expanded = false
    @ViewState private var mode = OrderImportMode.create
    @ViewState private var targetID = ""
    @ViewState private var generate = true
    @ViewState private var busy = false
    @ViewState private var targeted = false
    @ViewState private var fileName = ""
    @ViewState private var message = ""
    @ViewState private var appliedClient = ""
    @ViewState private var inferred = ProductionOrder()

    private var matches: [ProductionOrder] {
        store.data.orders.filter { $0.po.trimmed.caseInsensitiveCompare(draft.po.trimmed) == .orderedSame }
    }
    private var existing: ProductionOrder? { matches.first { $0.id == targetID } ?? matches.first }
    private var valid: Bool { !draft.po.trimmed.isEmpty && !draft.items.isEmpty && !busy }

    var body: some View {
        BoardDialog(changed: !sheets.isEmpty, canSave: valid, save: save, close: { store.orderDialog = nil }) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(sheets.isEmpty ? "导入新订单" : "自动整理预览").font(.headline)
                    Spacer()
                    if !sheets.isEmpty { Button("重新选择文件", action: choose).disabled(busy) }
                    Button("取消") { store.orderDialog = nil }
                }
                if !message.isEmpty { Text(message).foregroundStyle(.red) }
                if sheets.isEmpty { upload } else { preview }
            }.padding(20).frame(width: sheets.isEmpty ? 520 : 830)
                .buttonStyle(BoardButton(height: 28))
        }
    }

    private var upload: some View {
        VStack(spacing: 15) {
            Button(action: choose) {
                VStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.down").font(.largeTitle).foregroundStyle(Color.accentColor)
                    Text(busy ? "正在整理表格…" : "拖入表格或点击选择文件")
                    Text("XLSX · CSV · XLS").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
            }.buttonStyle(BoardButton(height: 176))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor.opacity(targeted ? 1 : 0.35),
                    style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                .disabled(busy)
                .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                    guard !busy, let first = providers.first else { return false }
                    first.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                        let url = data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                        Task { @MainActor in
                            if let url { load(url) } else { message = "无法读取拖入的文件，请点击选择。" }
                        }
                    }
                    return true
                }
            Button("手动新建空白订单 →") { store.orderDialog = .header(nil) }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(busy ? "正在整理…" : "\(fileName) · 识别 \(draft.items.count) 项 · 共 \(draft.total.qty)")
                    .badge(draft.items.isEmpty ? .orange : .green).lineLimit(1)
                Spacer()
                Button(expanded ? "收起列映射" : "调整列映射") { expanded.toggle() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if expanded { mappingPanel }
                    OrderHeaderFields(order: $draft)
                        .onChange(of: draft.client) { applyTemplate() }
                        .onChange(of: draft.po) { mode = .create; targetID = "" }
                    if let existing {
                        HStack {
                            Text("PO 已存在").foregroundStyle(.orange)
                            choice(existing.client + (existing.archived ? " · 归档" : " · 进行中"),
                                   matches.map { "\($0.client) · \($0.created.formatted()) · \($0.items.count) 项" }) {
                                targetID = matches[$0].id
                            }
                            choice(mode.rawValue, OrderImportMode.allCases.map(\.rawValue)) {
                                mode = OrderImportMode.allCases[$0]
                            }
                            if existing.archived && mode != .create { Text("将恢复到侧边栏").font(.caption) }
                        }
                    }
                    HStack {
                        Text("型号 / 料号与规格").frame(maxWidth: .infinity, alignment: .leading)
                        Text("订购数").frame(width: 115, alignment: .trailing)
                        Text("单位").frame(width: 65)
                        Text("备注").frame(width: 180, alignment: .leading)
                    }.font(.caption).foregroundStyle(.secondary)
                    if draft.items.isEmpty { Text("未识别到有效明细，请调整表头、型号或规格及订购数列。").foregroundStyle(.orange) }
                    LazyVStack {
                        ForEach(draft.items) { item in
                            Divider()
                            HStack {
                                Text(item.title).frame(maxWidth: .infinity, alignment: .leading)
                                Text(item.ordered.qty).monospacedDigit().frame(width: 115, alignment: .trailing)
                                Text(item.unit).frame(width: 65)
                                Text(item.notes).frame(width: 180, alignment: .leading)
                            }.lineLimit(1).padding(.vertical, 3)
                        }
                    }
                }
            }.frame(maxHeight: 340)
            HStack {
                Toggle("生成量产卡", isOn: $generate).toggleStyle(BoardCheckbox())
                Text("同时在「生产」看板自动生成关联量产卡片").onTapGesture { generate.toggle() }
                Spacer()
                Button("生成订单页面", action: save).buttonStyle(BoardButton(primary: true)).disabled(!valid)
            }
        }
    }

    private var mappingPanel: some View {
        let sheet = sheets[index]
        let row = sheet.rows[mapping.header]
        let count = sheet.rows.map(\.count).max() ?? 0
        let titles = ["忽略"] + (0..<count).map { i in "\(i+1) · " + (row.indices.contains(i) ? row[i] : "") }
        return VStack(alignment: .leading) {
            HStack {
                Text("工作表")
                choice(sheet.name, sheets.map(\.name)) { selectSheet($0) }
                Text("表头")
                choice("第 \(mapping.header+1) 行", sheet.rows.prefix(100).enumerated().map {
                    "\($0.offset+1) · " + $0.element.prefix(4).joined(separator: " ")
                }) { i in
                    mapping = OrderMapping.detect(ImportSheet(name: sheet.name, rows: [sheet.rows[i]]))
                    mapping.header = i
                    refreshMapping()
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), alignment: .leading) {
                ForEach(OrderMapping.fields, id: \.self) { field in
                    HStack {
                        Text(field).font(.caption).frame(width: 88, alignment: .leading)
                        let selected = (mapping.columns[field] ?? -1) + 1
                        choice(titles.indices.contains(selected) ? titles[selected] : "忽略", titles) { column in
                            mapping.columns[field] = column == 0 ? nil : column - 1
                            refreshMapping()
                        }
                    }
                }
            }
            Text("生成订单时为该客户保存列映射").font(.caption).foregroundStyle(.secondary)
        }.padding(8).background(.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private func choice(_ label: String, _ values: [String], select: @escaping (Int) -> Void) -> some View {
        BoardDropdown(width: 235) {
            HStack {
                Text(label).lineLimit(1)
                DisclosureMark()
            }.padding(5).background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        } content: { close in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(values.indices, id: \.self) { i in
                        PanelRow(title: values[i], selected: values[i] == label) { close(); select(i) }
                    }
                }
            }.frame(height: min(240, CGFloat(values.count) * 34))
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["xlsx", "csv", "xls"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }

    private func load(_ url: URL) {
        busy = true
        message = ""
        Task {
            defer { busy = false }
            do {
                sheets = try await Task.detached { try OrderImportParser.parse(url) }.value
                fileName = url.deletingPathExtension().lastPathComponent
                expanded = false
                selectSheet(0)
            } catch { message = error.localizedDescription }
        }
    }

    private func selectSheet(_ i: Int) {
        index = i
        mapping = OrderMapping.detect(sheets[i])
        draft = OrderImportParser.preview(sheets[i], mapping)
        inferred = draft
        targetID = ""
        mode = .create
        if draft.po.isEmpty { draft.po = fileName }
        appliedClient = ""
        applyTemplate()
    }

    private func applyTemplate() {
        let client = draft.client.trimmed
        guard !client.isEmpty, client != appliedClient,
              let saved = store.data.templates.first(where: { $0.client == client && $0.kind == "order" }) else { return }
        appliedClient = client
        mapping = OrderMapping.detect(sheets[index], template: saved)
        refreshMapping()
    }

    private func refreshMapping() {
        let result = OrderImportParser.preview(sheets[index], mapping)
        draft.items = result.items
        if draft.po == inferred.po || draft.po == fileName || draft.po.isEmpty { draft.po = result.po.isEmpty ? fileName : result.po }
        if draft.client == inferred.client || draft.client.isEmpty { draft.client = result.client }
        if draft.brand == inferred.brand || draft.brand.isEmpty { draft.brand = result.brand }
        if draft.due == inferred.due { draft.due = result.due }
        inferred = result
    }

    private func save() {
        guard valid else { return }
        var id = draft.id
        if store.change({ db in
            let template = draft.client.trimmed.isEmpty ? nil : try mapping.template(client: draft.client, sheet: sheets[index])
            id = try db.importOrder(draft, existing: existing, mode: mode, template: template, generate: generate)
        }) {
            store.orderDialog = nil
            store.selectOrder(id)
        }
    }
}
