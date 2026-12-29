import AppKit
import PRBarCore
import SwiftUI

// The provider asks this before it passes on an answer: is the call exactly the one PRBar wants?
if let i = CommandLine.arguments.firstIndex(of: AllowedCall.flag), i + 1 < CommandLine.arguments.count {
    exit(AllowedCall.check(FileHandle.standardInput.readDataToEndOfFile(), against: URL(fileURLWithPath: CommandLine.arguments[i + 1])))
}

let app = NSApplication.shared
let delegate = AppDelegate()

if CommandLine.arguments.contains("--show-panel") {
    // From the Spotlight launcher when PRBar is already running: ask that copy to show its panel.
    DistributedNotificationCenter.default().postNotificationName(Launcher.showPanelNotification, object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

if CommandLine.arguments.contains("--dump") {
    delegate.store.dump()
    exit(0)
}

/// Renders a view to a PNG at 2x, at `size` or its own size, the way it looks in `appearance`.
func render(_ root: some View, to path: String, size: NSSize? = nil, appearance: NSAppearance.Name? = nil, settle: TimeInterval) throws {
    let view = NSHostingView(rootView: root)
    if let appearance { view.appearance = NSAppearance(named: appearance) }
    view.frame.size = size ?? view.fittingSize
    view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(settle))  // let async work and the content height settle
    view.frame.size = size ?? view.fittingSize
    view.layoutSubtreeIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

func renderPanel(to path: String, appearance: NSAppearance.Name? = nil, rounded: Bool = false, settle: TimeInterval) throws {
    let panel = PanelView(store: delegate.store, updater: delegate.updater, focus: delegate.focus, navigator: delegate.navigator)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: rounded ? 12 : 0, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: rounded ? 12 : 0, style: .continuous).strokeBorder(Color.primary.opacity(rounded ? 0.15 : 0)))
    try render(panel, to: path, appearance: appearance, settle: settle)
}

func renderAgents(_ ceo: CEO, _ work: AgentWork, to path: String, appearance: NSAppearance.Name? = nil, settle: TimeInterval) throws {
    let view = AgentsView(store: delegate.store, work: work, ceo: ceo)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
    try render(view, to: path, size: NSSize(width: 1440, height: 900), appearance: appearance, settle: settle)
}

if let i = CommandLine.arguments.firstIndex(of: "--demo-screenshots"), i + 1 < CommandLine.arguments.count {
    // `PRBar --demo-screenshots docs`: the README images, both tabs and the Agents window in dark and light, from made-up data.
    let dir = CommandLine.arguments[i + 1]
    let defaults = UserDefaults.standard
    let saved = (defaults.string(forKey: "tab"), defaults.string(forKey: "collapsedSections"))
    defaults.removeObject(forKey: "collapsedSections")
    delegate.store.loadDemo()
    for tab in ["mine", "review"] {
        defaults.set(tab, forKey: "tab")
        for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            try renderPanel(to: "\(dir)/panel-\(tab)-\(name).png", appearance: appearance, rounded: true, settle: 0.5)
        }
    }
    let ceo = CEO(file: nil, chat: Demo.ceoChat)
    let shots = FileManager.default.temporaryDirectory.appendingPathComponent("prbar-demo-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
    let work = AgentWork(summaries: try MainActor.assumeIsolated { try Demo.work(in: shots) })
    for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
        try renderAgents(ceo, work, to: "\(dir)/agents-\(name).png", appearance: appearance, settle: 0.5)
    }
    try FileManager.default.removeItem(at: shots)
    defaults.set(saved.0, forKey: "tab")
    defaults.set(saved.1, forKey: "collapsedSections")
    exit(0)
}

if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    // Render the panel to a PNG, for checking the layout without clicking the menu bar.
    delegate.store.loadOnce()
    delegate.updater.check()
    try renderPanel(to: CommandLine.arguments[i + 1], settle: 3)

    let ceo = CEO()
    let work = AgentWork()
    work.refresh(delegate.store.agents.map(\.agent))
    try renderAgents(ceo, work, to: CommandLine.arguments[i + 1].replacingOccurrences(of: ".png", with: "-agents.png"), settle: 3)

    // The menu bar title too, on a dark strip like the menu bar.
    let (title, _) = AppDelegate.title(for: delegate.store.counts)
    let size = NSSize(width: title.size().width + 20, height: 24)
    let bar = NSImage(size: size, flipped: false) { rect in
        NSColor(white: 0.12, alpha: 1).setFill()
        rect.fill()
        let m = NSMutableAttributedString(attributedString: title)
        m.addAttribute(.foregroundColor, value: NSColor.white, range: NSRange(location: 0, length: m.length))
        m.draw(at: NSPoint(x: 10, y: (rect.height - title.size().height) / 2))
        return true
    }
    if let tiff = bar.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1].replacingOccurrences(of: ".png", with: "-bar.png")))
    }
    exit(0)
}

app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
