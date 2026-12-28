import AppKit
import PRBarCore
import SwiftUI

/// A message from the CEO. Selecting some of it offers to quote that part; selecting and copying work as usual.
struct QuotableText: View {
    let text: String
    let quote: (String) -> Void
    @State private var selection: Selection?

    struct Selection: Equatable {
        let text: String
        let rect: CGRect
    }

    var body: some View {
        SelectableText(text: text, selection: $selection, quote: quote)
            .overlay(alignment: .topLeading) {
                if let selection {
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
                    // Under the selection, where it doesn't cover what you marked.
                    .offset(x: max(0, selection.rect.minX), y: selection.rect.maxY + 4)
                }
            }
            .zIndex(selection == nil ? 0 : 1)
    }
}

/// SwiftUI's own selectable text doesn't tell what is selected.
private struct SelectableText: NSViewRepresentable {
    let text: String
    @Binding var selection: QuotableText.Selection?
    let quote: (String) -> Void

    final class TextView: NSTextView {
        var quote: (String) -> Void = { _ in }
        var shown = ""

        var selectedText: String { (string as NSString).substring(with: selectedRange()) }

        /// Selecting in another message, or writing, ends this selection.
        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            if resigned { setSelectedRange(NSRange(location: 0, length: 0)) }
            return resigned
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = super.menu(for: event)
            if selectedRange().length > 0 {
                let item = NSMenuItem(title: "Quote", action: #selector(quoteSelection), keyEquivalent: "")
                item.target = self
                menu?.insertItem(item, at: 0)
                menu?.insertItem(.separator(), at: 1)
            }
            return menu
        }

        @objc private func quoteSelection() { quote(selectedText) }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var selection: Binding<QuotableText.Selection?>

        init(selection: Binding<QuotableText.Selection?>) { self.selection = selection }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? TextView else { return }
            let range = view.selectedRange()
            var selected: QuotableText.Selection?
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
        // The older text system measures its height right away.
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
        // Setting it again would drop the selection.
        guard view.shown != text else { return }
        view.shown = text
        view.textStorage?.setAttributedString(Self.styled(text))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: TextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite, let layout = view.layoutManager, let container = view.textContainer else { return nil }
        if view.frame.width != width { view.setFrameSize(NSSize(width: width, height: view.frame.height)) }
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }

    /// `markdown` with the fonts it stands for.
    static func styled(_ text: String, size: CGFloat = 13) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let source = markdown(text)
        for run in source.runs {
            let intent = run.inlinePresentationIntent ?? []
            var font = intent.contains(.code)
                ? NSFont.monospacedSystemFont(ofSize: size - 0.5, weight: .regular)
                : NSFont.systemFont(ofSize: size, weight: intent.contains(.stronglyEmphasized) ? .semibold : .regular)
            if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
            if let link = run.link { attributes[.link] = link }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            result.append(NSAttributedString(string: String(source[run.range].characters), attributes: attributes))
        }
        return result
    }
}

/// Opens a link from the CEO's chat; one to a T3 Code thread in T3 Code.
func openChatLink(_ url: URL) { NSWorkspace.shared.open(T3Agents.desktopURL(for: url)) }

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
