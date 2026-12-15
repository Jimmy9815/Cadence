import SwiftUI

enum SettingsPage: String, CaseIterable {
    case general = "通用"
    case ai = "AI 解析"
    case boards = "看板与归档"
    case notifications = "通知与提醒"

    var icon: String {
        switch self {
        case .ai: "sparkles"
        case .general: "gearshape"
        case .boards: "rectangle.3.group"
        case .notifications: "bell"
        }
    }

    var detail: String {
        switch self {
        case .ai: "配置 DeepSeek API 与订单智能结构化解析。"
        case .general: "管理外观模式、默认启动视图与系统集成。"
        case .boards: "统一配置各看板自动归档规则、归档库与阶段。"
        case .notifications: "配置交期系统通知时间与菜单栏临期范围。"
        }
    }
}

struct SettingsView: View {
    init(store: Store, boardID: String = "", page: SettingsPage = .general,
         openArchive: @escaping (Board) -> Void, editStage: @escaping (String, Stage?) -> Void) {
        self.store = store
        self.openArchive = openArchive
        self.editStage = editStage
        _boardID = ViewState(initialValue: boardID)
        _page = ViewState(initialValue: page)
    }

    let store: Store
    let openArchive: (Board) -> Void
    let editStage: (String, Stage?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var phase
    @ViewState private var page = SettingsPage.general
    @ViewState private var boardID = ""
    @ViewState private var login = LaunchAtLogin.enabled
    @ViewState private var loginError: String?

    private var hairline: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)
    }

    private var navBackground: Color {
        colorScheme == .dark ? Color.white.opacity(0.015) : Color.black.opacity(0.015)
    }

    private var cardFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.038) : Color.white.opacity(0.78)
    }

    private var cardStroke: Color {
        colorScheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.075)
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(SettingsPage.allCases, id: \.self) { item in
                    SidebarItemRow(
                        title: item.rawValue,
                        subtitle: nil,
                        icon: item.icon,
                        selected: item == page
                    ) {
                        page = item
                    }
                }
                Spacer()
                Text("Cadence \(appVersion)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 14)
            .frame(width: 184, alignment: .leading)
            .background(navBackground)

            hairline.frame(width: 1)

            BoardScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(page.rawValue)
                            .font(.system(size: 20, weight: .semibold))
                        Text(page.detail)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }

                    switch page {
                    case .ai: ai
                    case .general: general
                    case .boards: boards
                    case .notifications: notifications
                    }
                }
                .frame(maxWidth: 660, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(page)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: phase) {
            if phase == .active {
                login = LaunchAtLogin.enabled
            }
        }
    }

    // MARK: - Section Primitives

    private func card<Content: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 0, content: content)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(cardFill)
                        .shadow(color: colorScheme == .light ? Color.black.opacity(0.03) : .clear, radius: 3, y: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(cardStroke, lineWidth: 1)
                )
        }
    }

    private var rowDivider: some View {
        hairline.frame(height: 1).padding(.vertical, 12)
    }

    private func settingRow<Control: View>(
        _ title: String,
        subtitle: String? = nil,
        statusDot: Color? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                if let subtitle {
                    HStack(spacing: 5) {
                        if let statusDot {
                            Circle()
                                .fill(statusDot)
                                .frame(width: 6, height: 6)
                        }
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 12)
            control()
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(title)
        }
        .frame(minHeight: 28)
    }

    private func dropdownButton(title: String, width: CGFloat = 120) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            DisclosureMark()
        }
        .padding(.horizontal, 10)
        .frame(width: width, height: 28)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(hairline, lineWidth: 0.75)
        )
    }

    private let apiControlWidth: CGFloat = 285
    @ViewState private var revealKey = false
    @ViewState private var customKey = ""
    @ViewState private var keyStatus = ""
    @ViewState private var configured = false
    @ViewState private var testing = false
    @ViewState private var feedback = ""

    private func refreshKey() {
        let key = DeepSeekKey.resolve()
        configured = key.source != .none
        keyStatus = switch key.source {
        case .keychain: "已使用自定义 Key · \(key.maskedKey)"
        case .localFile: "已复用本机配置 (~/.config/codexquota/deepseek.json) · \(key.maskedKey)"
        case .environment: "已使用环境变量 DEEPSEEK_API_KEY · \(key.maskedKey)"
        case .none: "未配置 API Key"
        }
    }

    static func keyMessage(feedback: String, pending: String) -> String {
        if !feedback.isEmpty { return feedback }
        return pending.isEmpty ? "" : "请先保存 Key"
    }

    private var pendingKey: Binding<String> {
        Binding(get: { customKey }, set: {
            customKey = $0
            feedback = ""
        })
    }

    private func updateKey(_ value: String) {
        do {
            try DeepSeekKey.save(value)
            customKey = ""
            revealKey = false
            feedback = value.isEmpty ? "已清除自定义 Key" : "Key 已保存"
            refreshKey()
        } catch { feedback = error.localizedDescription }
    }

    private var ai: some View {
        @Bindable var preferences = store.preferences
        return Group {
            card("智能导入") {
                settingRow("导入订单时默认使用 AI 解析", subtitle: "关闭或无 Key 时使用本地列映射。") {
                    Toggle("导入订单时默认使用 AI 解析", isOn: $preferences.aiImportEnabled).toggleStyle(BoardSwitch())
                }
            }
            card("DeepSeek API", subtitle: "AI 解析会将订单内容、整理指令及客户和品牌名录发送至下方服务。") {
                settingRow("API Key", subtitle: keyStatus, statusDot: configured ? .green : .orange) {
                    VStack(alignment: .trailing, spacing: 8) {
                        HStack {
                            if revealKey {
                                TextField("输入新 Key", text: pendingKey)
                            } else {
                                SecureField("输入新 Key", text: pendingKey)
                            }
                            Button { revealKey.toggle() } label: {
                                Image(systemName: revealKey ? "eye.slash" : "eye").frame(width: 22, height: 24)
                            }
                            .buttonStyle(.plain)
                            .help(revealKey ? "隐藏待保存的 Key" : "显示待保存的 Key")
                            .accessibilityLabel(revealKey ? "隐藏待保存的 Key" : "显示待保存的 Key")
                        }
                        HStack {
                            Button("保存 Key") { updateKey(customKey) }.disabled(customKey.trimmed.isEmpty)
                            Button("清除自定义 Key") { updateKey("") }
                        }
                    }
                    .frame(width: apiControlWidth)
                }
                rowDivider
                settingRow("Base URL") {
                    TextField(DeepSeekService.defaultURL, text: $preferences.deepSeekBaseURL).frame(width: apiControlWidth)
                }
                rowDivider
                settingRow("模型") {
                    HStack {
                        TextField(DeepSeekService.defaultModel, text: $preferences.deepSeekModel)
                        BoardDropdown(width: 196, alignment: .trailing) {
                            dropdownButton(title: "切换", width: 72)
                        } content: { close in
                            ForEach([DeepSeekService.defaultModel, "deepseek-reasoner"], id: \.self) { model in
                                PanelRow(title: model, selected: preferences.deepSeekModel == model) {
                                    preferences.deepSeekModel = model
                                    close()
                                }
                            }
                        }
                    }.frame(width: apiControlWidth)
                }
                rowDivider
                HStack {
                    Button(testing ? "测试中…" : "测试连接") {
                        refreshKey()
                        let service = preferences.deepSeekService(key: .resolve())
                        testing = true
                        feedback = ""
                        Task {
                            defer { testing = false }
                            do {
                                try await service.testConnection()
                                feedback = "连接成功"
                            } catch { feedback = "连接失败 · " + error.localizedDescription }
                        }
                    }
                    .disabled(!customKey.isEmpty)
                    Text(Self.keyMessage(feedback: feedback, pending: customKey)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(testing)
            .onAppear { refreshKey() }
            .onDisappear { revealKey = false }
            .onChange(of: preferences.deepSeekBaseURL) { feedback = "" }
            .onChange(of: preferences.deepSeekModel) { feedback = "" }
        }
    }

    // MARK: - 1. 通用

    private var general: some View {
        @Bindable var preferences = store.preferences
        let hotkeyDot: Color = !preferences.globalHotkeyEnabled
            ? .secondary.opacity(0.6)
            : (store.hotkeyAvailable ? .green : .orange)
        let hotkeyStatus = !preferences.globalHotkeyEnabled
            ? "已关闭"
            : (store.hotkeyAvailable ? "已启用，任意界面按下即可快速新建订单" : "快捷键已被其他应用占用")

        return Group {
            card("外观模式") {
                VStack(spacing: 8) {
                    ForEach(AppAppearance.allCases, id: \.self) { mode in
                        AppearanceOptionCard(
                            mode: mode,
                            selected: preferences.appearance == mode
                        ) {
                            preferences.appearance = mode
                        }
                    }
                }
            }

            card("启动与系统集成") {
                settingRow("启动默认视图", subtitle: "打开 Cadence 时默认进入的工作区") {
                    BoardDropdown(width: 144, alignment: .trailing) {
                        dropdownButton(title: preferences.defaultSection.title)
                    } content: { close in
                        ForEach(AppPreferences.startupSections, id: \.self) { section in
                            PanelRow(title: section.title, selected: preferences.defaultSection == section) {
                                preferences.defaultSection = section
                                close()
                            }
                        }
                    }
                }

                rowDivider

                settingRow("全局快捷新建  ⌥⇧⌘N", subtitle: hotkeyStatus, statusDot: hotkeyDot) {
                    Toggle("全局快捷新建", isOn: $preferences.globalHotkeyEnabled)
                        .toggleStyle(BoardSwitch())
                }

                rowDivider

                settingRow("顶部菜单栏图标", subtitle: "在屏幕右上角菜单栏快速查看临期订单与新建") {
                    Toggle("顶部菜单栏图标", isOn: $preferences.showMenuBarExtra)
                        .toggleStyle(BoardSwitch())
                }

                rowDivider

                settingRow("开机自动启动", subtitle: "登录 macOS 时自动打开 Cadence") {
                    Toggle("开机自动启动", isOn: Binding(
                        get: { login },
                        set: { value in
                            loginError = LaunchAtLogin.setEnabled(value)
                            login = LaunchAtLogin.enabled
                        }
                    ))
                    .toggleStyle(BoardSwitch())
                }

                if let loginError {
                    Text(loginError)
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .padding(.top, 8)
                }
            }
        }
    }

    // MARK: - 2. 看板与归档

    @ViewBuilder
    private var boards: some View {
        let all = store.data.boards
        if let current = all.first(where: { $0.id == boardID })
            ?? all.first(where: { $0.id == store.selected })
            ?? all.first
        {
            stageManager(current)
            card("自动归档与归档库", subtitle: "订单进入完成阶段超过指定天数后自动归档") {
                ForEach(all) { board in
                    if board.id != all.first?.id { rowDivider }
                    let active = store.activeCardCount(for: board.id)
                    let archived = store.data.cards.filter { $0.boardID == board.id && $0.archived }.count
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(board.name)
                                .font(.system(size: 13, weight: .medium))
                            Text("进行中 \(active) 单 · 已归档 \(archived) 单")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        BoardDropdown(width: 144, alignment: .trailing) {
                            dropdownButton(title: "\(board.archiveDays) 天后")
                        } content: { close in
                            ForEach(Board.archivePeriods, id: \.self) { days in
                                PanelRow(title: "\(days) 天后", selected: board.archiveDays == days) {
                                    store.change { try $0.setArchiveDays(days, boardID: board.id) }
                                    close()
                                }
                            }
                        }
                        Button("归档库") { openArchive(board) }
                            .buttonStyle(BoardButton(height: 28))
                    }
                    .frame(minHeight: 32)
                }
            }

        } else {
            Text("暂无看板")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }

    private func stageManager(_ board: Board) -> some View {
        let stages = store.data.stages.filter { $0.boardID == board.id }
        return card("阶段管理", subtitle: "按看板添加、重命名或清理无订单的空闲阶段") {
            HStack(spacing: 10) {
                BoardDropdown(width: 180) {
                    dropdownButton(title: board.name, width: 156)
                } content: { close in
                    ForEach(store.data.boards) { item in
                        PanelRow(title: item.name, selected: item.id == board.id) {
                            boardID = item.id
                            close()
                        }
                    }
                }
                Spacer()
                Button("添加阶段", systemImage: "plus") { editStage(board.id, nil) }
                    .buttonStyle(BoardButton(primary: true, height: 28))
            }

            ForEach(Array(stages.enumerated()), id: \.element.id) { index, stage in
                rowDivider
                let count = store.data.cards.filter { $0.stageID == stage.id }.count
                HStack(spacing: 8) {
                    Circle()
                        .fill(stage.tint(at: index))
                        .frame(width: 7, height: 7)
                    Text(stage.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    if stage.done {
                        Text("完成阶段")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.12), in: Capsule())
                    }
                    Spacer(minLength: 8)
                    Text("\(count) 单")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help("包含归档订单")
                    Button("重命名") { editStage(board.id, stage) }
                        .buttonStyle(BoardButton(height: 26))
                    let protected = store.isOnlyDoneStage(stage)
                    Button("删除") { store.delete(stage) }
                        .buttonStyle(SettingsDestructiveButton())
                        .disabled(protected || count > 0 || stages.count <= 1)
                        .help(protected ? "请至少保留一个完成阶段。" : "只能删除无订单阶段，至少保留一个阶段")
                }
                .frame(minHeight: 28)
            }
        }
    }

    // MARK: - 3. 通知与提醒

    private var notifications: some View {
        @Bindable var preferences = store.preferences
        let permissionDot: Color = switch store.notificationStatus {
        case "已开启": .green
        case "未授权": .orange
        default: .secondary.opacity(0.6)
        }
        let leadTitle = preferences.reminderLeadDays == 0 ? "到期当天" : "提前 \(preferences.reminderLeadDays) 天"

        return Group {
            card("交期系统通知") {
                settingRow("启用交期到期通知", subtitle: "在设定日期上午 09:00 推送系统通知") {
                    Toggle("启用交期到期通知", isOn: $preferences.notificationsEnabled)
                        .toggleStyle(BoardSwitch())
                }

                rowDivider

                settingRow("系统通知权限", subtitle: store.notificationStatus, statusDot: permissionDot) {
                    Button("打开系统设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(BoardButton(height: 28))
                }

                rowDivider

                settingRow("提前提醒时间", subtitle: "提前提醒已过时将自动回退至到期当天 09:00") {
                    BoardDropdown(width: 144, alignment: .trailing) {
                        dropdownButton(title: leadTitle)
                    } content: { close in
                        ForEach(AppPreferences.leadOptions, id: \.self) { days in
                            let label = days == 0 ? "到期当天" : "提前 \(days) 天"
                            PanelRow(title: label, selected: preferences.reminderLeadDays == days) {
                                preferences.reminderLeadDays = days
                                close()
                            }
                        }
                    }
                    .disabled(!preferences.notificationsEnabled)
                    .opacity(preferences.notificationsEnabled ? 1 : 0.45)
                }
            }

            card("菜单栏临期提醒") {
                settingRow("临期显示范围", subtitle: "菜单栏列表将同时展示已逾期的未完成订单") {
                    BoardDropdown(width: 144, alignment: .trailing) {
                        dropdownButton(title: "\(preferences.menuBarUpcomingDays) 天内")
                    } content: { close in
                        ForEach(AppPreferences.upcomingOptions, id: \.self) { days in
                            PanelRow(title: "\(days) 天内", selected: preferences.menuBarUpcomingDays == days) {
                                preferences.menuBarUpcomingDays = days
                                close()
                            }
                        }
                    }
                }
            }
        }
        .task(id: phase) {
            await store.refreshNotificationStatus()
        }
    }
}

private struct AppearanceOptionCard: View {
    let mode: AppAppearance
    let selected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovering = false

    private var fill: Color {
        if selected {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.13 : 0.08)
        }
        if hovering {
            return colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.03)
        }
        return colorScheme == .dark ? Color.white.opacity(0.02) : Color.black.opacity(0.015)
    }

    private var stroke: Color {
        if selected {
            return Color.accentColor.opacity(0.8)
        }
        return colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 11) {
                ZStack {
                    Circle()
                        .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.45), lineWidth: 1.5)
                        .frame(width: 15, height: 15)
                    if selected {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 7, height: 7)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(mode.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Image(systemName: mode.icon)
                    .font(.system(size: 14))
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(stroke, lineWidth: selected ? 1.5 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SettingsDestructiveButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .foregroundStyle(enabled ? (hovering ? Color.red : Color.secondary) : Color.secondary)
            .background(
                (hovering && enabled ? Color.red.opacity(0.12) : Color.secondary.opacity(0.08)),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.38)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}
