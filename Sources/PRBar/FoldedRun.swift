import PRBarCore
import SwiftUI

/// The chat as it's shown: messages the CEO wrote on its own that have been dealt with go together.
enum ChatRow: Identifiable, Equatable {
    case entry(CEO.Entry), handled([CEO.Entry])

    /// How many handled messages have a line before you ask for all of them.
    static let newest = 3

    var id: String {
        switch self {
        case .entry(let entry): entry.id
        case .handled(let run): "handled " + run[0].id
        }
    }

    static func rows(of entries: [CEO.Entry]) -> [ChatRow] {
        var rows: [ChatRow] = []
        for entry in entries {
            if entry.news?.isHandled != true {
                rows.append(.entry(entry))
            } else if case .handled(let run)? = rows.last {
                rows[rows.count - 1] = .handled(run + [entry])
            } else {
                rows.append(.handled([entry]))
            }
        }
        return rows
    }

    /// The handled messages that one is shown with, by the first one's id.
    static func run(with id: String, in entries: [CEO.Entry]) -> String? {
        for case .handled(let run) in rows(of: entries) where run.contains(where: { $0.id == id }) { return run[0].id }
        return nil
    }

    /// The agents a message was about.
    static func title(of news: CEONews) -> String {
        var titles: [String] = []
        for about in news.parts.flatMap(\.about) where !titles.contains(about.title) { titles.append(about.title) }
        return (titles.first ?? "The CEO wrote to you") + (titles.count > 1 ? " and \(titles.count - 1) more" : "")
    }

    static func outcome(of news: CEONews) -> String {
        let outcomes = Set(news.parts.compactMap(\.outcome))
        return (outcomes.count == 1 ? outcomes.first : nil)?.label ?? CEONews.Outcome.handled.label
    }
}

/// Handled messages that follow each other: a line each, and only the newest few of many.
struct FoldedRun<Message: View>: View {
    let entries: [CEO.Entry]
    /// Those to show in full.
    let unfolded: Set<String>
    let listsAll: Bool
    let listAll: () -> Void
    let open: (String) -> Void
    @ViewBuilder let message: (CEO.Entry) -> Message

    var body: some View {
        // Hiding a single one behind a line of its own saves nothing.
        let hidden = listsAll || entries.count <= ChatRow.newest + 1 ? 0 : entries.count - ChatRow.newest
        VStack(alignment: .leading, spacing: 0) {
            if hidden > 0 {
                FoldedLine(symbol: "ellipsis", title: "\(hidden) earlier, all handled", detail: nil, help: "Show them", action: listAll)
            }
            ForEach(entries.suffix(entries.count - hidden)) { entry in
                if unfolded.contains(entry.id) {
                    message(entry).padding(.horizontal, 6).padding(.vertical, 5)
                } else if let news = entry.news {
                    FoldedLine(symbol: "checkmark", title: ChatRow.title(of: news),
                               detail: [ChatRow.outcome(of: news), entry.at.map { relativeTime($0) }].compactMap { $0 }.joined(separator: " · "),
                               help: "Show what the CEO wrote") { open(entry.id) }
                }
            }
        }
        .padding(.horizontal, -6)
    }
}

private struct FoldedLine: View {
    let symbol: String
    let title: String
    let detail: String?
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.tertiary).frame(width: 12)
                Text(title).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 6)
                if let detail { Text(detail).monospacedDigit().foregroundStyle(.tertiary).fixedSize() }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 6)
            .frame(height: 25)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovered ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
        .accessibilityElement(children: .combine)
    }
}
