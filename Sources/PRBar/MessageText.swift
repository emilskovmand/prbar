import AppKit
import PRBarCore
import SwiftUI

/// A message as its writer meant it: headings, lists, tables, code and images. With `quote`, selecting some
/// of it offers to quote that part; selecting and copying work either way.
struct MessageText: View {
    let text: String
    var quote: ((String) -> Void)? = nil
    /// Badges follow how their threads are doing.
    @ObservedObject private var threads = Threads.shared
    @ObservedObject private var names = PullRequestNames.shared

    init(text: String, quote: ((String) -> Void)? = nil) {
        self.text = text
        self.quote = quote
    }

    var body: some View {
        let segments = Markdown.segments(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .text(let text):
                    SelectablePart(text: text, quote: quote)
                case .quote(let text):
                    SelectablePart(text: text, quote: quote)
                        .padding(.leading, 11)
                        .overlay(alignment: .leading) { Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 2.5) }
                case .code(let code):
                    CodeBlock(code: code, quote: quote)
                case .table(let table):
                    TableBlock(table: table, quote: quote)
                case .image(let file):
                    Thumbnail(file: file, among: segments.compactMap { if case .image(let file) = $0 { file } else { nil } }, height: 150)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CodeBlock: View {
    let code: String
    let quote: ((String) -> Void)?

    var body: some View {
        let text = NSAttributedString(string: code, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular), .foregroundColor: NSColor.labelColor,
        ])
        ScrollView(.horizontal) {
            SelectablePart(text: text, quote: quote, width: ceil(text.size().width) + 2)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }
}

private struct TableBlock: View {
    let table: Markdown.Table
    let quote: ((String) -> Void)?
    @State private var available: CGFloat = 0

    var body: some View {
        let least = Markdown.leastWidth(table)
        ScrollView(.horizontal) {
            // A point less, for the border on the right.
            let width = max(least, available) - 1
            SelectablePart(text: Markdown.laidOut(table, width: width), quote: quote, width: width).padding(.trailing, 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
    }
}

/// A piece of selectable text with the offer to quote what's selected.
private struct SelectablePart: View {
    let text: NSAttributedString
    let quote: ((String) -> Void)?
    /// Its width when that isn't simply the space it gets.
    var width: CGFloat? = nil
    @State private var selection: Selection?

    struct Selection: Equatable {
        let text: String
        let rect: CGRect
    }

    var body: some View {
        SelectableText(text: text, selection: $selection, quote: quote)
            .frame(width: width)
            .overlay(alignment: .topLeading) {
                if let selection, let quote {
                    Button {
                        quote(selection.text)
                        self.selection = nil
                    } label: {
                        Label("Quote", systemImage: "text.quote")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.2)))
                            .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    // Under the selection, where it doesn't cover what you marked, or above it in a block that would cut it off.
                    .offset(x: max(0, selection.rect.minX), y: width == nil ? selection.rect.maxY + 4 : max(0, selection.rect.minY - 26))
                }
            }
            .zIndex(selection == nil ? 0 : 1)
    }
}

/// SwiftUI's own selectable text doesn't tell what is selected, and has no tables.
private struct SelectableText: NSViewRepresentable {
    let text: NSAttributedString
    @Binding var selection: SelectablePart.Selection?
    let quote: ((String) -> Void)?

    final class TextView: NSTextView {
        var quote: ((String) -> Void)?
        var shown: NSAttributedString?

        var selectedText: String {
            textStorage.map { Badges.plain($0.attributedSubstring(from: selectedRange())) } ?? ""
        }

        /// Opens what the badge at a point in the view is about.
        private func openBadge(at point: NSPoint) {
            guard let badge = badge(at: point) else { return }
            if let id = badge[.threadBadge] as? String { Threads.shared.opening = id }
            if let url = badge[.pullRequestBadge] as? URL { Browser.open(url, activate: true) }
        }

        /// The attributes of the badge at a point in the view.
        func badge(at point: NSPoint) -> [NSAttributedString.Key: Any]? {
            guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else { return nil }
            let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
            guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).insetBy(dx: -2, dy: 0).contains(point) else { return nil }
            return textStorage.attributes(at: layoutManager.characterIndexForGlyph(at: glyph), effectiveRange: nil)
        }

        override func mouseDown(with event: NSEvent) {
            // Returns when the mouse is let go, with what was selected.
            super.mouseDown(with: event)
            if selectedRange().length == 0 { openBadge(at: convert(event.locationInWindow, from: nil)) }
        }

        /// Selecting in another message, or writing, ends this selection.
        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            if resigned { setSelectedRange(NSRange(location: 0, length: 0)) }
            return resigned
        }

        /// Other apps don't know the line separator that keeps lines of a paragraph together.
        override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
            guard type == .string else { return super.writeSelection(to: pasteboard, type: type) }
            return pasteboard.setString(selectedText, forType: .string)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = super.menu(for: event)
            if selectedRange().length > 0, quote != nil {
                let item = NSMenuItem(title: "Quote", action: #selector(quoteSelection), keyEquivalent: "")
                item.target = self
                menu?.insertItem(item, at: 0)
                menu?.insertItem(.separator(), at: 1)
            }
            return menu
        }

        @objc private func quoteSelection() { quote?(selectedText) }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var selection: Binding<SelectablePart.Selection?>

        init(selection: Binding<SelectablePart.Selection?>) { self.selection = selection }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? TextView else { return }
            let range = view.selectedRange()
            var selected: SelectablePart.Selection?
            let text = view.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, let layout = view.layoutManager, let container = view.textContainer {
                let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                selected = .init(text: text, rect: layout.boundingRect(forGlyphRange: glyphs, in: container))
            }
            // This can come while SwiftUI is updating its views.
            DispatchQueue.main.async { [selection] in if selection.wrappedValue != selected { selection.wrappedValue = selected } }
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL else { return false }
            openChatLink(url)
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeNSView(context: Context) -> TextView {
        // The older text system measures its height right away, and lays out tables.
        let storage = NSTextStorage(), layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let view = TextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: TextView, context: Context) {
        context.coordinator.selection = $selection
        view.quote = quote
        if text.length > 0 { view.needsDisplay = true }
        // Setting it again would drop the selection.
        guard view.textStorage?.isEqual(to: text) != true, view.shown !== text else { return }
        view.shown = text
        view.textStorage?.setAttributedString(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: TextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite, let layout = view.layoutManager, let container = view.textContainer else { return nil }
        if view.frame.width != width { view.setFrameSize(NSSize(width: width, height: view.frame.height)) }
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }
}

/// Opens a link from a chat; one to a T3 Code thread opens its agent here.
func openChatLink(_ url: URL) {
    if let id = Threads.threadID(in: url) { Threads.shared.opening = id } else { NSWorkspace.shared.open(url) }
}

/// Text quoted from the chat, with a line beside it.
struct QuoteView: View {
    let text: String
    var lines: Int? = nil

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .lineLimit(lines)
            .padding(.leading, 9)
            .overlay(alignment: .leading) { Capsule().fill(Color.secondary.opacity(0.6)).frame(width: 2.5) }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
