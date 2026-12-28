import AppKit
import PRBarCore
import SwiftUI

/// Keyboard control of the panel: ⌘1 and ⌘2 pick a tab, ⌘3 opens the Agents window, ↑ and ↓ move
/// through the rows, Return opens the selected one like a click, and Esc closes the panel.
final class PanelNavigator: ObservableObject {
    /// The selected row's id, as `Item.id` makes it; nil until an arrow key is pressed.
    @Published var selection: String?
    var openAgents: () -> Void = {}
    /// What the CEO wrote on its own that you haven't seen: the latest message, and how many there are.
    @Published var fromCEO: (text: String, count: Int)?

    /// A row the keyboard can reach, and what Return does with it.
    struct Item {
        let id: String
        let open: () -> Void
    }

    static func id(pr: PullRequest) -> String { "pr:\(pr.key)" }
    static func id(review: ReviewPR) -> String { "review:\(review.pr.key)" }
    static func id(agent: Agent) -> String { "agent:\(agent.id)" }

    /// The rows of `tab` in the order the panel draws them, leaving out folded sections.
    static func items(in tab: PanelView.Tab, store: Store, folded: Set<String>) -> [Item] {
        func pr(_ row: Store.Row) -> Item { Item(id: id(pr: row.pr)) { Browser.open(row.pr.url) } }
        func agent(_ linked: Store.LinkedAgent) -> Item { Item(id: id(agent: linked.agent)) { ChatOpener.open(linked.agent) } }
        func review(_ item: ReviewPR) -> Item { Item(id: id(review: item)) { Browser.open(item.pr.url) } }
        func section<T>(_ key: String, _ rows: [T], _ item: (T) -> Item) -> [Item] { folded.contains(key) ? [] : rows.map(item) }

        switch tab {
        case .mine:
            return section("yourTurn", store.yourTurn, agent) + section("ready", store.ready, pr)
                + section("drafts", store.drafts, pr) + section("merged", store.merged, pr)
                + section("agents", store.agents.filter { $0.agent.state != .needsYou }, agent)
        case .review:
            return section("requested", store.reviewRequested, review) + section("updated", store.reviewUpdated, review)
        }
    }

    /// The selection after pressing ↑ (`by` -1) or ↓ (+1): the first or last row when nothing is
    /// selected or the selected row is gone, and it stops at the ends.
    static func move(from selection: String?, by step: Int, in ids: [String]) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let current = selection, let i = ids.firstIndex(of: current) else { return step > 0 ? ids.first : ids.last }
        return ids[min(max(i + step, 0), ids.count - 1)]
    }

    enum Command: Equatable {
        case tab(PanelView.Tab), agents, move(Int), open, close
    }

    /// What a key press asks for, or nil for keys the panel leaves to the views (⌘R, typing in menus…).
    static func command(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) -> Command? {
        let mods = modifiers.intersection([.command, .option, .control, .shift])
        if mods == .command {
            switch characters {
            case "1": return .tab(.mine)
            case "2": return .tab(.review)
            case "3": return .agents
            default: return nil
            }
        }
        guard mods.isEmpty else { return nil }
        switch keyCode {
        case 126: return .move(-1)      // ↑
        case 125: return .move(1)       // ↓
        case 36, 76: return .open       // Return, keypad Enter
        case 53: return .close          // Esc
        default: return nil
        }
    }

    /// Handles a key press in the panel; returns whether it was used.
    func handle(_ event: NSEvent, store: Store, close: () -> Void) -> Bool {
        guard let command = Self.command(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers,
                                         modifiers: event.modifierFlags) else { return false }
        let defaults = UserDefaults.standard
        let tab = PanelView.Tab(rawValue: defaults.string(forKey: PanelView.tabKey) ?? "") ?? .mine
        let folded = Set((defaults.string(forKey: PanelView.collapsedKey) ?? "").split(separator: ",").map(String.init))
        switch command {
        case .tab(let new):
            defaults.set(new.rawValue, forKey: PanelView.tabKey)
            selection = nil
        case .agents:
            openAgents()
        case .move(let step):
            selection = Self.move(from: selection, by: step, in: Self.items(in: tab, store: store, folded: folded).map(\.id))
        case .open:
            guard let selection, let item = Self.items(in: tab, store: store, folded: folded).first(where: { $0.id == selection })
            else { return false }
            item.open()
        case .close:
            selection = nil
            close()
        }
        return true
    }
}

private struct SelectedRowKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// The row the keyboard selected in the panel, by `PanelNavigator` id.
    var selectedRow: String? {
        get { self[SelectedRowKey.self] }
        set { self[SelectedRowKey.self] = newValue }
    }
}
