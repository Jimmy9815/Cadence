import SwiftUI
import UniformTypeIdentifiers

struct OrderImportSheet: View {
    let store: Store
    var initialURL: URL? = nil
    @ViewState private var sheets: [ImportSheet] = []
    @ViewState private var index = 0
    @ViewState private var mapping = OrderMapping()
    @ViewState private var drafts: [ProductionOrder] = []
    @ViewState private var active = 0
    @ViewState private var excluded: Set<String> = []
    @ViewState private var modes: [String: OrderImportMode] = [:]
    @ViewState private var targets: [String: String] = [:]
    @ViewState private var expanded = false
    @ViewState private var paste = false
    @ViewState private var pasted = ""
    @ViewState private var instruction = ""
    @ViewState private var usedAI = false
    @ViewState private var warnings: [String] = []
    @ViewState private var operation: Task<Void, Never>?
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

    private var draft: ProductionOrder {
        get { drafts[active] }
        nonmutating set { drafts[active] = newValue }
    }
    private var selected: [ProductionOrder] { drafts.filter { !excluded.contains($0.id) } }
    private var mode: OrderImportMode { modes[draft.id] ?? .create }
    private func matches(_ order: ProductionOrder) -> [ProductionOrder] {
        store.data.orders.filter { $0.po.trimmed.caseInsensitiveCompare(order.po.trimmed) == .orderedSame }
    }
    private func existing(_ order: ProductionOrder) -> ProductionOrder? {
        let options = matches(order)
        return options.first { $0.id == targets[order.id] } ?? options.first
    }
    private var valid: Bool {
        !busy && !selected.isEmpty && selected.allSatisfy { !$0.po.trimmed.isEmpty && !$0.items.isEmpty }
    }

