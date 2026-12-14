import AppKit
import ApplicationServices
import os

/// Opens an agent's chat where it lives: the iTerm/Terminal tab of a running CLI session, a new
/// iTerm tab (or Terminal window) or Claude Desktop for a finished one, Codex, T3 Code, Antigravity, or claude.ai.
enum ChatOpener {

    /// Where `open` will take the user, for tooltips.
    static func destination(for agent: Agent) -> String {
        switch agent.kind {
        case .codex: return "Opens in Codex"
        case .t3: return "Opens in T3 Code"
        case .antigravity: return agent.searchTitle == nil ? "Opens Antigravity" : "Opens in Antigravity"
        case .cloud: return usesClaudeDesktop ? "Opens in Claude Desktop" : "Opens on claude.ai"
        case .local:
            if agent.running { return agent.hostApp?.lastPathComponent == "Claude.app" ? "Opens in Claude Desktop" : "Switches to its terminal tab" }
            return agent.source == "Desktop" ? "Opens in Claude Desktop" : "Resumes in a new terminal tab"
        }
    }

    /// The last chat opened and when, so a double click doesn't resume the same chat twice.
    private static var lastOpened: (id: String, at: Date)?
    private static let repeatWindow: TimeInterval = 2

    static func open(_ agent: Agent) {
        if let last = lastOpened, last.id == agent.id, Date().timeIntervalSince(last.at) < repeatWindow { return }
        lastOpened = (agent.id, Date())
        switch agent.kind {
        case .cloud where usesClaudeDesktop:
            // Desktop routes claude://claude.ai/code/<id> to the session's Code view.
            if let url = URL(string: "claude://claude.ai/code/\(agent.id)") { openLink(url) }
        case .t3:
            if let url = agent.openURL { openLink(url, otherwise: T3Agents.hostedURL(for: url)) }
        case .codex, .cloud:
            if let url = agent.openURL { openLink(url) }
        case .antigravity:
            openInAntigravity(agent)
        case .local:
            if agent.running {
                focusRunning(agent)
            } else if agent.source == "Desktop" {
                // Started in Claude Desktop, so that's where this user works.
                openInDesktop(agent)
            } else {
                resumeInTerminal(agent)
            }
        }
    }

    /// Claude Desktop is installed and has been used on this Mac (it creates its data folder on first run).
    static var usesClaudeDesktop: Bool {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil else { return false }
        let data = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Claude")
        return FileManager.default.fileExists(atPath: data.path)
    }

    // MARK: Links

