import AppKit

/// Opens an agent's chat where it lives: the iTerm/Terminal tab of a running CLI session, a new
/// iTerm tab (or Terminal window) or Claude Desktop for a finished one, Codex, T3 Code, Antigravity, or claude.ai.
enum ChatOpener {

    /// Where `open` will take the user, for tooltips.
    static func destination(for agent: Agent) -> String {
        switch agent.kind {
        case .codex: return "Opens in Codex"
        case .t3: return "Opens in T3 Code"
        case .antigravity: return "Opens Antigravity"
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
            if let url = URL(string: "claude://claude.ai/code/\(agent.id)") { NSWorkspace.shared.open(url) }
        case .codex, .t3, .cloud:
            if let url = agent.openURL { NSWorkspace.shared.open(url) }
        case .antigravity:
            // Antigravity has no link to a conversation, so it comes forward as it was.
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.antigravity") {
                NSWorkspace.shared.open(app)
            }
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

    // MARK: Running sessions

    private static func focusRunning(_ agent: Agent) {
        let app = agent.hostApp?.lastPathComponent
        // Since macOS 14 an app may only activate itself when the active app yields to it.
        if let id = agent.hostApp.flatMap({ Bundle(url: $0)?.bundleIdentifier }) { NSApp.yieldActivation(toApplicationWithBundleIdentifier: id) }
        if let tty = agent.tty, app == "iTerm.app", runAppleScript(iTermSelect(tty: tty)) { return }
        if let tty = agent.tty, app == "Terminal.app", runAppleScript(terminalSelect(tty: tty)) { return }
        if app == "Claude.app" { openInDesktop(agent); return }
        // Anything else (Cursor, VS Code, Ghostty…): bring the app forward.
        if let host = agent.hostApp { NSWorkspace.shared.open(host) }
    }

    /// Activation finishes after the script, and iTerm then sometimes puts its previous window back in
    /// front, so the tab is selected again until iTerm reports it as the current session.
    private static func iTermSelect(tty: String) -> String {
        """
        tell application "iTerm2"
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
        end tell
        """
    }

    private static func terminalSelect(tty: String) -> String {
        """
        tell application "Terminal"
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
                  activate
                  if (count of windows) is 0 then
                      set w to (create window with default profile)
                  else
                      set w to current window
                      tell w to create tab with default profile
                  end if
                  tell current session of w to write text "\(escape(cmd))"
              end tell
              return true
              """
            : """
              tell application "Terminal"
                  activate
                  do script "\(escape(cmd))"
              end tell
              return true
              """
        _ = runAppleScript(script)
    }

    // MARK: AppleScript

    /// Returns whether the script ran and returned true. The first run asks for Automation permission.
    @discardableResult
    private static func runAppleScript(_ source: String) -> Bool {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("PRBar: AppleScript failed: \(error)") }
        return result?.booleanValue ?? false
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
