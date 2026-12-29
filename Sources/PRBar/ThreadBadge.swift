import AppKit
import PRBarCore
import SwiftUI

/// The threads whose names are shown as badges, and what a click on one does.
final class Threads: ObservableObject {
    static let shared = Threads()

    /// How the open threads are doing, by thread id. One that isn't here is settled, archived or gone.
    @Published private(set) var states: [String: Indicator] = [:]
    /// Their titles; `version` changes with them, since they decide what's drawn as a badge.
    private(set) var titles: [String: String] = [:]
    private(set) var version = 0
    /// The thread a badge was clicked for, until the window has opened it.
    @Published var opening: String?

    func update(_ agents: [Agent]) {
        var states: [String: Indicator] = [:], titles: [String: String] = [:]
        for agent in agents where agent.kind == .t3 && agent.id.hasPrefix("t3:") {
            let id = String(agent.id.dropFirst(3))
            states[id] = Indicator(agent)
            titles[id] = agent.name
        }
        if titles != self.titles {
            self.titles = titles
            version += 1
        }
        if states != self.states { self.states = states }
    }

    /// The thread with exactly this title, for names written in bold instead of as a link. Short ones are
    /// left alone, since they could be ordinary words.
    func thread(named title: String) -> String? {
        guard title.count >= 8, title.contains(" ") else { return nil }
        let matches = titles.filter { $0.value == title }
        return matches.count == 1 ? matches.first?.key : nil
    }

    // MARK: Links

    /// The thread a link is to, in any of the ways T3 Code and the CEO write them.
    static func threadID(in url: URL) -> String? {
        let text = url.absoluteString
        if text.hasPrefix("thread:") {
            let id = String(text.dropFirst("thread:".count))
            return id.isEmpty ? nil : id.removingPercentEncoding ?? id
        }
        let parts = url.path(percentEncoded: true).split(separator: "/").map(String.init)
        let id: String? = switch (url.scheme, url.host) {
        case ("t3-thread", "v2"), ("t3code", "threads"): parts.count == 2 ? parts[1] : nil
        case ("https", "app.t3.codes"): parts.count == 3 && parts[0] == "threads" ? parts[2] : nil
        default: nil
        }
        return id.flatMap { $0.removingPercentEncoding ?? $0 }
    }

    private static let link = try! NSRegularExpression(
        pattern: #"\[([^\]\n]+)\]\((?:thread:|t3-thread://|t3code://threads/|https://app\.t3\.codes/threads/)[^)\s]+\)"#)

    /// `text` with only the names of its thread links, where there's no room for badges.
    static func withoutLinks(_ text: String) -> String {
        link.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1")
    }

    /// Whether `text` has a link to this thread.
    static func links(_ text: String, to id: String) -> Bool {
        link.matches(in: text, range: NSRange(text.startIndex..., in: text)).contains { match in
            guard let range = Range(match.range, in: text), let start = text[range].range(of: "](") else { return false }
            return URL(string: String(text[start.upperBound..<range.upperBound].prefix { $0 != ")" })).flatMap(threadID) == id
        }
    }

    static func hasLinks(_ text: String) -> Bool {
        link.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

extension NSAttributedString.Key {
    /// On a thread's badge: its id.
    static let threadBadge = NSAttributedString.Key("PRBarThreadBadge")
    /// On what keeps a badge together with the punctuation after it, which isn't copied.
    static let badgeJoiner = NSAttributedString.Key("PRBarBadgeJoiner")
    /// On bold text, which older messages have for a thread's name.
    static let strongText = NSAttributedString.Key("PRBarStrongText")
}

enum Badges {
    /// Turns thread names in `text` into badges: links to a thread, and bold text that is exactly the title of one.
    static func applied(to text: NSAttributedString, _ threads: Threads) -> NSAttributedString {
        var found: [(range: NSRange, id: String)] = []
        let whole = NSRange(location: 0, length: text.length)
        text.enumerateAttribute(.link, in: whole) { value, range, _ in
            if let url = value as? URL, let id = Threads.threadID(in: url) { found.append((range, id)) }
        }
        text.enumerateAttribute(.strongText, in: whole) { value, range, _ in
            guard value != nil, !found.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) else { return }
            if let id = threads.thread(named: (text.string as NSString).substring(with: range)) { found.append((range, id)) }
        }
        guard !found.isEmpty else { return text }

        let result = NSMutableAttributedString(attributedString: text)
        for (range, id) in found.sorted(by: { $0.range.location > $1.range.location }) {
            result.replaceCharacters(in: range, with: badge(text.attributedSubstring(from: range), id, isOpen: threads.titles[id] != nil))
        }
        return result
    }

    private static func badge(_ name: NSAttributedString, _ id: String, isOpen: Bool) -> NSAttributedString {
        var attributes = name.attributes(at: 0, effectiveRange: nil)
        for key in [.link, .strongText, .strikethroughStyle] as [NSAttributedString.Key] { attributes[key] = nil }
        let font = attributes[.font] as? NSFont ?? .systemFont(ofSize: Markdown.size)

        let attachment = NSTextAttachment()
        attachment.attachmentCell = BadgeCell(thread: id, title: name.string, font: font)
        attributes[.attachment] = attachment
        attributes[.threadBadge] = id
        attributes[.cursor] = NSCursor.pointingHand
        attributes[.toolTip] = name.string + (isOpen ? "" : "\nNot open in T3 Code any more")
        let badge = NSMutableAttributedString(string: "\u{FFFC}", attributes: attributes)
        badge.append(NSAttributedString(string: "\u{2060}", attributes: [.font: font, .badgeJoiner: true]
            .merging(attributes.filter { $0.key == .paragraphStyle }) { a, _ in a }))
        return badge
    }

    static func has(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttribute(.threadBadge, in: NSRange(location: 0, length: text.length)) { id, _, stop in
            if id != nil { (found, stop.pointee) = (true, true) }
        }
        return found
    }

    /// Text as it's copied: badges as the names of their threads, and lines of a paragraph on lines of their own.
    static func plain(_ text: NSAttributedString) -> String {
        var plain = ""
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            if let cell = (attributes[.attachment] as? NSTextAttachment)?.attachmentCell as? BadgeCell {
                plain += cell.threadTitle
            } else if attributes[.badgeJoiner] == nil {
                plain += (text.string as NSString).substring(with: range)
            }
        }
        return plain.replacingOccurrences(of: "\u{2028}", with: "\n")
    }
}

/// How a badge looks, in a text and outside of one.
private enum BadgeLook {
    static let dot: CGFloat = 6
    static let leading: CGFloat = 7
    static let gap: CGFloat = 5
    static let trailing: CGFloat = 8

