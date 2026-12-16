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
    @ViewState private var pendingDrop: UUID?
    @ViewState private var loadedInitial = false
    @ViewState private var fileName = ""
    @ViewState private var message = ""
    @ViewState private var appliedClient = ""
    @ViewState private var inferred: [ProductionOrder] = []
    @ViewState private var allSheets = false
    @ViewState private var missingKey = false
    @ViewState private var progressText = ""
    @ViewState private var failedBatch: DeepSeekService.Batch?
    @ViewState private var savedAIState: AIState?
    @ViewState private var editingSizeIDs: Set<String> = []
    @Environment(\.colorScheme) private var colorScheme

    private struct AIState {
        let drafts: [ProductionOrder]
        let active: Int
        let excluded: Set<String>
        let modes: [String: OrderImportMode]
        let targets: [String: String]
        let warnings: [String]
        let batch: DeepSeekService.Batch?
        let index: Int
        let allSheets: Bool
        let instruction: String
    }

    private var draft: ProductionOrder { drafts[active] }
    private var submitTitle: String {
        let orders = selected
        guard orders.count == 1, let order = orders.first else { return "导入 \(orders.count) 张订单" }
        let action = modes[order.id] ?? .create
        return action == .create ? "新建订单" : action.rawValue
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
        BoardDialog(changed: !drafts.isEmpty || !pasted.isEmpty, canSave: valid, save: save, close: close) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(drafts.isEmpty ? "导入新订单" : "自动整理预览").font(.headline)
                    if busy {
                        ProgressView().controlSize(.small)
                        Text(progressText).font(.caption)
                    }
                    Spacer()
                    if !drafts.isEmpty || (busy && !paste) {
                        Button(paste ? "修改文本" : "重新选择文件") {
                            if paste {
                                operation?.cancel()
                                busy = false
                                reset([], ai: false)
                                message = ""
                            } else { choose() }
                        }
                        .buttonStyle(BoardButton(height: 28, inset: 10))
                    }
                    Button("取消", action: close)
                        .buttonStyle(BoardButton(height: 28, inset: 10))
                }

                if missingKey {
                    HStack {
                        Text(paste ? "未配置 API Key，粘贴文本需要 AI 解析。" : "未配置 API Key，当前使用本地列映射。")
                            .font(.caption).foregroundStyle(.orange)
                        Button("前往设置") {
                            close()
                            store.openAISettings = true
                        }.buttonStyle(.link)
                    }
                }
                if let batch = failedBatch {
                    HStack {
                        ScrollView {
                            Text(batch.failures.map { "分片 \($0.index + 1) 失败 · \($0.message)" }.joined(separator: "\n"))
                                .font(.caption).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 38)
                        Button("重试失败分片") { reorganize(retry: batch) }.disabled(busy)
                    }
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
            .onDisappear { pendingDrop = nil; operation?.cancel() }
            .onAppear {
                missingKey = store.preferences.aiImportEnabled && DeepSeekKey.resolve().source == .none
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
            BoardSegments(first: "上传表格", second: "粘贴文本", selection: $paste)
                .onChange(of: paste) { pendingDrop = nil; message = "" }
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
                Button("AI 识别订单", action: { reorganize() })
                    .buttonStyle(BoardButton(primary: true, height: 30, inset: 14))
                    .disabled(pasted.trimmed.isEmpty || missingKey)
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
                        if usedAI { switchToLocal() }
                        expanded.toggle()
                    }
                    .buttonStyle(BoardButton(height: 27, inset: 10))
                }
            }
            if sheets.count > 1 {
                HStack {
                    Text("AI 解析范围")
                    BoardSegments(first: "当前工作表", second: "全部工作表", selection: $allSheets)
                        .frame(width: 215)
                    if !allSheets {
                        choice(sheets[index].name, sheets.map(\.name), selected: index) { i in
                            if usedAI { index = i } else if i != index { selectSheet(i) }
                        }
                    }
                    Spacer()
                }
            }
            HStack {
                if savedAIState != nil {
                    Button("切回 AI 拆单结果", action: restoreAI)
                }
                instructions
                Button(sheets.count > 1 ? (allSheets ? "AI 解析全部工作表" : "AI 解析当前工作表") : "AI 重新整理", action: { reorganize() })
                    .buttonStyle(BoardButton(height: 28, inset: 10))
                    .disabled(missingKey)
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
                        let changedClient = drafts[position].client != updated.client
                        drafts[position] = updated
                        if changedClient && position == active { applyTemplate() }
                    }))
                    .id(current.id)
                    .disabled(mode == .append)

                    if let existing = existing(current) {
                        let matches = matches(current)
                        HStack(spacing: 8) {
                            Label("PO 已存在", systemImage: "exclamationmark.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.orange)
                            choice(existing.client + (existing.archived ? " · 归档" : " · 进行中"),
                                   matches.map { "\($0.client) · \($0.created.formatted()) · \($0.items.count) 项" },
                                   selected: matches.firstIndex { $0.id == existing.id }) {
                                targets[current.id] = matches[$0].id
                            }
                            choice(mode.rawValue, OrderImportMode.allCases.map(\.rawValue), selected: OrderImportMode.allCases.firstIndex(of: mode)) {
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
                        if mode == .append {
                            Text("仅追加明细，保留原订单的客户、品牌、交期和备注。").font(.caption)
                        } else if mode == .replace {
                            Text("覆盖订单头与匹配明细，保留原订单备注，清理未匹配且无流水的明细。").font(.caption)
                        }
                    }

                    let missingSizeCount = current.items.filter { $0.displaySize.isEmpty }.count
                    if missingSizeCount > 0 {
                        HStack(spacing: 8) {
                            Label("有 \(missingSizeCount) 项未识别到尺码/规格，请人工填写或确认为全段共用", systemImage: "exclamationmark.circle.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.orange)
                            Spacer(minLength: 8)
                            Button("空尺码全部设为全段共用") {
                                fillMissingSizes(in: current.id, value: "全段共用")
                            }
                            .buttonStyle(BoardButton(height: 24, inset: 8))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Text("型号 / 料号").frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            Text("规格").frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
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
                                    HStack(spacing: 8) {
                                        OrderModelCell(item: item).help(item.title)
                                        importSpecCell(orderID: current.id, item: item)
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
                Button(submitTitle, action: save)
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
                choice(sheet.name, sheets.map(\.name), selected: index) { selectSheet($0) }
                Text("表头行").font(.system(size: 12)).foregroundStyle(.secondary)
                choice("第 \(mapping.header+1) 行", sheet.rows.prefix(100).enumerated().map {
                    "\($0.offset+1) · " + $0.element.prefix(4).joined(separator: " ")
                }, selected: mapping.header) { i in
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
                        choice(titles.indices.contains(selected) ? titles[selected] : "忽略", titles, selected: selected) { column in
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

    private func choice(_ label: String, _ values: [String], selected: Int?, select: @escaping (Int) -> Void) -> some View {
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
                        PanelRow(title: values[i], selected: i == selected) { close(); select(i) }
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

    private func close() {
        pendingDrop = nil
        operation?.cancel()
        store.orderDialog = nil
    }

    private func finish() {
        guard !Task.isCancelled else { return }
        busy = false
        progressText = ""
        operation = nil
    }

    private func load(_ url: URL) {
        pendingDrop = nil
        operation?.cancel()
        if !fileName.isEmpty { instruction = "" }
        fileName = url.deletingPathExtension().lastPathComponent
        sheets = []
        index = 0
        allSheets = false
        mapping = OrderMapping()
        inferred = []
        appliedClient = ""
        savedAIState = nil
        expanded = false
        reset([], ai: false)
        message = ""
        busy = true
        progressText = "正在读取表格…"
        operation = Task {
            defer { finish() }
            do {
                let worker = Task.detached { try OrderImportParser.parse(url) }
                let parsed = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                sheets = parsed
                if store.preferences.aiImportEnabled {
                    let key = DeepSeekKey.resolve()
                    missingKey = key.source == .none
                    if !missingKey && parsed.count == 1 {
                        await recognize(key)
                        return
                    }
                }
                selectSheet(0)
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription
            }
        }
    }

    private func reorganize(retry: DeepSeekService.Batch? = nil) {
        guard !busy else { return }
        let key = DeepSeekKey.resolve()
        missingKey = key.source == .none
        guard !missingKey else { return }
        busy = true
        message = ""
        operation = Task {
            defer { finish() }
            await recognize(key, retry: retry)
        }
    }

    private func updateProgress(_ completed: Int, _ total: Int) {
        guard !Task.isCancelled else { return }
        progressText = "正在解析分片 \(completed)/\(total)…"
    }

    private func recognize(_ key: DeepSeekKey, retry: DeepSeekService.Batch? = nil) async {
        do {
            try Task.checkCancellation()
            let service = store.preferences.deepSeekService(key: key)
            let directory = ClientBrandDirectory(store.data.cards)
            let clients = Set(directory.clients + store.data.orders.map { $0.client.trimmed })
            let brands = Set(directory.brands(for: "") + store.data.orders.map { $0.brand.trimmed })
            let clientList = clients.subtracting([""]).sorted()
            let brandList = brands.subtracting([""]).sorted()
            if paste {
                let result = try await service.parseOrders(pasted, instruction: instruction,
                                                           clients: clientList, brands: brandList)
                try Task.checkCancellation()
                reset(result.orders, ai: true)
                warnings = result.warnings
                return
            }

            let result: DeepSeekService.Batch
            if let retry {
                result = try await service.retryFailed(retry, progress: updateProgress)
            } else {
                let source = allSheets ? sheets : [sheets[index]]
                result = try await service.parseSheets(source, fileName: fileName, instruction: instruction,
                    clients: clientList, brands: brandList, progress: updateProgress)
            }
            try Task.checkCancellation()
            if result.orders.isEmpty {
                if drafts.isEmpty { selectSheet(index) }
                message = usedAI ? "本次没有可用订单，保留原预览。" : "未获得 AI 订单，当前使用本地规则。"
            } else {
                if let retry, usedAI, !retry.orders.isEmpty {
                    reconcile(result.orders, previous: retry.orders, byItems: true)
                } else {
                    reset(result.orders, ai: true)
                }
                savedAIState = nil
                warnings = result.warnings
                expanded = false
            }
            failedBatch = result.failures.isEmpty ? nil : result
        } catch {
            guard !Task.isCancelled else { return }
            message = "AI 解析失败 · " + error.localizedDescription
            if drafts.isEmpty && !paste {
                selectSheet(index)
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
        failedBatch = nil
    }

    private func switchToLocal() {
        savedAIState = AIState(drafts: drafts, active: active, excluded: excluded, modes: modes,
            targets: targets, warnings: warnings, batch: failedBatch, index: index,
            allSheets: allSheets, instruction: instruction)
        message = ""
        selectSheet(index)
    }

    private func restoreAI() {
        guard let state = savedAIState else { return }
        reset(state.drafts, ai: true)
        active = state.active
        excluded = state.excluded
        modes = state.modes
        targets = state.targets
        warnings = state.warnings
        failedBatch = state.batch
        index = state.index
        allSheets = state.allSheets
        instruction = state.instruction
        expanded = false
        message = ""
        savedAIState = nil
    }

    private func selectSheet(_ i: Int) {
        index = i
        mapping = OrderMapping.detect(sheets[i])
        reset([], ai: false)
        inferred = []
        refreshMapping()
        appliedClient = ""
        applyTemplate()
    }

    private func applyTemplate() {
        guard !usedAI, !drafts.isEmpty else { return }
        let client = draft.client.trimmed
        guard client != appliedClient else { return }
        let saved = store.data.templates.first { $0.client == client && $0.kind == "order" }
        let hadTemplate = !appliedClient.isEmpty
        appliedClient = saved == nil ? "" : client
        guard saved != nil || hadTemplate else { return }
        let next = OrderMapping.detect(sheets[index], template: saved).upgraded
        guard next != mapping else { return }
        mapping = next
        refreshMapping()
    }

    private func refreshMapping() {
        var result = OrderImportParser.previewOrders(sheets[index], mapping)
        if result.orders.count == 1 && result.orders[0].po.isEmpty { result.orders[0].po = fileName }
        warnings = result.warnings
        reconcile(result.orders, previous: inferred, byItems: false)
        inferred = result.orders
    }

    // Match local groups by source PO and retried groups by stable item IDs.
    private func reconcile(_ incoming: [ProductionOrder], previous: [ProductionOrder], byItems: Bool) {
        let activeID = drafts.indices.contains(active) ? draft.id : nil
        var lookup: [String: Int] = [:]
        for (i, order) in previous.enumerated() {
            if byItems {
                for item in order.items { lookup[item.id] = i }
            } else { lookup[order.po] = i }
        }
        var reused = Set<Int>()
        var updated = incoming
        for i in incoming.indices {
            let source = incoming[i]
            let match = byItems ? source.items.lazy.compactMap { lookup[$0.id] }.first : lookup[source.po]
            guard let j = match ?? (!byItems && previous.count == 1 && incoming.count == 1 ? 0 : nil),
                  drafts.indices.contains(j), reused.insert(j).inserted else { continue }
            let old = drafts[j], base = previous[j]
            updated[i].id = old.id
            if source.po == base.po { updated[i].po = old.po }
            if old.client != base.client { updated[i].client = old.client }
            if old.brand != base.brand { updated[i].brand = old.brand }
            if old.due != base.due { updated[i].due = old.due }
            if old.notes != base.notes { updated[i].notes = old.notes }
            if updated[i].po != old.po || source.po != base.po {
                modes[old.id] = nil
                targets[old.id] = nil
            }
        }
        let ids = Set(updated.map(\.id))
        modes = modes.filter { ids.contains($0.key) }
        targets = targets.filter { ids.contains($0.key) }
        excluded.formIntersection(ids)
        drafts = updated
        active = drafts.firstIndex { $0.id == activeID } ?? 0
    }

    private func setItemSize(orderID: String, itemID: String, value: String) {
        guard let orderIdx = drafts.firstIndex(where: { $0.id == orderID }),
              let itemIdx = drafts[orderIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        drafts[orderIdx].items[itemIdx].size = value
    }

    private func fillMissingSizes(in orderID: String, value: String) {
        guard let orderIdx = drafts.firstIndex(where: { $0.id == orderID }) else { return }
        for i in drafts[orderIdx].items.indices where drafts[orderIdx].items[i].displaySize.isEmpty {
            let itemID = drafts[orderIdx].items[i].id
            drafts[orderIdx].items[i].size = value
            editingSizeIDs.remove(itemID)
        }
    }

    @ViewBuilder
    private func importSpecCell(orderID: String, item: OrderItem) -> some View {
        let isEditing = editingSizeIDs.contains(item.id)
        if !item.displaySize.isEmpty && !isEditing {
            Button {
                editingSizeIDs.insert(item.id)
            } label: {
                OrderSpecCell(item: item)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("点击修改尺码/规格")
        } else {
            HStack(spacing: 6) {
                TextField("待填尺码", text: Binding(
                    get: {
                        guard let o = drafts.first(where: { $0.id == orderID }),
                              let found = o.items.first(where: { $0.id == item.id }) else { return item.size }
                        return found.size
                    },
                    set: { value in
                        editingSizeIDs.insert(item.id)
                        setItemSize(orderID: orderID, itemID: item.id, value: value)
                    }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(colorScheme == .dark ? Color.black.opacity(0.25) : Color.white)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            item.displaySize.isEmpty ? Color.orange.opacity(0.6) : Color.accentColor.opacity(0.45),
                            lineWidth: 0.75
                        )
                )
                .onSubmit {
                    if !item.displaySize.isEmpty { editingSizeIDs.remove(item.id) }
                }

                if item.displaySize.isEmpty {
                    Button("全段共用") {
                        setItemSize(orderID: orderID, itemID: item.id, value: "全段共用")
                        editingSizeIDs.remove(item.id)
                    }
                    .buttonStyle(BoardButton(height: 22, inset: 7))
                    .help("确认为全段共用")
                } else {
                    Button("完成") {
                        editingSizeIDs.remove(item.id)
                    }
                    .buttonStyle(BoardButton(height: 22, inset: 7))
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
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
