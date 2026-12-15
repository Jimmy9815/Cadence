import SwiftUI
import Carbon.HIToolbox

@main
enum EntryPoint {
    @MainActor static func main() {
        let args = CommandLine.arguments.dropFirst()
        if args.first == "cli" {
            OrderCLI.run(Array(args.dropFirst()))
        } else {
            CadenceApp.main()
        }
    }
}

struct CadenceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ViewState private var store: Store

    init() {
        let model = Store()
        _store = State(initialValue: model)
        Task { await model.watchChanges() }
        HotKey.shared.configure(model)
        NSApp?.appearance = model.preferences.appearance.nsAppearance
    }

    var body: some Scene {
        @Bindable var preferences = store.preferences
        Window("Cadence", id: "board") {
            BoardView(store: store)
                .background(BoardWindowGuard(store: store))
                .preferredColorScheme(preferences.appearance.colorScheme)
                .onAppear {
                    appDelegate.store = store
                    NSApp?.appearance = preferences.appearance.nsAppearance
                }
                .onReceive(DistributedNotificationCenter.default().publisher(for: OrderCLI.didCommit)) { _ in
                    store.refreshIfChanged()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    store.refreshIfChanged()
                }
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .frame(minWidth: 1015, minHeight: 540)
        }
        .onChange(of: preferences.appearance) { NSApp?.appearance = preferences.appearance.nsAppearance }
        .onChange(of: preferences.globalHotkeyEnabled) { HotKey.shared.configure(store) }
        .onChange(of: preferences.notificationsEnabled) { store.remind() }
        .onChange(of: preferences.reminderLeadDays) { store.remind() }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1385, height: 760)

        MenuBarExtra("Cadence", systemImage: "rectangle.split.3x1", isInserted: $preferences.showMenuBarExtra) {
            MenuContent(store: store)
                .preferredColorScheme(preferences.appearance.colorScheme)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: Store?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        store?.unsavedDraftGuard?() == false ? .terminateCancel : .terminateNow
    }
}

struct BoardWindowGuard: NSViewRepresentable {
    let store: Store

    func makeNSView(context: Context) -> GuardView {
        let view = GuardView()
        view.proxy.store = store
        return view
    }

    func updateNSView(_ nsView: GuardView, context: Context) {
        nsView.install()
    }

    // Preserve SwiftUI's window delegate and forward its other callbacks.
    final class GuardView: NSView {
        let proxy = WindowDelegate()

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let window, window.delegate === proxy { window.delegate = proxy.previous }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            install()
        }

        func install() {
            guard let window, window.delegate !== proxy else { return }
            proxy.previous = window.delegate
            window.delegate = proxy
        }
    }

    final class WindowDelegate: NSObject, NSWindowDelegate {
        weak var store: Store?
        nonisolated(unsafe) weak var previous: (any NSWindowDelegate)?

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard previous?.windowShouldClose?(sender) != false else { return false }
            return store?.unsavedDraftGuard?() != false
        }

        nonisolated override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || previous?.responds(to: selector) == true
        }

        nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
            previous
        }
    }
}

@MainActor
private final class HotKey {
    static let shared = HotKey()
    private var key: EventHotKeyRef?
    private var panel: NSPanel?
    private weak var store: Store?

    private var handlerInstalled = false

    func configure(_ store: Store) {
        self.store = store
        if !store.preferences.globalHotkeyEnabled {
            if let key, UnregisterEventHotKey(key) == noErr { self.key = nil }
            store.hotkeyAvailable = false
            return
        }
        let target = GetApplicationEventTarget()
        if !handlerInstalled { handlerInstalled = installHandler() }
        guard handlerInstalled else { return }
        store.hotkeyAvailable = key != nil || RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(cmdKey | shiftKey | optionKey),
            EventHotKeyID(signature: 0x4F424F44, id: 1), target, 0, &key) == noErr
    }

    private func installHandler() -> Bool {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let target = GetApplicationEventTarget()
        let status = InstallEventHandler(target, { _, event, _ in
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size,
                                    nil, &id) == noErr, id.signature == 0x4F424F44 else {
                return OSStatus(eventNotHandledErr)
            }
            Task { @MainActor in HotKey.shared.show() }
            return noErr
        }, 1, &type, nil, nil)
        return status == noErr
    }

    func show() {
        guard let store, store.preferences.globalHotkeyEnabled else { return }
        if panel == nil {
            let window = CapturePanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 155),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "快速新建订单"
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.collectionBehavior = .moveToActiveSpace
            window.contentView = NSHostingView(rootView: Capture(store: store, panel: window).padding(20).frame(width: 380))
            window.center()
            panel = window
        }
        NSApp.activate()
        panel?.makeKeyAndOrderFront(nil)
    }
}