    static func fill(isOpen: Bool) -> NSColor { NSColor.labelColor.withAlphaComponent(isOpen ? 0.1 : 0.05) }
    static func text(isOpen: Bool) -> NSColor { isOpen ? .labelColor : .secondaryLabelColor }
    static func dot(_ state: Indicator?) -> NSColor { state?.nsColor ?? .tertiaryLabelColor }
}

/// A thread's name as one piece in a text: it moves to the next line whole, and is shortened when it's wider than one.
final class BadgeCell: NSTextAttachmentCell {
    let thread: String
    let threadTitle: String
    private let name: NSFont
    private let line: NSFont
    /// Room between the badge and the words beside it.
    private static let margin: CGFloat = 1

    init(thread: String, title: String, font: NSFont) {
        self.thread = thread
        threadTitle = title
        line = font
        let weight: NSFont.Weight = font.pointSize > Markdown.size ? .semibold : .medium
        name = .systemFont(ofSize: font.pointSize - 0.5, weight: weight)
        super.init()
        setAccessibilityLabel(title)
    }

    required init(coder: NSCoder) { fatalError("not used") }

    private var height: CGFloat { ceil(line.ascender - line.descender) + 4 }

    override func cellSize() -> NSSize {
        let text = (threadTitle as NSString).size(withAttributes: [.font: name]).width
        let width = BadgeLook.leading + BadgeLook.dot + BadgeLook.gap + text + BadgeLook.trailing
        return NSSize(width: ceil(width) + 2 * Self.margin, height: height + 2)
    }

    override func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: floor(line.descender) - 3) }

    override func cellFrame(for container: NSTextContainer, proposedLineFragment line: NSRect, glyphPosition: NSPoint, characterIndex: Int) -> NSRect {
        let style = container.layoutManager?.textStorage?.attribute(.paragraphStyle, at: characterIndex, effectiveRange: nil) as? NSParagraphStyle
        // Some is left for the punctuation after it.
        let available = line.width - (style?.headIndent ?? 0) - 10
        var size = cellSize()
        size.width = min(size.width, max(available, 40))
        return NSRect(origin: cellBaselineOffset(), size: size)
    }

    override func draw(withFrame frame: NSRect, in view: NSView?) {
        let state = Threads.shared.states[thread], isOpen = state != nil
        let badge = frame.insetBy(dx: Self.margin, dy: 1)
        BadgeLook.fill(isOpen: isOpen).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 6, yRadius: 6).fill()

        BadgeLook.dot(state).setFill()
        NSBezierPath(ovalIn: NSRect(x: badge.minX + BadgeLook.leading, y: badge.midY - BadgeLook.dot / 2, width: BadgeLook.dot, height: BadgeLook.dot)).fill()

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let x = badge.minX + BadgeLook.leading + BadgeLook.dot + BadgeLook.gap
        let height = ceil(name.ascender - name.descender)
        (threadTitle as NSString).draw(
            with: NSRect(x: x, y: badge.midY - height / 2, width: badge.maxX - BadgeLook.trailing - x + 1, height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [.font: name, .foregroundColor: BadgeLook.text(isOpen: isOpen), .paragraphStyle: style])
    }

    override func draw(withFrame frame: NSRect, in view: NSView?, characterIndex: Int, layoutManager: NSLayoutManager) {
        draw(withFrame: frame, in: view)
    }

    /// The text view handles clicks, so a badge can be selected like the words around it.
    override func wantsToTrackMouse() -> Bool { false }
}

/// A thread's name as a badge, outside of a text.
struct ThreadBadge: View {
    let id: String
    let title: String
    @ObservedObject private var threads = Threads.shared

    var body: some View {
        let state = threads.states[id], isOpen = state != nil
        Button { threads.opening = id } label: {
            HStack(spacing: BadgeLook.gap) {
                Circle().fill(Color(nsColor: BadgeLook.dot(state))).frame(width: BadgeLook.dot, height: BadgeLook.dot)
                Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).foregroundStyle(Color(nsColor: BadgeLook.text(isOpen: isOpen)))
            }
            .padding(.leading, BadgeLook.leading)
            .padding(.trailing, BadgeLook.trailing)
            .frame(height: 20)
            // Not the NSColor, which stays as it was when macOS switches between light and dark.
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(isOpen ? 0.1 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
    }
}
