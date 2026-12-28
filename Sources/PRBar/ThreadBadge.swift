import AppKit
import PRBarCore
import SwiftUI

/// The threads whose names are shown as badges, and what a click on one does.
final class Threads: ObservableObject {
    static let shared = Threads()

    /// How the open threads are doing, by thread id. One that isn't here is settled, archived or gone.
    @Published private(set) var states: [String: AgentState] = [:]
    /// Their titles; `version` changes with them, since they decide what's drawn as a badge.
    private(set) var titles: [String: String] = [:]
    private(set) var version = 0
    /// The thread a badge was clicked for, until the window has opened it.
    @Published var opening: String?

    func update(_ agents: [Agent]) {
        var states: [String: AgentState] = [:], titles: [String: String] = [:]
        for agent in agents where agent.kind == .t3 && agent.id.hasPrefix("t3:") {
            let id = String(agent.id.dropFirst(3))
            states[id] = agent.state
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

    static func hasLinks(_ text: String) -> Bool {
        link.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

extension NSAttributedString.Key {
    /// On a thread's name: its id. `BadgeLayoutManager` draws the badge.
    static let threadBadge = NSAttributedString.Key("PRBarThreadBadge")
    /// On the room around the name, which isn't part of what's copied.
    static let badgePadding = NSAttributedString.Key("PRBarBadgePadding")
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
        let badge = NSMutableAttributedString(attributedString: name)
        let all = NSRange(location: 0, length: badge.length)
        let size = (name.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? Markdown.size
        badge.removeAttribute(.link, range: all)
        badge.addAttributes([.font: NSFont.systemFont(ofSize: size - 0.5, weight: .medium),
                             .foregroundColor: isOpen ? NSColor.labelColor : NSColor.secondaryLabelColor], range: all)
        // Spaces that don't break, so the badge's ends stay with its first and last word.
        func room(_ width: CGFloat) -> NSAttributedString {
            var attributes = badge.attributes(at: 0, effectiveRange: nil)
            attributes[.kern] = width
            attributes[.badgePadding] = true
            return NSAttributedString(string: "\u{00A0}", attributes: attributes)
        }
        badge.insert(room(10), at: 0)
        badge.append(room(2))
        badge.addAttributes([.threadBadge: id, .cursor: NSCursor.pointingHand, .toolTip: name.string + (isOpen ? "" : "\nNot open in T3 Code any more")],
                            range: NSRange(location: 0, length: badge.length))
        return badge
    }

    /// Text as it's copied: thread names without the room around them, and lines of a paragraph on lines of their own.
    static func plain(_ text: NSAttributedString) -> String {
        var plain = ""
        text.enumerateAttribute(.badgePadding, in: NSRange(location: 0, length: text.length)) { padding, range, _ in
            if padding == nil { plain += (text.string as NSString).substring(with: range) }
        }
        return plain.replacingOccurrences(of: "\u{2028}", with: "\n")
    }
}

/// Draws the badges behind the text, one shape per line when a long name wraps, with a dot for how the thread is doing.
final class BadgeLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphs, at: origin)
        guard let storage = textStorage else { return }
        let characters = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        storage.enumerateAttribute(.threadBadge, in: characters) { value, range, _ in
            guard let id = value as? String else { return }
            var whole = NSRange()
            storage.attribute(.threadBadge, at: range.location, longestEffectiveRange: &whole, in: NSRange(location: 0, length: storage.length))
            let state = Threads.shared.states[id]
            let badge = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard let container = textContainer(forGlyphAt: badge.location, effectiveRange: nil) else { return }
            var isFirst = range.location == whole.location
            enumerateLineFragments(forGlyphRange: badge) { _, _, _, line, _ in
                let part = NSIntersectionRange(badge, line)
                guard part.length > 0 else { return }
                let rect = self.boundingRect(forGlyphRange: part, in: container).offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: 0.5, dy: 0.5)
                let shape = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
                NSColor.labelColor.withAlphaComponent(state == nil ? 0.05 : 0.1).setFill()
                shape.fill()
                NSColor.labelColor.withAlphaComponent(state == nil ? 0.1 : 0.18).setStroke()
                shape.lineWidth = 0.75
                shape.stroke()
                if isFirst {
                    let dot = NSBezierPath(ovalIn: NSRect(x: rect.minX + 5, y: rect.midY - 3, width: 6, height: 6))
                    (state.map { Indicator($0).nsColor } ?? .tertiaryLabelColor).setFill()
                    dot.fill()
                    isFirst = false
                }
            }
        }
    }
}

/// A thread's name as a badge, outside of a text.
struct ThreadBadge: View {
    let id: String
    let title: String
    @ObservedObject private var threads = Threads.shared

    var body: some View {
        let state = threads.states[id]
        Button { threads.opening = id } label: {
            HStack(spacing: 5) {
                Circle().fill(state.map { Indicator($0).color } ?? Color(nsColor: .tertiaryLabelColor)).frame(width: 6, height: 6)
                Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1).foregroundStyle(state == nil ? .secondary : .primary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(state == nil ? 0.05 : 0.1)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(state == nil ? 0.1 : 0.18), lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
    }
}
