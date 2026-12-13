import SwiftUI

private struct Presentation {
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

struct PanelPlacement: Layout {
    let trigger: CGRect
    var alignment: HorizontalAlignment = .leading

    func origin(in size: CGSize, panel: CGSize) -> CGPoint {
        let below = trigger.maxY + 6
        let above = trigger.minY - 6 - panel.height
        let fitsBelow = below + panel.height <= size.height - 10
        let fitsAbove = above >= 10
        let y: CGFloat
        if fitsBelow {
            y = below
        } else if fitsAbove {
            y = above
        } else {
            let spaceBelow = size.height - 10 - below
            let spaceAbove = trigger.minY - 16
            y = spaceBelow >= spaceAbove ? below : above
        }
        let rawX = alignment == .trailing ? trigger.maxX - panel.width : trigger.minX
        return CGPoint(x: max(10, min(rawX, size.width - panel.width - 10)),
                       y: max(10, min(y, size.height - panel.height - 10)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first else { return }
        let point = origin(in: bounds.size, panel: view.sizeThatFits(.unspecified))
        view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
    }
}

extension View {
    func dropdownHost() -> some View {
        overlayPreferenceValue(PanelKey.self) { presentation in
            if let p = presentation {
                GeometryReader { geometry in
                    Color.clear.contentShape(Rectangle()).onTapGesture(perform: p.close)
                    PanelPlacement(trigger: geometry[p.anchor], alignment: p.alignment) {
                        p.panel
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in p.close() }
                .accessibilityAction(.escape, p.close)
            }
        }
        .transformPreference(PanelKey.self) { $0 = nil }
    }
}

struct BoardDropdown<Label: View, Content: View>: View {
    var width: CGFloat? = 224
    var alignment: HorizontalAlignment = .leading
    @ViewBuilder var label: () -> Label
    @ViewBuilder var content: (@escaping () -> Void) -> Content
    @ViewState private var open = false

    var body: some View {
        Button {
            NSApp.keyWindow?.makeFirstResponder(nil)
            open.toggle()
        } label: { label().contentShape(Rectangle()) }
            .buttonStyle(PanelButton(selected: open))
            .anchorPreference(key: PanelKey.self, value: .bounds) { anchor in
                guard open else { return nil }
                let close = { open = false }
                let panel = VStack(alignment: .leading, spacing: 3) { content(close) }
                    .font(.system(size: 13)).controlSize(.regular)
                    .padding(7).frame(width: width)
                    .background {
                        RoundedRectangle(cornerRadius: 13)
                            .fill(Color(nsColor: .controlBackgroundColor))
                            .shadow(color: .black.opacity(0.14), radius: 15, y: 6)
                            .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.1)))
                    .modifier(PanelEscape(close: close))
                    .onExitCommand(perform: close)
                return Presentation(anchor: anchor, alignment: alignment, panel: AnyView(panel), close: close)
            }
    }
}

// Keep Escape inside the dropdown even when the enclosing dialog owns focus.
private struct PanelEscape: ViewModifier {
    let close: () -> Void
    @ViewState private var monitor: Any?

    func body(content: Content) -> some View {
        content.onAppear {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53, event.window == NSApp.keyWindow,
                      (event.window?.firstResponder as? NSTextView)?.hasMarkedText() != true
                else { return event }
                close()
                return nil
            }
        }.onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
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
            .background(selected ? Color.accentColor.opacity(0.11) : Color.primary.opacity(hover ? 0.065 : 0),
                        in: RoundedRectangle(cornerRadius: 7))
            .onHover { hover = $0 }
        } else {
            Button(action: action) {
                label.padding(.horizontal, 9).frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(PanelButton(selected: selected))
                .accessibilityAddTraits(selected ? .isSelected : []).help(title)
        }
    }
}

struct PanelList<Content: View>: View {
    let count: Int
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) { content() }
        }.frame(height: CGFloat(min(7, count)) * 34)
    }
}

struct DisclosureMark: View {
    var body: some View {
        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
    }
}