    /// Opens an app's link to the chat, letting that app come forward: since macOS 14 an app may only
    /// activate itself when the active app yields to it. With no app for the link, `otherwise` opens.
    private static func openLink(_ url: URL, otherwise fallback: URL? = nil) {
        guard let handler = NSWorkspace.shared.urlForApplication(toOpen: url) else {
            log.notice("No app opens \(url.scheme ?? "-", privacy: .public) links")
            if let fallback { NSWorkspace.shared.open(fallback) }
            return
        }
        if let id = Bundle(url: handler)?.bundleIdentifier { NSApp.yieldActivation(toApplicationWithBundleIdentifier: id) }
        NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { log.error("Opening a \(url.scheme ?? "-", privacy: .public) link failed: \(error, privacy: .public)") }
        }
    }

    // MARK: Running sessions

    private static func focusRunning(_ agent: Agent) {
        let app = agent.hostApp?.lastPathComponent
        // Since macOS 14 an app may only activate itself when the active app yields to it.
        if let id = agent.hostApp.flatMap({ Bundle(url: $0)?.bundleIdentifier }) { NSApp.yieldActivation(toApplicationWithBundleIdentifier: id) }
        // Anything else (Cursor, VS Code, Ghostty…), or a tab that's gone: bring the app forward.
        let bringForward = {
            if app == "Claude.app" { openInDesktop(agent) } else if let host = agent.hostApp { NSWorkspace.shared.open(host) }
        }
        let script: String? = switch (agent.tty, app) {
        case let (tty?, "iTerm.app"): iTermSelect(tty: tty)
        case let (tty?, "Terminal.app"): terminalSelect(tty: tty)
        default: nil
        }
        guard let script else { bringForward(); return }
        runAppleScript(script) { found in if !found { bringForward() } }
    }

    /// Activation finishes after the script, and iTerm then sometimes puts its previous window back in
    /// front, so the tab is selected again until iTerm reports it as the current session.
    private static func iTermSelect(tty: String) -> String {
        """
        tell application "iTerm2"
            with timeout of 5 seconds
                activate
                repeat 10 times
                    set found to false
                    repeat with w in windows
                        repeat with t in tabs of w
                            repeat with s in sessions of t
                                if tty of s is "\(escape(tty))" then
                                    select w
                                    select t
                                    select s
                                    set found to true
                                    exit repeat
                                end if
                            end repeat
                            if found then exit repeat
                        end repeat
                        if found then exit repeat
                    end repeat
                    if not found then return false
                    delay 0.1
                    if frontmost and tty of current session of current window is "\(escape(tty))" then return true
                end repeat
                return true
            end timeout
        end tell
        """
    }

    private static func terminalSelect(tty: String) -> String {
        """
        tell application "Terminal"
            with timeout of 5 seconds
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(escape(tty))" then
                            set selected of t to true
                            set index of w to 1
                            activate
                            return true
                        end if
                    end repeat
                end repeat
            end timeout
        end tell
        return false
        """
    }

    // MARK: Ended sessions

    /// Claude Desktop imports the CLI transcript and opens it in its Code tab.
    private static func openInDesktop(_ agent: Agent) {
        var components = URLComponents()
        components.scheme = "claude"
        components.host = "resume"
        components.queryItems = [URLQueryItem(name: "session", value: agent.id)]
        if let url = components.url { NSWorkspace.shared.open(url) }
    }

    private static func resumeInTerminal(_ agent: Agent) {
        guard let cmd = agent.resumeCommand else { return }
        let iTermInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2") != nil
        let script = iTermInstalled
            ? """
              tell application "iTerm2"
                  with timeout of 10 seconds
                      activate
                      if (count of windows) is 0 then
                          set w to (create window with default profile)
                      else
                          set w to current window
                          tell w to create tab with default profile
                      end if
                      tell current session of w to write text "\(escape(cmd))"
                  end timeout
              end tell
              return true
              """
            : """
              tell application "Terminal"
                  with timeout of 10 seconds
                      activate
                      do script "\(escape(cmd))"
                  end timeout
              end tell
              return true
              """
        runAppleScript(script)
    }

    // MARK: Antigravity

    private static let antigravityID = "com.google.antigravity"
    /// `log show --predicate 'subsystem == "dk.blissbudget.prbar"'` shows how far opening a chat got.
    private static let log = Logger(subsystem: "dk.blissbudget.prbar", category: "chat")
    private static var askedForAccessibility = false

    /// Antigravity has no link to a single conversation, so this brings it forward and picks the chat in
    /// its own search: ⌘P, then "conversations:" and the title, then Return. Typing needs Accessibility
    /// permission, which is asked for the first time; without it Antigravity just comes forward as it was.
    private static func openInAntigravity(_ agent: Agent) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: antigravityID) else { return }
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: antigravityID)
        NSWorkspace.shared.open(app)
        guard let title = agent.searchTitle else { return }
        let prompt = !askedForAccessibility
        askedForAccessibility = true
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        log.notice("Antigravity chat: trusted=\(trusted, privacy: .public) postEvents=\(CGPreflightPostEventAccess(), privacy: .public) prompted=\(prompt, privacy: .public) frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-", privacy: .public)")
        guard trusted else {
            // macOS asks only once: if PRBar is listed but its switch belongs to an older build, it
            // doesn't ask at all. From the second try, show the list so it can be switched off and on.
            if !prompt, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            return
        }

        // Each step waits for Antigravity to be in front, and stops if something else comes forward,
        // so the keys never land in another app.
        let steps: [(delay: TimeInterval, run: () -> Void)] = [
            (0.3, { releaseKeyboard() }),
            (0.2, { pressKey(0x23, flags: .maskCommand) }),   // ⌘P: the search palette
            (0.4, { typeText("conversations:") }),            // switches it to conversations
            (0.3, { typeText(title) }),
            (1.2, { pressKey(0x24) }),                        // Return, once the search has answered
        ]
        func run(_ i: Int, waited: TimeInterval) {
            guard i < steps.count else { log.notice("Antigravity chat: all steps ran"); return }
            let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == antigravityID
            if i == 0 && !frontmost {
                // Still launching or activating.
                if waited < 5 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { run(0, waited: waited + 0.1) } }
                else { log.notice("Antigravity chat: Antigravity never came to the front") }
                return
            }
            guard frontmost else { log.notice("Antigravity chat: stopped before step \(i, privacy: .public), Antigravity left the front"); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + steps[i].delay) {
                let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-"
                guard front == antigravityID else {
                    log.notice("Antigravity chat: stopped at step \(i, privacy: .public), \(front, privacy: .public) is in front")
                    return
                }
                log.notice("Antigravity chat: step \(i, privacy: .public), PRBar key window: \(NSApp.keyWindow != nil, privacy: .public)")
                steps[i].run()
                run(i + 1, waited: 0)
            }
        }
        run(0, waited: 0)
    }

    /// The panel takes key focus when clicked without making PRBar active, so with Antigravity already
    /// in front the keys would go to the panel. Ordering it out hands the keyboard back to Antigravity;
    /// it comes back at once, without taking key focus.
    private static func releaseKeyboard() {
        guard !NSApp.isActive, let panel = NSApp.keyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    private static func pressKey(_ code: CGKeyCode, flags: CGEventFlags = []) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    /// Types `text` as characters, whatever the keyboard layout.
    private static func typeText(_ text: String) {
        for ch in text {
            let units = Array(String(ch).utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    // MARK: AppleScript

    private static let scriptQueue = DispatchQueue(label: "prbar.chat-script")

    /// Runs the script in `osascript` off the main thread, one at a time, so a busy or hung terminal
    /// can't freeze the panel, and stops it after `limit`. `done` gets whether it returned true, on
    /// the main thread. The first run asks for Automation permission.
    private static func runAppleScript(_ source: String, limit: TimeInterval = 15, done: @escaping (Bool) -> Void = { _ in }) {
        scriptQueue.async {
            var ok = false
            do {
                let out = try Shell.run(["osascript", "-e", source], timeout: limit)
                ok = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "true"
            } catch {
                log.error("AppleScript failed: \(String(describing: error), privacy: .public)")
            }
            DispatchQueue.main.async { done(ok) }
        }
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
