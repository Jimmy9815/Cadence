import SwiftUI

private struct Presentation {
    let id: UUID
    let anchor: Anchor<CGRect>
    let alignment: HorizontalAlignment
    let panel: AnyView
    let close: () -> Void
}

private enum PanelKey: PreferenceKey {
    static var defaultValue: Presentation? { nil }
    static func reduce(value: inout Presentation?, nextValue: () -> Presentation?) {
        value = nextValue() ?? value
    }
}

private struct ContextMenuPresentation {
    let id = UUID()
    let owner: UUID
    let globalPoint: CGPoint
    let panel: AnyView
}

@Observable
@MainActor
private final class ContextMenuHost {
    var presentation: ContextMenuPresentation?
    var dropdownDismissCount = 0

    func show(owner: UUID, at globalPoint: CGPoint, panel: AnyView) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        dropdownDismissCount += 1
        presentation = ContextMenuPresentation(owner: owner, globalPoint: globalPoint, panel: panel)
    }

    func dismiss(owner: UUID? = nil) {
        if let owner, presentation?.owner != owner { return }
        presentation = nil
    }
}

private struct ContextMenuHostKey: EnvironmentKey {
    static let defaultValue: ContextMenuHost? = nil
}

private extension EnvironmentValues {
    var contextMenuHost: ContextMenuHost? {
        get { self[ContextMenuHostKey.self] }
        set { self[ContextMenuHostKey.self] = newValue }
    }
}

private struct DropdownPanel<Content: View>: View {
    let width: CGFloat?
    let close: () -> Void
    @ViewBuilder let content: (@escaping () -> Void) -> Content

    var body: some View {
        let rows = VStack(alignment: .leading, spacing: 3) { content(close) }
        ViewThatFits(in: .vertical) {
            rows.fixedSize(horizontal: false, vertical: true)
            ScrollView { rows }
        }
        .font(.system(size: 13)).controlSize(.regular)
        .padding(7).frame(width: width)
        .background {
            RoundedRectangle(cornerRadius: 13)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.14), radius: 15, y: 6)
                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
        }
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.1)))
        .onExitCommand(perform: close)
    }
}

private struct DropdownHostModifier<Scope: Equatable>: ViewModifier {
    let scope: Scope
    @ViewState private var contextHost = ContextMenuHost()

    func body(content: Content) -> some View {
        content
            .environment(\.contextMenuHost, contextHost)
            .onChange(of: scope) {
                contextHost.dismiss()
                contextHost.dropdownDismissCount += 1
            }
            .overlayPreferenceValue(PanelKey.self) { presentation in
                if let p = presentation {
                    GeometryReader { geometry in
                        let trigger = geometry[p.anchor]
                        let origin = geometry.frame(in: .global).origin
                        PanelPlacement(trigger: trigger, alignment: p.alignment) {
                            p.panel.background {
                                PanelMonitor(trigger: trigger.offsetBy(dx: origin.x, dy: origin.y), close: p.close)
                            }
                        }
                        .id(p.id)
                    }
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in p.close() }
                    .accessibilityAction(.escape, p.close)
                }
            }
            .overlay {
                if let menu = contextHost.presentation {
                    GeometryReader { geometry in
                        let origin = geometry.frame(in: .global).origin
                        let point = CGPoint(x: menu.globalPoint.x - origin.x, y: menu.globalPoint.y - origin.y)
                        PanelPlacement(trigger: CGRect(origin: point, size: .zero), alignment: .leading) {
                            menu.panel.background {
                                PanelMonitor(trigger: nil) { contextHost.dismiss(owner: menu.owner) }
                            }
                        }
                        .id(menu.id)
                    }
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                        contextHost.dismiss()
                    }
                    .accessibilityAction(.escape) { contextHost.dismiss() }
                }
            }
            .transformPreference(PanelKey.self) { $0 = nil }
    }
}

private struct RightClickCatcher: NSViewRepresentable {
    let onRightClick: (CGPoint, CGFloat) -> Void

    func makeNSView(context: Context) -> RightClickView {
        let view = RightClickView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ nsView: RightClickView, context: Context) {
        nsView.onRightClick = onRightClick
    }
}

private final class RightClickView: NSView {
    var onRightClick: ((CGPoint, CGFloat) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent else { return nil }
        let isContext = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        return isContext ? super.hitTest(point) : nil
    }