    var body: some View {
        BoardDialog(changed: !drafts.isEmpty || !pasted.isEmpty, canSave: valid, save: save, close: { store.orderDialog = nil }) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(drafts.isEmpty ? "导入新订单" : "自动整理预览").font(.headline)
                    if busy { ProgressView().controlSize(.small) }
                    Spacer()
                    if !drafts.isEmpty {
                        Button(paste ? "修改文本" : "重新选择文件") {
                            if paste { drafts = []; message = "" } else { choose() }
                        }
                        .buttonStyle(BoardButton(height: 28, inset: 10))
                        .disabled(busy)
                    }
                    Button("取消") { operation?.cancel(); store.orderDialog = nil }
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

                Group {
                    if drafts.isEmpty { input } else { preview }
                }
                .disabled(busy)
            }
            .padding(22)
            .frame(width: drafts.isEmpty ? 500 : 820)
            .onDisappear { operation?.cancel() }
            .onAppear {
                if !loadedInitial, let url = initialURL {
                    loadedInitial = true
                    load(url)
                }
            }
        }
    }

    private var instructions: some View {
        TextField("拆分 / 整理指令（可选） · 按交期拆单 / 双转 PCS / 只保留 FX1", text: $instruction)
            .dialogField()
    }

    private var input: some View {
        VStack(spacing: 12) {
            Picker("", selection: $paste) {
                Text("上传表格").tag(false)
                Text("粘贴文本").tag(true)
            }
            .labelsHidden().pickerStyle(.segmented)
            .onChange(of: paste) { message = "" }
            instructions
            if paste {
                TextEditor(text: $pasted)
                    .font(.body).frame(height: 160).padding(6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(alignment: .topLeading) {
                        if pasted.isEmpty {
                            Text("粘贴微信、邮件或表格文本").foregroundStyle(.secondary)
                                .padding(10).allowsHitTesting(false)
                        }
                    }
                Button("AI 识别订单", action: reorganize)
                    .buttonStyle(BoardButton(primary: true, height: 30, inset: 14))
                    .disabled(pasted.trimmed.isEmpty)
            } else { upload }
            Text(paste || store.preferences.aiImportEnabled
                 ? "AI 解析会将原文、指令及客户和品牌名录发送至配置的 API。"
                 : "当前使用本地列映射，整理指令仅在 AI 解析时生效。")
                .font(.caption).foregroundStyle(.secondary)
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
                let count = drafts.reduce(0) { $0 + $1.items.count }
                Text(usedAI ? "AI 识别 · \(drafts.count) 张订单 · 共 \(count) 项" : "本地规则")
                    .badge(usedAI ? .green : .blue)
                Text("\(fileName) · \(draft.items.count) 项 · 共 \(draft.total.qty)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if !sheets.isEmpty {
                    Button(expanded ? "收起列映射" : "调整列映射（本地规则）") {
                        if usedAI { selectSheet(0) }
                        expanded.toggle()
                    }
                    .buttonStyle(BoardButton(height: 27, inset: 10))
                }
            }
            HStack {
                instructions
                Button("AI 重新整理", action: reorganize)
                    .buttonStyle(BoardButton(height: 28, inset: 10))
            }
            if drafts.count > 1 { switches }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !warnings.isEmpty {
                        Text(warnings.joined(separator: "\n")).font(.caption).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if expanded { mappingPanel }

                    let current = draft
                    OrderHeaderFields(order: Binding(get: {
                        drafts.first { $0.id == current.id } ?? current
                    }, set: { updated in
                        guard let position = drafts.firstIndex(where: { $0.id == updated.id }) else { return }
                        if drafts[position].po != updated.po {
                            modes[updated.id] = nil
                            targets[updated.id] = nil
                        }
                        drafts[position] = updated
                    }))
                    .id(current.id)
                    .onChange(of: current.client) { applyTemplate() }

                    if let existing = existing(current) {
                        let matches = matches(current)
                        HStack(spacing: 8) {
                            Label("PO 已存在", systemImage: "exclamationmark.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.orange)
                            choice(existing.client + (existing.archived ? " · 归档" : " · 进行中"),
                                   matches.map { "\($0.client) · \($0.created.formatted()) · \($0.items.count) 项" }) {
                                targets[current.id] = matches[$0].id
                            }
                            choice(mode.rawValue, OrderImportMode.allCases.map(\.rawValue)) {
                                modes[current.id] = OrderImportMode.allCases[$0]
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
                Button(drafts.count > 1 ? "生成 \(selected.count) 个订单" : "生成订单页面", action: save)
                    .buttonStyle(BoardButton(primary: true, height: 30, inset: 14))
                    .disabled(!valid)
            }
        }
    }

    private var switches: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(Array(drafts.enumerated()), id: \.element.id) { position, order in
                    HStack(spacing: 6) {
                        Toggle("", isOn: Binding(get: { !excluded.contains(order.id) }, set: { include in
                            if include { excluded.remove(order.id) } else { excluded.insert(order.id) }
                        })).labelsHidden().toggleStyle(BoardCheckbox())
                        let title = order.po.trimmed.isEmpty ? "待填 PO" : order.po
                        Button("\(title) · \(order.items.count) 项") { active = position }
                            .buttonStyle(.plain)
                    }
                    .padding(8)
                    .background((active == position ? Color.accentColor : .secondary).opacity(0.13),
                                in: RoundedRectangle(cornerRadius: 8))
                }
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
        guard !busy else { return }
        busy = true
        message = ""
        operation = Task {
            defer { busy = false }
            do {
                let parsed = try await Task.detached { try OrderImportParser.parse(url) }.value
                try Task.checkCancellation()
                sheets = parsed
                fileName = url.deletingPathExtension().lastPathComponent
                expanded = false
                if store.preferences.aiImportEnabled {
                    let key = DeepSeekKey.resolve()
                    if key.source != .none {
                        await recognize(key, fallback: true)
                        return
                    }
                }
                selectSheet(0)
            } catch { message = error.localizedDescription }
        }
    }

    private func reorganize() {
        guard !busy else { return }
        busy = true
        message = ""
        operation = Task {
            defer { busy = false }
            await recognize(.resolve(), fallback: false)
        }
    }

    private func recognize(_ key: DeepSeekKey, fallback: Bool) async {
        do {
            let service = store.preferences.deepSeekService(key: key)
            let directory = ClientBrandDirectory(store.data.cards)
            let clients = Set(directory.clients + store.data.orders.map { $0.client.trimmed })
            let brands = Set(directory.brands(for: "") + store.data.orders.map { $0.brand.trimmed })
            let clientList = clients.subtracting([""]).sorted()
            let brandList = brands.subtracting([""]).sorted()
            let result: (orders: [ProductionOrder], warnings: [String])
            if paste {
                result = try await service.parseOrders(pasted, fileName: "", instruction: instruction,
                                                       clients: clientList, brands: brandList)
            } else {
                let source = sheets
                result = try await service.parseSheets(source, fileName: fileName, instruction: instruction,
                                                       clients: clientList, brands: brandList)
            }
            try Task.checkCancellation()
            reset(result.orders, ai: true)
            warnings = result.warnings
            expanded = false
        } catch {
            guard !Task.isCancelled else { return }
            message = "AI 解析失败 · " + error.localizedDescription
            if fallback {
                selectSheet(0)
                message += " 已切换至本地规则。"
            }
        }
    }

    private func reset(_ orders: [ProductionOrder], ai: Bool) {
        active = 0
        drafts = orders
        usedAI = ai
        warnings = []
        excluded = []
        targets = [:]
        modes = [:]
    }

    private func selectSheet(_ i: Int) {
        index = i
        mapping = OrderMapping.detect(sheets[i])
        inferred = OrderImportParser.preview(sheets[i], mapping)
        reset([inferred], ai: false)
        if draft.po.isEmpty { draft.po = fileName }
        appliedClient = ""
        applyTemplate()
    }

    private func applyTemplate() {
        guard !usedAI, !drafts.isEmpty else { return }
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
        let orders = selected
        var firstID = ""
        if store.change({ db in
            try db.transaction {
                for order in orders {
                    let template = usedAI || order.client.trimmed.isEmpty ? nil
                        : try mapping.template(client: order.client, sheet: sheets[index])
                    let id = try db.importOrder(order, existing: existing(order), mode: modes[order.id] ?? .create,
                                                template: template, generate: generate)
                    if firstID.isEmpty { firstID = id }
                }
            }
        }) {
            store.orderDialog = nil
            store.selectOrder(firstID)
        }
    }
}
