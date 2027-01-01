import PRBarCore
import SwiftUI

/// Which agents the Agents window shows: those at work, or those that aren't. The ones that need you are
/// above either.
enum BoardSide: String, CaseIterable {
    case working, idle

    static let key = "agents.side"
    var title: String { self == .working ? "Working" : "Idle" }
    var empty: String { self == .working ? "No agent is working right now" : "No idle agents" }
}

/// Where the cards are, by agent id. While your mouse moves over them they keep their places, whatever the
/// agents do, so nothing moves away from under a click.
struct Arrangement: Equatable {
    var needsYou: [String] = []
    var working: [String] = []
    var idle: [String] = []
    /// The agents with a picture to show. They come before those with only words, so the rows are even.
    var pictured: Set<String> = []

    init() {}

    init(_ groups: AgentsView.Groups) {
        needsYou = groups.needsYou.map(\.id)
        working = groups.working.map(\.id)
        idle = groups.idle.map(\.id)
    }

    /// The places for `groups`. With `held`, agents stay where they are and new ones go to the end. `kept`
    /// have been settled, and keep their place until that can't be undone any more.
    init(_ groups: AgentsView.Groups, held: Arrangement?, kept: Set<String>, last: Arrangement, pictured: Set<String> = []) {
        let now = Arrangement(groups), known = Set(now.needsYou + now.working + now.idle)
        self = now
        self.pictured = pictured
        if let held {
            let placed = Set(held.needsYou + held.working + held.idle)
            func merge(_ list: KeyPath<Arrangement, [String]>) -> [String] {
                held[keyPath: list].filter { known.contains($0) || kept.contains($0) } + now[keyPath: list].filter { !placed.contains($0) }
            }
            (needsYou, working, idle) = (merge(\.needsYou), merge(\.working), merge(\.idle))
            self.pictured = held.pictured.union(pictured.subtracting(placed))
        }
        for id in kept where !(needsYou + working + idle).contains(id) {
            for list in [\Arrangement.needsYou, \.working, \.idle] as [WritableKeyPath<Arrangement, [String]>] {
                if let i = last[keyPath: list].firstIndex(of: id) { self[keyPath: list].insert(id, at: min(i, self[keyPath: list].count)) }
            }
        }
    }
}

/// "Working 4 | Idle 2".
struct SideSwitch: View {
    @Binding var side: BoardSide
    let working: Int
    let idle: Int

    var body: some View {
        HStack(spacing: 2) {
            segment(.working, working, "1")
            segment(.idle, idle, "2")
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
        .help("⌘1 and ⌘2 switch too")
    }

    private func segment(_ value: BoardSide, _ count: Int, _ key: KeyEquivalent) -> some View {
        Button { side = value } label: {
            HStack(spacing: 5) {
                Text(value.title).foregroundStyle(side == value ? .primary : .secondary)
                Text(verbatim: "\(count)").monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 14)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(side == value ? Color.primary.opacity(0.13) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key, modifiers: .command)
        .accessibilityLabel("\(value.title), \(count) agent\(count == 1 ? "" : "s")")
        .accessibilityAddTraits(side == value ? .isSelected : [])
    }
}

/// Settles an agent, on its screenshot. On a dark ground of its own, so it can be read on any picture.
struct SettleButton: View {
    let title: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Label("Settle", systemImage: "checkmark").font(.system(size: 12, weight: .semibold)).labelStyle(.titleAndIcon)
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color(white: hovered ? 0.3 : 0.14).opacity(0.94)))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.28)))
                .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Settle thread")
        .accessibilityLabel("Settle \(title)")
    }
}

/// What became of settling an agent, with Undo while that's possible.
struct SettleStatus: View {
    let entry: Settler.Entry
    var showsTitle = false
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            switch entry.state {
            case .settling, .undoing: ProgressView().controlSize(.small)
            case .settled: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .refused: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Text(text).fixedSize(horizontal: false, vertical: true)
            if entry.state == .settling || entry.state == .settled { Button("Undo", action: undo) }
        }
        .font(.system(size: 12.5, weight: .medium))
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.18)))
        .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
    }

    private var text: String {
        let name = showsTitle ? "“\(entry.linked.agent.name)”: " : ""
        switch entry.state {
        case .settling: return name + "Settling"
        case .settled: return name + (entry.stoppedJob ? "Settled. Its background job was stopped." : "Settled")
        case .undoing: return name + "Taking it back"
        case .refused(let why): return name + why
        }
    }
}
