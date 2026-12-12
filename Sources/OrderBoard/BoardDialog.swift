import SwiftUI

struct BoardDialog<Content: View>: View {
    var changed = false
    var save: (() -> Void)?
    let close: () -> Void
    @ViewBuilder let content: () -> Content
    @ViewState private var confirming = false

    private func requestClose() {
        if changed { confirming = true }
        else { close() }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.22)
                .onTapGesture(perform: requestClose)
                .accessibilityHidden(true)
            content()
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .shadow(color: .black.opacity(0.22), radius: 24, y: 8)
                .padding(20)
        }
        .onExitCommand(perform: requestClose)
        .accessibilityAction(.escape, requestClose)
        .alert("要保存更改吗？", isPresented: $confirming) {
            if let save {
                Button("保存", action: save).keyboardShortcut(.defaultAction)
            }
            Button("不保存", role: .destructive, action: close)
            Button("继续编辑", role: .cancel) {}
        } message: {
            Text("选择“不保存”将丢失本次更改。")
        }
    }
}
