import AppKit
import Combine
import PRBarCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    let updater = Updater()
    let focus = FocusTracker()
    let navigator = PanelNavigator()
    private lazy var ceo = CEO()
    private var ceoChanges: AnyCancellable?
    private lazy var agentsWindow = AgentsWindow(store: store, ceo: ceo)
    private lazy var notifier = Notifier(store: store)
    private lazy var statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private lazy var panel = FloatingPanel(rootView: PanelView(store: store, updater: updater, focus: focus, navigator: navigator))

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "arrow.triangle.pull", accessibilityDescription: "Pull requests")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(togglePanel)
        }

        store.onChange = { [weak self] in
            guard let self else { return }
            self.renderTitle()
            self.notifier.update()
            PullRequestNames.shared.update(self.store.knownPRs)
            self.ceo.proofs.update(self.store.agents.map(\.agent), github: self.store.knownPRs)
            self.ceo.agentsChanged(self.store.agents, merged: Set(self.store.merged.map(\.id)))
        }
        notifier.start()
        pauseWhileMenusAreOpen()
        store.start()
        updater.start()
        focus.panelVisible = { [weak self] in self?.panel.isVisible ?? false }
        navigator.openAgents = { [weak self] in
            self?.panel.hide()
            self?.agentsWindow.show()
        }
        panel.onKeyDown = { [weak self] event in
            guard let self else { return false }
            return self.navigator.handle(event, store: self.store) { self.panel.hide() }
        }
        focus.start()
        renderTitle()
        // Published before the value changes, so look a moment later.
        ceoChanges = ceo.objectWillChange.merge(with: AgentsWindowVisibility.shared.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.showUnread() }
        ceo.startProofs()
        ceo.startWatching()
        showUnread()

        DispatchQueue.global(qos: .utility).async { Launcher.install() }
        // Opening the launcher while PRBar runs sends this (see `--show-panel`).
        DistributedNotificationCenter.default().addObserver(forName: Launcher.showPanelNotification, object: nil, queue: .main) { [weak self] _ in
            self?.showPanel()
        }
        // Started from the Spotlight launcher: show the panel once the menu bar item has its place.
        if UserDefaults.standard.bool(forKey: Launcher.showPanelKey) {
            UserDefaults.standard.removeObject(forKey: Launcher.showPanelKey)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.showPanel() }
        }
    }

    /// SwiftUI updates an open Menu's items whenever the panel redraws, and that closes an open
    /// submenu (the gear menu's "Notify Me When"), so updates wait until the menu closes.
    private func pauseWhileMenusAreOpen() {
        let center = NotificationCenter.default
        // Only top-level menus count, so a submenu closing can't let updates through early.
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] n in
            guard (n.object as? NSMenu)?.supermenu == nil else { return }
            self?.store.paused = true
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] n in
            guard (n.object as? NSMenu)?.supermenu == nil else { return }
            self?.store.paused = false
        }
    }

    /// A click on the Dock icon, which PRBar only has while the Agents window is fullscreen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        !agentsWindow.goToFullScreen()
    }

    @objc private func togglePanel() {
        if panel.isVisible { panel.hide() } else if !agentsWindow.goToFullScreen() { showPanel() }
    }

    private func showPanel() {
        guard let button = statusItem.button, !panel.isVisible else { return }
        navigator.selection = nil
        panel.show(below: button)
    }

    /// The counts the menu bar shows, so it's only redrawn when one of them changes.
    private var shownCounts: Store.Counts?
    private var shownUnread = 0
    /// What the CEO wrote on its own that you haven't seen.
    private var unread = 0

    private func showUnread() {
        unread = AgentsWindowVisibility.shared.looking ? 0 : ceo.unreadCount
        let latest = unread == 0 ? nil : ceo.latestUnread
        if navigator.fromCEO?.text != latest.map(Threads.withoutLinks) || (navigator.fromCEO?.count ?? 0) != unread {
            navigator.fromCEO = latest.map { (Threads.withoutLinks($0), unread) }
        }
        renderTitle()
    }

    private func renderTitle() {
        guard store.counts != shownCounts || unread != shownUnread else { return }
        shownCounts = store.counts
        shownUnread = unread
        let (title, tip) = Self.title(for: store.counts, unread: unread)
        statusItem.button?.attributedTitle = title
        // The green and grey PR icons already say what this is; keep the plain icon only when there's nothing to count.
        statusItem.button?.image = title.length > 0 ? nil : Self.baseIcon
        statusItem.button?.toolTip = tip
    }

    private static let baseIcon: NSImage? = {
        let image = NSImage(systemSymbolName: "arrow.triangle.pull", accessibilityDescription: "Pull requests")
        image?.isTemplate = true
        return image
    }()

    /// PR counts use the same icons as the PR rows in the panel; agents only show up here when one needs you.
    static func title(for c: Store.Counts, unread: Int = 0) -> (NSAttributedString, String) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let title = NSMutableAttributedString()
        var tips: [String] = []

        func add(_ indicator: Indicator, _ count: Int, _ one: String, _ many: String, image custom: NSImage? = nil, tip: String? = nil) {
            guard count > 0 else { return }
            // Two palette colors, so the ✗ or pencil inside the circle stays visible like in the panel;
            // with one color the whole symbol fills in and reads as a plain dot.
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
                .applying(.init(paletteColors: indicator.hasGlyph ? [.white, indicator.nsColor] : [indicator.nsColor]))
            if let image = custom ?? NSImage(systemSymbolName: indicator.symbol, accessibilityDescription: one)?
                .withSymbolConfiguration(config) {
                image.isTemplate = false
                let attachment = NSTextAttachment()
                attachment.image = image
                attachment.bounds = NSRect(x: 0, y: -2.5, width: image.size.width, height: image.size.height)
                title.append(NSAttributedString(string: title.length > 0 ? "   " : " "))
                title.append(NSAttributedString(attachment: attachment))
            }
            title.append(NSAttributedString(string: " \(count)", attributes: [.font: font]))
            tips.append(tip ?? "\(count) \(count == 1 ? one : many)")
        }
        if unread > 0 {
            // White on a colored capsule, so it's the one thing in the menu bar that looks like a new message.
            let badge = NSTextAttachment()
            badge.image = unreadBadge(unread)
            badge.bounds = NSRect(x: 0, y: -4, width: badge.image?.size.width ?? 0, height: badge.image?.size.height ?? 0)
            title.append(NSAttributedString(string: " "))
            title.append(NSAttributedString(attachment: badge))
            tips.append("The CEO wrote to you\(unread == 1 ? "" : " \(unread) times")")
        }
        add(.needsYou, c.needsYou, "agent needs you", "agents need you",
            tip: "Your turn: \(c.needsYou) agent\(c.needsYou == 1 ? " needs" : "s need") you")
        let running = c.agentsRunning + c.subagentsRunning
        add(.working, running, "agent running", "agents running", image: robotIcon(),
            tip: [c.agentsRunning > 0 ? "\(c.agentsRunning) agent\(c.agentsRunning == 1 ? "" : "s")" : nil,
                  c.subagentsRunning > 0 ? "\(c.subagentsRunning) subagent\(c.subagentsRunning == 1 ? "" : "s")" : nil]
                .compactMap { $0 }.joined(separator: " and ") + " running")
        add(.ready, c.ready, "PR ready for review", "PRs ready for review")
        add(.draft, c.drafts, "draft PR", "draft PRs")
        add(.failing, c.failing, "PR failing CI or with conflicts", "PRs failing CI or with conflicts")
        return (title, tips.isEmpty ? "PRBar" : tips.joined(separator: "\n"))
    }
}

