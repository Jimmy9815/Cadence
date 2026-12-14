import SwiftUI
import UniformTypeIdentifiers

struct OrderImportSheet: View {
    let store: Store
    var initialURL: URL? = nil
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
    @ViewState private var uploadHovering = false
    @ViewState private var loadedInitial = false
    @ViewState private var fileName = ""
    @ViewState private var message = ""
    @ViewState private var appliedClient = ""
    @ViewState private var inferred = ProductionOrder()
    @Environment(\.colorScheme) private var colorScheme

    private var matches: [ProductionOrder] {
        store.data.orders.filter { $0.po.trimmed.caseInsensitiveCompare(draft.po.trimmed) == .orderedSame }
    }
    private var existing: ProductionOrder? { matches.first { $0.id == targetID } ?? matches.first }
    private var valid: Bool { !draft.po.trimmed.isEmpty && !draft.items.isEmpty && !busy }

    var body: some View {
        BoardDialog(changed: !sheets.isEmpty, canSave: valid, save: save, close: { store.orderDialog = nil }) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sheets.isEmpty ? "导入新订单" : "自动整理预览")
                            .font(.system(size: 15, weight: .semibold))
                        Text(sheets.isEmpty ? "选择或拖入采购单表格，系统将自动识别型号、规格与数量" : "核对表头信息与明细列后即可一键生成订单页面")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !sheets.isEmpty {
                        Button("重新选择文件", action: choose)
                            .buttonStyle(BoardButton(height: 28, inset: 10))
                            .disabled(busy)
                    }
                    Button("取消") { store.orderDialog = nil }
                        .buttonStyle(BoardButton(height: 28, inset: 10))
                }

                if !message.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                        Text(message)
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if sheets.isEmpty { upload } else { preview }
            }
            .padding(22)
            .frame(width: sheets.isEmpty ? 500 : 820)
            .onAppear {
                if !loadedInitial, let url = initialURL {
                    loadedInitial = true
                    load(url)
                }
            }
        }
    }

    private var upload: some View {
        VStack(spacing: 14) {
            Button(action: choose) {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color.accentColor.opacity(targeted ? 0.20 : 0.11))
                            .frame(width: 48, height: 48)
                        Image(systemName: busy ? "hourglass" : "square.and.arrow.down")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    VStack(spacing: 4) {
                        Text(busy ? "正在整理表格…" : (targeted ? "松开立即解析表格" : "拖入订单表格，或点击选择文件"))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("自动识别表头、型号、规格与订购数量")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        ForEach(["XLSX", "CSV", "XLS"], id: \.self) { ext in
                            Text(ext)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Color.secondary.opacity(0.10), in: Capsule())
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 184)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(targeted
                              ? Color.accentColor.opacity(0.08)
                              : (uploadHovering ? Color.primary.opacity(0.04) : Color.primary.opacity(0.022)))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            Color.accentColor.opacity(targeted ? 0.85 : (uploadHovering ? 0.55 : 0.30)),
                            style: StrokeStyle(lineWidth: targeted ? 1.5 : 1, dash: [6, 4])
                        )
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { uploadHovering = $0 }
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

            HStack {
                Text("还没有现成表格？")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button("手动新建空白订单 →") { store.orderDialog = .header(nil) }
                    .buttonStyle(.link)
                    .font(.system(size: 12, weight: .medium))
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(busy ? "正在整理…" : "\(fileName) · 识别 \(draft.items.count) 项 · 共 \(draft.total.qty)")
                    .badge(draft.items.isEmpty ? .orange : .green)
                    .lineLimit(1)
                Spacer()
                Button(expanded ? "收起列映射" : "调整列映射") { expanded.toggle() }
                    .buttonStyle(BoardButton(height: 27, inset: 10))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if expanded { mappingPanel }

                    OrderHeaderFields(order: $draft)
                        .onChange(of: draft.client) { applyTemplate() }
                        .onChange(of: draft.po) { mode = .create; targetID = "" }

                    if let existing {
                        HStack(spacing: 8) {
                            Label("PO 已存在", systemImage: "exclamationmark.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.orange)
                            choice(existing.client + (existing.archived ? " · 归档" : " · 进行中"),
                                   matches.map { "\($0.client) · \($0.created.formatted()) · \($0.items.count) 项" }) {
                                targetID = matches[$0].id
                            }
                            choice(mode.rawValue, OrderImportMode.allCases.map(\.rawValue)) {
                                mode = OrderImportMode.allCases[$0]
                            }
                            if existing.archived && mode != .create {
                                Text("将恢复到侧边栏").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    VStack(spacing: 0) {
                        HStack {
                            Text("型号 / 料号与规格").frame(maxWidth: .infinity, alignment: .leading)
                            Text("订购数").frame(width: 110, alignment: .trailing)
                            Text("单位").frame(width: 64)
                            Text("备注").frame(width: 170, alignment: .leading)
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Color.secondary.opacity(0.06))

                        if draft.items.isEmpty {
                            Text("未识别到有效明细，请点击右上角「调整列映射」核对表头与列。")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.orange)
                                .padding(.vertical, 20)
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(draft.items.enumerated()), id: \.element.id) { idx, item in
                                    if idx > 0 {
                                        Divider().padding(.horizontal, 12)
                                    }
                                    HStack {
                                        Text(item.title).frame(maxWidth: .infinity, alignment: .leading)
                                        Text(item.ordered.qty).monospacedDigit().frame(width: 110, alignment: .trailing)
                                        Text(item.unit).frame(width: 64)
                                        Text(item.notes).foregroundStyle(.secondary).frame(width: 170, alignment: .leading)
                                    }
                                    .font(.system(size: 12.5))
                                    .lineLimit(1)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                }
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08), lineWidth: 0.75)
                    )
                }
            }
            .frame(maxHeight: 350)

            HStack {
                Toggle("生成量产卡", isOn: $generate).toggleStyle(BoardCheckbox())
                Text("同时在「生产」看板自动生成关联量产卡片")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .onTapGesture { generate.toggle() }
                Spacer()
                Button("生成订单页面", action: save)
                    .buttonStyle(BoardButton(primary: true, height: 30, inset: 14))
                    .disabled(!valid)
            }
        }
    }

    private var mappingPanel: some View {
        let sheet = sheets[index]
        let row = sheet.rows[mapping.header]
        let count = sheet.rows.map(\.count).max() ?? 0
        let titles = ["忽略"] + (0..<count).map { i in "\(i+1) · " + (row.indices.contains(i) ? row[i] : "") }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("工作表").font(.system(size: 12)).foregroundStyle(.secondary)
                choice(sheet.name, sheets.map(\.name)) { selectSheet($0) }
                Text("表头行").font(.system(size: 12)).foregroundStyle(.secondary)
                choice("第 \(mapping.header+1) 行", sheet.rows.prefix(100).enumerated().map {
                    "\($0.offset+1) · " + $0.element.prefix(4).joined(separator: " ")
                }) { i in
                    mapping = OrderMapping.detect(ImportSheet(name: sheet.name, rows: [sheet.rows[i]]))
                    mapping.header = i
                    refreshMapping()
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), alignment: .leading, spacing: 8) {
                ForEach(OrderMapping.fields, id: \.self) { field in
                    HStack(spacing: 6) {
                        Text(field).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                        let selected = (mapping.columns[field] ?? -1) + 1
                        choice(titles.indices.contains(selected) ? titles[selected] : "忽略", titles) { column in
                            mapping.columns[field] = column == 0 ? nil : column - 1
                            refreshMapping()
                        }
                    }
                }
            }
            Text("生成订单时会自动为该客户记住此次列映射")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func choice(_ label: String, _ values: [String], select: @escaping (Int) -> Void) -> some View {
        BoardDropdown(width: 235) {
            HStack(spacing: 5) {
                Text(label).font(.system(size: 12)).lineLimit(1)
                DisclosureMark()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        } content: { close in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(values.indices, id: \.self) { i in
                        PanelRow(title: values[i], selected: values[i] == label) { close(); select(i) }
                    }
                }
            }
            .frame(height: min(240, CGFloat(values.count) * 34))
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
