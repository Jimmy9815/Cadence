import SwiftUI

struct NotesEditor: View {
    @Binding var text: String
    @ViewState private var focused = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        NotesInput(text: $text, focused: $focused)
            .frame(height: 108)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("补充订单细节…")
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, NotesInput.inset.width)
                        .padding(.vertical, NotesInput.inset.height)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .background(Color.secondary.opacity(focused ? 0.025 : 0.055), in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(focused ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.12)))
            .animation(.easeOut(duration: 0.15), value: focused)
    }
}

struct NotesInput: NSViewRepresentable {
    static let inset = NSSize(width: 14, height: 12)
    @Binding var text: String
    @Binding var focused: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = Self.makeScrollView()
        let editor = scroll.documentView as! NotesTextView
        editor.delegate = context.coordinator
        editor.onFocus = { [weak coordinator = context.coordinator] in
            coordinator?.input.focused = $0
        }
        return scroll
    }

    static func makeScrollView() -> NSScrollView {
        let scroll = NotesTextView.scrollableTextView()
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false

        let editor = scroll.documentView as! NSTextView
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.font = .systemFont(ofSize: 14)
        editor.textColor = .labelColor
        editor.textContainerInset = inset
        editor.textContainer?.lineFragmentPadding = 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        editor.defaultParagraphStyle = paragraph
        editor.typingAttributes[.paragraphStyle] = paragraph
        editor.setAccessibilityLabel("备注")
        editor.setAccessibilityIdentifier("order.notes")
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.input = self
        let editor = scroll.documentView as! NSTextView
        if !editor.hasMarkedText(), editor.string != text {
            editor.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var input: NotesInput
        init(_ input: NotesInput) { self.input = input }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            input.text = editor.string
        }
    }
}

private final class NotesTextView: NSTextView {
    var onFocus: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        onFocus?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        onFocus?(false)
        return true
    }
}