    override func rightMouseDown(with event: NSEvent) {
        trigger(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            trigger(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    private func trigger(with event: NSEvent) {
        guard let contentHeight = window?.contentView?.bounds.height else { return }
        onRightClick?(event.locationInWindow, contentHeight)
    }
}

private struct BoardContextMenuModifier<MenuContent: View>: ViewModifier {
    let width: CGFloat?
    @ViewBuilder let menuContent: (@escaping () -> Void) -> MenuContent
    @Environment(\.contextMenuHost) private var host
    @ViewState private var owner = UUID()

    func body(content: Content) -> some View {
        content.overlay {
            RightClickCatcher { locationInWindow, contentHeight in
                guard let host else { return }
                let globalPoint = CGPoint(x: locationInWindow.x, y: contentHeight - locationInWindow.y)
                let close = { host.dismiss(owner: owner) }
                let panel = DropdownPanel(width: width, close: close, content: menuContent)
                host.show(owner: owner, at: globalPoint, panel: AnyView(panel))
            }
        }
        .onDisappear { host?.dismiss(owner: owner) }
    }
}

struct PanelPlacement: Layout {
    let trigger: CGRect
    var alignment: HorizontalAlignment = .leading

    func placement(in size: CGSize, panel: CGSize) -> (below: Bool, proposal: ProposedViewSize) {
        let spaceBelow = max(0, size.height - 10 - (trigger.maxY + 6))
        let spaceAbove = max(0, trigger.minY - 16)
        if panel.height <= spaceBelow { return (true, .unspecified) }
        if panel.height <= spaceAbove { return (false, .unspecified) }
        let availableHeight = max(spaceBelow, spaceAbove)
        return (spaceBelow >= spaceAbove, ProposedViewSize(width: nil, height: max(80, availableHeight)))
    }

    func origin(in size: CGSize, panel: CGSize) -> CGPoint {
        let plan = placement(in: size, panel: panel)
        let placed = CGSize(width: panel.width, height: plan.proposal.height ?? panel.height)
        return origin(in: size, placed: placed, below: plan.below)
    }

    private func origin(in size: CGSize, placed: CGSize, below: Bool) -> CGPoint {
        let rawX = alignment == .trailing ? trigger.maxX - placed.width : trigger.minX
        return CGPoint(x: max(10, min(rawX, size.width - placed.width - 10)),
                       y: below ? trigger.maxY + 6 : trigger.minY - 6 - placed.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first else { return }
        let plan = placement(in: bounds.size, panel: view.sizeThatFits(.unspecified))
        let placed = view.sizeThatFits(plan.proposal)
        let point = origin(in: bounds.size, placed: placed, below: plan.below)
        view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: plan.proposal)
    }
}

extension View {
    func dropdownHost() -> some View {
        dropdownHost(dismissOn: false)
    }

    func dropdownHost<Scope: Equatable>(dismissOn scope: Scope) -> some View {
        modifier(DropdownHostModifier(scope: scope))
    }

    func boardContextMenu<Content: View>(width: CGFloat? = 184, @ViewBuilder content: @escaping (@escaping () -> Void) -> Content) -> some View {
        modifier(BoardContextMenuModifier(width: width, menuContent: content))
    }
}

struct BoardDropdown<Label: View, Content: View>: View {
    var width: CGFloat? = 224
    var alignment: HorizontalAlignment = .leading
    var onOpenChange: ((Bool) -> Void)? = nil
    @ViewBuilder var label: () -> Label
    @ViewBuilder var content: (@escaping () -> Void) -> Content
    @Environment(\.contextMenuHost) private var contextMenuHost
    @ViewState private var open = false
    @ViewState private var id = UUID()

    var body: some View {
        Button {
            NSApp.keyWindow?.makeFirstResponder(nil)
            contextMenuHost?.dismiss()
            open.toggle()
        } label: { label().contentShape(Rectangle()) }
            .buttonStyle(PanelButton(selected: open))
            .onChange(of: open) { _, isOpen in onOpenChange?(isOpen) }
            .onChange(of: contextMenuHost?.dropdownDismissCount ?? 0) { _, _ in
                if open { open = false }
            }
            .onDisappear {
                if open {
                    open = false
                    onOpenChange?(false)
                }
            }
            .anchorPreference(key: PanelKey.self, value: .bounds) { anchor in
                guard open else { return nil }
                let close = { open = false }
                let panel = DropdownPanel(width: width, close: close, content: content)
                return Presentation(id: id, anchor: anchor, alignment: alignment, panel: AnyView(panel), close: close)
            }
    }
}

struct PanelHitRegion {
    let panel: CGRect
    let trigger: CGRect?

    func shouldDismiss(at point: CGPoint, type: NSEvent.EventType, controlClick: Bool = false) -> Bool {
        if panel.contains(point) { return false }
        // Let the original button toggle itself on mouse-up.
        if type == .leftMouseDown, !controlClick, trigger?.contains(point) == true { return false }
        return true
    }
}

// Observe the panel's actual bounds without installing a hit-testing backdrop.
private struct PanelMonitor: View {
    let trigger: CGRect?
    let close: () -> Void

    var body: some View {
        GeometryReader { geometry in
            EventView(region: PanelHitRegion(panel: geometry.frame(in: .global), trigger: trigger), close: close)
        }
        .allowsHitTesting(false)
    }

    private struct EventView: NSViewRepresentable {
        let region: PanelHitRegion
        let close: () -> Void

        func makeNSView(context: Context) -> MonitorView {
            let view = MonitorView()
            view.monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]
            ) { [weak view] event in
                guard let view else { return event }
                return view.handle(event)
            }
            return view
        }

        func updateNSView(_ view: MonitorView, context: Context) {
            view.configuration = self
        }

        static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
            if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
            view.monitor = nil
            view.configuration = nil
        }

        final class MonitorView: NSView {
            var monitor: Any?
            var configuration: EventView?
            override var isFlipped: Bool { true }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }

            func handle(_ event: NSEvent) -> NSEvent? {
                guard let window, let configuration else { return event }
                if event.type == .keyDown {
                    guard event.keyCode == 53, event.window === window,
                          (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
                    configuration.close()
                    return nil
                }
                if event.window === window {
                    let point = convert(event.locationInWindow, from: nil)
                    let region = configuration.region
                    let global = CGPoint(x: point.x + region.panel.minX, y: point.y + region.panel.minY)
                    if !region.shouldDismiss(at: global, type: event.type,
                                             controlClick: event.modifierFlags.contains(.control)) { return event }
                }
                configuration.close()
                return event
            }
        }
    }
}

