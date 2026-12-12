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
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 13).frame(height: 31)
            .foregroundStyle(primary ? Color.white : Color.primary)
            .background(primary ? Color.accentColor : Color.secondary.opacity(hovering ? 0.15 : 0.08),
                        in: RoundedRectangle(cornerRadius: 8))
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
