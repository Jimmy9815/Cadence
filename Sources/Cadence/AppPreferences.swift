import SwiftUI
import ServiceManagement

enum AppAppearance: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色模式"
        case .dark: "深色模式"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    var summary: String {
        switch self {
        case .system: "自动适配 macOS 外观"
        case .light: "始终使用浅色界面"
        case .dark: "始终使用深色界面"
        }
    }

    var icon: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

@MainActor @Observable
final class AppPreferences {
    static let leadOptions = [0, 1, 3, 7]
    static let upcomingOptions = [3, 7, 14]
    private let defaults: UserDefaults

    var aiImportEnabled: Bool { didSet { defaults.set(aiImportEnabled, forKey: "aiImportEnabled") } }
    var deepSeekBaseURL: String { didSet { defaults.set(deepSeekBaseURL, forKey: "deepSeekBaseURL") } }
    var deepSeekModel: String { didSet { defaults.set(deepSeekModel, forKey: "deepSeekModel") } }

    func deepSeekService(key: DeepSeekKey) -> DeepSeekService {
        DeepSeekService(apiKey: key.value, baseURL: deepSeekBaseURL, model: deepSeekModel)
    }

    var appearance: AppAppearance { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    static let startupSections: [AppSection] = AppSection.allCases
    private var startup: AppSection
    var defaultSection: AppSection {
        get { startup }
        set {
            startup = Self.startupSections.contains(newValue) ? newValue : .boards
            defaults.set(startup.rawValue, forKey: "defaultSection")
        }
    }
    var globalHotkeyEnabled: Bool { didSet { defaults.set(globalHotkeyEnabled, forKey: "globalHotkeyEnabled") } }
    var showMenuBarExtra: Bool { didSet { defaults.set(showMenuBarExtra, forKey: "showMenuBarExtra") } }
    var notificationsEnabled: Bool { didSet { defaults.set(notificationsEnabled, forKey: "notificationsEnabled") } }

    private var lead: Int
    var reminderLeadDays: Int {
        get { lead }
        set {
            lead = Self.leadOptions.contains(newValue) ? newValue : 0
            defaults.set(lead, forKey: "reminderLeadDays")
        }
    }
    private var range: Int
    var menuBarUpcomingDays: Int {
        get { range }
        set {
            range = Self.upcomingOptions.contains(newValue) ? newValue : 7
            defaults.set(range, forKey: "menuBarUpcomingDays")
        }
    }

    convenience init() {
        self.init(defaults: .standard, legacySuite: "com.jimmylau.OrderBoard")
    }

    init(defaults: UserDefaults, legacySuite: String? = nil) {
        let marker = "didMigrateLegacyPreferences"
        if let legacySuite, !defaults.bool(forKey: marker) {
            let keys: Set<String> = [
                "aiImportEnabled", "deepSeekBaseURL", "deepSeekModel", "appearance",
                "defaultSection", "globalHotkeyEnabled", "showMenuBarExtra",
                "notificationsEnabled", "reminderLeadDays", "menuBarUpcomingDays", "sidebarVisible"
            ]
            let legacy = defaults.persistentDomain(forName: legacySuite) ?? [:]
            for (key, value) in legacy where defaults.object(forKey: key) == nil {
                if keys.contains(key) || (key.hasPrefix("stage.") && key.hasSuffix(".sort")) {
                    defaults.set(value, forKey: key)
                }
            }
            defaults.set(true, forKey: marker)
        }
        self.defaults = defaults
        aiImportEnabled = defaults.object(forKey: "aiImportEnabled") as? Bool ?? true
        deepSeekBaseURL = defaults.string(forKey: "deepSeekBaseURL") ?? DeepSeekService.defaultURL
        deepSeekModel = defaults.string(forKey: "deepSeekModel") ?? DeepSeekService.defaultModel
        appearance = AppAppearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        let saved = defaults.string(forKey: "defaultSection")
        startup = Self.startupSections.first { $0.rawValue == saved } ?? .boards
        globalHotkeyEnabled = defaults.object(forKey: "globalHotkeyEnabled") as? Bool ?? true
        showMenuBarExtra = defaults.object(forKey: "showMenuBarExtra") as? Bool ?? true
        notificationsEnabled = defaults.object(forKey: "notificationsEnabled") as? Bool ?? true
        let days = defaults.integer(forKey: "reminderLeadDays")
        lead = Self.leadOptions.contains(days) ? days : 0
        let upcoming = defaults.integer(forKey: "menuBarUpcomingDays")
        range = Self.upcomingOptions.contains(upcoming) ? upcoming : 7
    }
}

struct ReminderSchedule: Sendable {
    let date: Date
    let title: String

    static func plan(for due: Date, leadDays: Int, now: Date = .now,
                     calendar: Calendar = .current) -> Self? {
        guard let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: due),
              morning > now else { return nil }
        if leadDays > 0, let earlier = calendar.date(byAdding: .day, value: -leadDays, to: morning),
           earlier > now {
            return Self(date: earlier, title: "订单还有 \(leadDays) 天到期")
        }
        return Self(date: morning, title: "订单今日到期")
    }
}

@MainActor
enum LaunchAtLogin {
    static var isApp: Bool { Bundle.main.bundleURL.pathExtension == "app" }
    static var enabled: Bool { isApp && SMAppService.mainApp.status == .enabled }

    static func setEnabled(_ value: Bool) -> String? {
        guard isApp else { return "请从安装的 Cadence.app 中设置开机启动。" }
        do {
            let service = SMAppService.mainApp
            if value {
                if service.status != .requiresApproval { try service.register() }
                guard enabled else { return "请在系统设置的“登录项”中允许 Cadence 自动启动。" }
            } else {
                try service.unregister()
            }
            return nil
        } catch {
            return "无法更改开机启动设置：\(error.localizedDescription)"
        }
    }
}
