import AppKit
import SwiftUI

struct BankAmountField: View {
    private let title: String
    @Binding private var text: String

    init(_ title: String, text: Binding<String>) {
        self.title = title
        _text = text
    }

    var body: some View {
        LabeledContent(title) {
            CentEditor(text: $text, title: title)
                .frame(minWidth: 94, idealWidth: 132, maxWidth: 180, minHeight: 24)
        }
    }
}

private struct CentEditor: NSViewRepresentable {
    @Binding var text: String
    let title: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.alignment = .right
        field.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.delegate = context.coordinator
        field.setAccessibilityLabel(title)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CentEditor
        init(_ parent: CentEditor) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let digits = field.stringValue.filter { $0 >= "0" && $0 <= "9" }.drop(while: { $0 == "0" })
            var formatted = parent.text
            if digits.count <= 11 {
                let cents = Int(digits) ?? 0
                formatted = cents == 0 ? "0,00" : String(format: "%02lld,%02lld", Int64(cents / 100), Int64(cents % 100))
            }
            if let editor = field.currentEditor() as? NSTextView {
                editor.string = formatted
                editor.setSelectedRange(NSRange(location: formatted.utf16.count, length: 0))
            } else {
                field.stringValue = formatted
            }
            parent.text = formatted
        }
    }
}
