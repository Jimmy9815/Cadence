import SwiftUI

private enum SettingsPage: String, CaseIterable {
    case general = "通用"
    case boards = "看板与归档"
    case notifications = "通知与提醒"

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .boards: "rectangle.3.group"
        case .notifications: "bell"
        }
    }

    var detail: String {
        switch self {
        case .general: "选择外观、启动视图和与 macOS 的集成方式。"
        case .boards: "设置各看板的归档周期，查看订单数量并管理阶段。"
        case .notifications: "设置交期通知时间和菜单栏中显示的订单范围。"
        }
    }
}

struct SettingsView: View {
    let store: Store
    let openArchive: (Board) -> Void
    let editStage: (String, Stage?) -> Void

    @ViewState private var page = SettingsPage.general
    @ViewState private var boardID = ""
    @ViewState private var login = LaunchAtLogin.enabled
    @ViewState private var loginError: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 0) {
            Text("设置").font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading).padding(.horizontal, 20)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 5) {
                    ForEach(SettingsPage.allCases, id: \.self) { item in
                        SidebarItemRow(title: item.rawValue, subtitle: nil, icon: item.icon,
                                       selected: item == page) { page = item }
                    }
                    Spacer()
                    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                    Text("版本 \(version ?? "1.0")").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).padding(.vertical, 18).frame(width: 184)
                .background(Color.primary.opacity(0.025))
                Color.primary.opacity(0.1).frame(width: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(page.rawValue).font(.title.bold())
                            Text(page.detail).foregroundStyle(.secondary)
                        }
                        switch page {
                        case .general: general
                        case .boards: boards
                        case .notifications: notifications
                        }
                    }
                    .frame(maxWidth: 660, alignment: .leading)
                    .padding(28).frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(page)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: phase) { if phase == .active { login = LaunchAtLogin.enabled } }
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 12, content: content)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.1)))
        }
    }

    private func row<Control: View>(_ title: String, _ detail: String? = nil,
                                    @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).lineLimit(2)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            control().labelsHidden().fixedSize().accessibilityLabel(title)
        }.frame(minHeight: 28)
    }

    private var general: some View {
        @Bindable var preferences = store.preferences
        let status = !preferences.globalHotkeyEnabled ? "已关闭" :
            (store.hotkeyAvailable ? "已启用" : "快捷键已被其他应用占用")
        return Group {
            card("外观与启动") {
                Text("外观模式")
                HStack(spacing: 10) {
                    ForEach(AppAppearance.allCases, id: \.self) { mode in
                        let selected = preferences.appearance == mode
                        Button {
                            preferences.appearance = mode
                        } label: {
                            HStack {
                                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                                Text(mode.title)
                            }
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color.accentColor.opacity(selected ? 0.09 : 0))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(
                                selected ? Color.accentColor : Color.primary.opacity(0.14),
                                lineWidth: selected ? 1.5 : 1))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Divider()
                row("启动默认视图") {
                    Picker("启动默认视图", selection: $preferences.defaultSection) {
                        ForEach(AppSection.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.frame(width: 140)
                }
            }
            card("系统集成") {
                row("全局快捷新建  ⌥⇧⌘N", status) {
                    Toggle("全局快捷新建", isOn: $preferences.globalHotkeyEnabled)
                }
                Divider()
                row("顶部菜单栏图标") {
                    Toggle("顶部菜单栏图标", isOn: $preferences.showMenuBarExtra)
                }
                Divider()
                row("开机自动启动", "登录 Mac 时自动打开业务看板") {
                    Toggle("开机自动启动", isOn: Binding(get: { login }, set: {
                        loginError = LaunchAtLogin.setEnabled($0)
                        login = LaunchAtLogin.enabled
                    }))
                }
                if let loginError { Text(loginError).font(.callout).foregroundStyle(.red) }
            }
        }.toggleStyle(.switch)
    }

    @ViewBuilder private var boards: some View {
        let all = store.data.boards
        if let current = all.first(where: { $0.id == boardID }) ?? all.first(where: { $0.id == store.selected }) ?? all.first {
            card("自动归档规则") {
                ForEach(all) { board in
                    if board.id != all.first?.id { Divider() }
                    row(board.name, "完成 \(board.archiveDays) 天后自动归档") {
                        Picker("归档周期", selection: Binding(get: { board.archiveDays }, set: { days in
                            store.change { try $0.setArchiveDays(days, boardID: board.id) }
                        })) {
                            ForEach(Board.archivePeriods, id: \.self) { Text("\($0) 天").tag($0) }
                        }.frame(width: 100)
                    }
                }
            }
            card("归档库统计") {
                ForEach(all) { board in
                    if board.id != all.first?.id { Divider() }
                    let active = store.activeCardCount(for: board.id)
                    let archived = store.data.cards.filter { $0.boardID == board.id && $0.archived }.count
                    row(board.name, "进行中 \(active) 单 · 已归档 \(archived) 单") {
                        Button("打开归档库") { openArchive(board) }
                    }
                }
            }
            stageManager(current)
        } else {
            Text("暂无看板").foregroundStyle(.secondary)
        }
    }

    private func stageManager(_ board: Board) -> some View {
        let stages = store.data.stages.filter { $0.boardID == board.id }
        return card("阶段管理") {
            HStack {
                Picker("看板", selection: Binding(get: { board.id }, set: { boardID = $0 })) {
                    ForEach(store.data.boards) { Text($0.name).tag($0.id) }
                }.frame(maxWidth: 260)
                Spacer()
                Button("添加阶段", systemImage: "plus") { editStage(board.id, nil) }
            }
            ForEach(stages) { stage in
                Divider()
                let count = store.data.cards.filter { $0.stageID == stage.id }.count
                HStack {
                    Text(stage.name)
                    if stage.done { Image(systemName: "checkmark.circle").help("完成阶段") }
                    Spacer()
                    Text("\(count) 单").foregroundStyle(.secondary).help("包含归档订单")
                    Button("重命名") { editStage(board.id, stage) }
                    Button("删除", role: .destructive) { store.change { try $0.remove(stage) } }
                        .disabled(count > 0 || stages.count <= 1)
                        .help("只能删除无订单阶段，至少保留一个阶段")
                }
            }
        }
    }

    private var notifications: some View {
        @Bindable var preferences = store.preferences
        return Group {
            card("交期系统通知") {
                row("启用交期到期通知") {
                    Toggle("启用交期到期通知", isOn: $preferences.notificationsEnabled).toggleStyle(.switch)
                }
                Divider()
                row("系统通知权限", store.notificationStatus) {
                    Button("打开系统设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                Divider()
                row("提前提醒时间", "上午 09:00 发送通知") {
                    Picker("提前提醒时间", selection: $preferences.reminderLeadDays) {
                        ForEach(AppPreferences.leadOptions, id: \.self) { days in
                            Text(days == 0 ? "到期当天" : "提前 \(days) 天").tag(days)
                        }
                    }.frame(width: 140).disabled(!preferences.notificationsEnabled)
                }
            }
            card("菜单栏临期提醒") {
                row("临期显示范围", "同时显示已逾期的未完成订单") {
                    Picker("临期显示范围", selection: $preferences.menuBarUpcomingDays) {
                        ForEach(AppPreferences.upcomingOptions, id: \.self) { Text("\($0) 天内").tag($0) }
                    }.frame(width: 140)
                }
            }
        }.task(id: phase) { await store.refreshNotificationStatus() }
    }
}