// A floating quick-entry window stays open when switching to another app.
// Only clicks back into the main board should attempt to dismiss it.
private final class CapturePanel: NSPanel {
    var requestClose: (() -> Void)?
    private var monitor: Any?

    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        watchBoardClicks()
    }

    private func watchBoardClicks() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, isVisible, attachedSheet == nil,
                  let target = event.window, target !== self, target.canBecomeMain,
                  !(target is NSPanel) else { return event }
            requestClose?()
            return nil
        }
    }

    override func orderOut(_ sender: Any?) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        super.orderOut(sender)
    }

    override func performClose(_ sender: Any?) { requestClose?() }
    override func cancelOperation(_ sender: Any?) { requestClose?() }
}

private struct Capture: View {
    let store: Store
    weak var panel: CapturePanel?
    @ViewState private var confirming = false
    @ViewState private var title = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let stage = store.stages.first {
                Text("\(store.data.boards.first { $0.id == store.selected }?.name ?? "")  ›  \(stage.name)")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("快速新建订单", text: $title).dialogField().focused($focused).onSubmit(add)
                    Button(action: add) { Image(systemName: "plus") }
                        .buttonStyle(BoardButton(primary: true, height: 31))
                        .disabled(title.trimmed.isEmpty || TextLimit.order.exceeds(title))
                }
                LimitWarning(limit: .order, text: title)
            }
            if let error = store.error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .preferredColorScheme(store.preferences.appearance.colorScheme)
        .onAppear {
            focused = true
            panel?.requestClose = requestClose
        }
        .onExitCommand {
            if panel == nil { NSApp.keyWindow?.orderOut(nil) }
            else { requestClose() }
        }
        .alert("要保存这笔订单吗？", isPresented: $confirming) {
            if !TextLimit.order.exceeds(title) {
                Button("保存", action: add).keyboardShortcut(.defaultAction)
            }
            Button("不保存", role: .destructive, action: finish)
            Button("继续编辑", role: .cancel) { focused = true }
        }
    }

    private func requestClose() {
        guard let panel else { return }
        if title.trimmed.isEmpty { finish() }
        else {
            panel.makeKey()
            confirming = true
        }
    }

    private func finish() {
        title = ""
        panel?.orderOut(nil)
    }

    func add() {
        guard let stage = store.stages.first, !title.trimmed.isEmpty, !TextLimit.order.exceeds(title) else { return }
        if store.change({ try $0.save(Card(boardID: stage.boardID, stageID: stage.id, title: title.trimmed)) }) {
            finish()
        }
    }
}

private struct MenuContent: View {
    let store: Store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Cadence").font(.headline)
                Spacer()
                if store.preferences.globalHotkeyEnabled {
                    Text(store.hotkeyAvailable ? "⌥⇧⌘N" : "快捷键不可用").foregroundStyle(.secondary)
                }
            }
            Capture(store: store)
            Divider()
            Text("交期提醒 · 全部看板").font(.subheadline.bold())
            TimelineView(.periodic(from: .now, by: 60)) { _ in
                let cards = store.menuBarUpcoming
                if cards.isEmpty { Text("暂无逾期或\(store.preferences.menuBarUpcomingDays) 天内到期的订单").foregroundStyle(.secondary) }
                else {
                    ScrollView {
                        ForEach(cards) { card in
                            HStack {
                                Text(card.title).lineLimit(1)
                                Spacer()
                                if let date = card.due { DueBadge(date: date) }
                            }
                        }
                    }.frame(height: min(210, CGFloat(cards.count) * 32))
                }
            }
            Divider()
            HStack {
                Button("打开主窗口") { NSApp.activate(); openWindow(id: "board") }
                    .buttonStyle(BoardButton(height: 28))
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
                    .buttonStyle(BoardButton(height: 28))
            }
        }.padding(18).frame(width: 335)
    }
}

// Select the property wrapper explicitly on CLT SDKs that also declare a State macro.
typealias ViewState<Value> = SwiftUI.State<Value>
