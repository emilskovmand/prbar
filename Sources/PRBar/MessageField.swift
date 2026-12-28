import AppKit
import SwiftUI

/// The text box for a message to the CEO: it grows with what you write, up to `maxLines`, and scrolls after
/// that. Return sends, Shift-Return adds a line. SwiftUI's own text field keeps wrapping at an old width
/// when the box changes size, which hides the ends of lines.
struct MessageField: NSViewRepresentable {
    @Binding var text: String
    /// Change it to put the cursor in the box.
    let focus: Int?
    var label = "Message the CEO"
    let send: () -> Void

    static let maxLines = 8
    private static let font = NSFont.systemFont(ofSize: 13)
    private static let inset = NSSize(width: 10, height: 7)

    final class Coordinator: NSObject, NSTextViewDelegate {
        var field: MessageField
        var focus: Int?

        init(_ field: MessageField) { self.field = field }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            field.text = view.string
        }

        func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                view.insertNewlineIgnoringFieldEditor(nil)
            } else {
                field.send()
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.font = Self.font
        view.textColor = .labelColor
        view.textContainerInset = Self.inset
        view.textContainer?.lineFragmentPadding = 0
        // Commands and code are written here too, where a curly quote breaks things.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.setAccessibilityLabel(label)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.field = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text {
            view.string = text
            view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
        if let focus, context.coordinator.focus != focus {
            context.coordinator.focus = focus
            // The view may not be in its window yet.
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: Self.height(of: text, width: width))
    }

    /// The box's height for `text`: all of its lines, up to `maxLines`.
    static func height(of text: String, width: CGFloat) -> CGFloat {
        let line = ceil(NSLayoutManager().defaultLineHeight(for: font))
        // A trailing line break has a line after it, which measuring leaves out.
        let measured = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        let bounds = (measured as NSString).boundingRect(with: NSSize(width: max(width - 2 * inset.width, 1), height: .greatestFiniteMagnitude),
                                                         options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        return min(max(ceil(bounds.height), line), line * CGFloat(maxLines)) + 2 * inset.height
    }
}