/// "💬 2" on a colored capsule: how many messages the CEO wrote on its own that you haven't seen.
func unreadBadge(_ count: Int) -> NSImage {
    let text = NSAttributedString(string: "\(count)", attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold), .foregroundColor: NSColor.white,
    ])
    let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [.white]))
    let bubble = NSImage(systemSymbolName: "bubble.left.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) ?? NSImage()
    let size = NSSize(width: bubble.size.width + text.size().width + 17, height: 18)
    let image = NSImage(size: size, flipped: false) { rect in
        CEO.nsColor.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9).fill()
        bubble.draw(in: NSRect(x: 7, y: (rect.height - bubble.size.height) / 2, width: bubble.size.width, height: bubble.size.height))
        text.draw(at: NSPoint(x: 10 + bubble.size.width, y: (rect.height - text.size().height) / 2))
        return true
    }
    image.accessibilityDescription = "The CEO wrote to you, \(count) new"
    return image
}

/// A small robot head for the menu bar's running-agents count, drawn to match the adjacent symbols.
func robotIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 15, height: 15), flipped: true) { _ in
        let shape = NSBezierPath()
        shape.appendRoundedRect(NSRect(x: 6.8, y: 1.9, width: 1.4, height: 3.4), xRadius: 0.7, yRadius: 0.7)
        shape.appendRoundedRect(NSRect(x: 2.5, y: 3.6, width: 10, height: 9.4), xRadius: 1.8, yRadius: 1.8)
        shape.appendRoundedRect(NSRect(x: 0.5, y: 6.4, width: 1.5, height: 4.4), xRadius: 0.7, yRadius: 0.7)
        shape.appendRoundedRect(NSRect(x: 13, y: 6.4, width: 1.5, height: 4.4), xRadius: 0.7, yRadius: 0.7)

        // Reverse the eye paths to cut them out of the filled head.
        shape.append(NSBezierPath(ovalIn: NSRect(x: 4.45, y: 7, width: 2.1, height: 2.1)).reversed)
        shape.append(NSBezierPath(ovalIn: NSRect(x: 8.45, y: 7, width: 2.1, height: 2.1)).reversed)

        let blue = NSColor(srgbRed: 0.27, green: 0.59, blue: 0.88, alpha: 1)
        let violet = NSColor(srgbRed: 0.56, green: 0.35, blue: 0.84, alpha: 1)
        NSGradient(starting: blue, ending: violet)?.draw(in: shape, angle: 35)
        return true
    }
    image.accessibilityDescription = "Agents running"
    return image
}
