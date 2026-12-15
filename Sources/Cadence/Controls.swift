import SwiftUI

extension Priority {
    var tint: Color {
        switch self {
        case .low: .secondary
        case .medium: .blue
        case .high: .orange
        case .urgent: .red
        }
    }
}

extension Stage {
    func tint(at index: Int) -> Color {
        done ? .green : [Color.blue, .orange, .purple][index % 3]
    }
}

struct BoardButton: ButtonStyle {
    var primary = false
    var height: CGFloat = 31
    var inset: CGFloat = 12
    var subtle = false
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, inset).frame(height: height)
            .foregroundStyle(primary ? Color.white : Color.primary)
            .background(primary ? Color.accentColor : Color.secondary.opacity(hovering ? 0.15 : (subtle ? 0 : 0.08)),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .brightness(primary && hovering ? 0.06 : 0)
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.42)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct LimitWarning: View {
    let limit: TextLimit
    let text: String

    var body: some View {
        if limit.exceeds(text) {
            Text("\(limit.label)最多 \(limit.maximum) 字")
                .font(.caption).foregroundStyle(.red).fixedSize()
        }
    }
}

struct BoardSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                configuration.isOn.toggle()
            }
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn
                          ? Color.accentColor
                          : Color.secondary.opacity(hovering ? 0.28 : 0.20))
                    .frame(width: 34, height: 20)
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.16), radius: 1.5, y: 0.5)
                    .frame(width: 16, height: 16)
                    .padding(2)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.42)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(configuration.isOn ? "已开启" : "已关闭")
    }
}

struct BoardCheckbox: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.12)) {
                configuration.isOn.toggle()
            }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(configuration.isOn
                          ? Color.accentColor
                          : Color.secondary.opacity(hovering ? 0.10 : 0.04))
                    .overlay {
                        if !configuration.isOn {
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .strokeBorder(Color.secondary.opacity(hovering ? 0.55 : 0.35), lineWidth: 1.2)
                        }
                    }
                if configuration.isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 16, height: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.42)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(configuration.isOn ? "已完成" : "未完成")
    }
}

extension View {
    func dialogField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 10).frame(height: 31)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct BoardSegments: View {
    let first: String
    let second: String
    @Binding var selection: Bool

    var body: some View {
        HStack(spacing: 3) {
            segment(first, value: false)
            segment(second, value: true)
        }
        .padding(3)
        .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
    }

    private func segment(_ title: String, value: Bool) -> some View {
        let selected = selection == value
        return Button { selection = value } label: {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(PanelButton(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