struct PanelButton: ButtonStyle {
    var selected = false
    @ViewState private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(selected ? Color.accentColor.opacity(0.11) : Color.primary.opacity(hover ? 0.065 : 0),
                        in: RoundedRectangle(cornerRadius: 7))
            .opacity(configuration.isPressed ? 0.65 : 1)
            .onHover { hover = $0 }
    }
}

struct PanelRow: View {
    let title: String
    var icon: String? = nil
    var dot: Color? = nil
    var selected = false
    var tint: Color = .primary
    var onDelete: (() -> Void)? = nil
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hover = false

    private var label: some View {
        HStack(spacing: 9) {
            if let dot { Circle().fill(dot).frame(width: 9, height: 9) }
            if let icon { Image(systemName: icon).frame(width: 16) }
            Text(title).lineLimit(1)
            Spacer(minLength: 2)
            if selected { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Color.accentColor) }
        }.foregroundStyle(tint)
    }

    var body: some View {
        if let onDelete {
            HStack(spacing: 4) {
                Button(action: action) {
                    label.padding(.leading, 9).frame(height: 32).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : []).help(title)
                Button(action: onDelete) {
                    Image(systemName: "trash").font(.system(size: 11, weight: .medium))
                        .frame(width: 26, height: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .opacity(hover ? 1 : 0.55)
                    .help("从库中删除「\(title)」")
                    .accessibilityLabel("从库中删除\(title)")
            }
            .padding(.trailing, 4)
            .background(selected ? Color.accentColor.opacity(0.11) : Color.primary.opacity(hover && enabled ? 0.065 : 0),
                        in: RoundedRectangle(cornerRadius: 7))
            .opacity(enabled ? 1 : 0.42)
            .onHover { hover = $0 }
        } else {
            Button(action: action) {
                label.padding(.horizontal, 9).frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(PanelButton(selected: selected))
                .opacity(enabled ? 1 : 0.42)
                .accessibilityAddTraits(selected ? .isSelected : []).help(title)
        }
    }
}

struct PanelList<Content: View>: View {
    let count: Int
    var maxVisible = 7
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) { content() }
        }.frame(height: CGFloat(min(maxVisible, count)) * 34)
    }
}

struct DisclosureMark: View {
    var body: some View {
        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
    }
}
