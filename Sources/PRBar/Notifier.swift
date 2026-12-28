import AppKit
import PRBarCore
import UserNotifications

let notificationsEnabledKey = "notify.enabled"

extension Changes.Kind {
    var key: String { "notify.\(rawValue)" }

    var label: String {
        switch self {
        case .agentNeedsYou: return "Agent Needs You"
        case .agentFinished: return "Agent Finished"
        case .prBroken: return "My PR Fails CI or Has Conflicts"
        case .prReviewed: return "My PR Approved or Changes Requested"
        case .reviewRequested: return "Review Requested from Me"
        }
    }

    var isOn: Bool {
        let d = UserDefaults.standard
        return (d.object(forKey: notificationsEnabledKey) as? Bool ?? true) && (d.object(forKey: key) as? Bool ?? defaultOn)
    }
}

/// Posts a macOS notification for each of the `Changes` you want to hear about.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let store: Store
    private let changes = Changes()
    private var available = false

    init(store: Store) {
        self.store = store
    }

    func start() {
        // UNUserNotificationCenter crashes outside an app bundle (e.g. `swift run`).
        guard Bundle.main.bundleIdentifier != nil else { return }
        available = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error { NSLog("PRBar: notification permission failed: \(error)") }
        }
    }

    /// Called after every store update.
    func update() {
        for change in changes.update(store) where change.kind.isOn { post(change) }
    }

    /// The same id replaces an earlier notification about the same thing instead of stacking up.
    private func post(_ change: Changes.Change) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = change.title
        content.subtitle = change.subtitle
        content.body = change.body
        content.sound = .default
        content.userInfo = ["agent": change.agent, "url": change.url].compactMapValues { $0 }
        content.threadIdentifier = change.kind.rawValue
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: change.id, content: content, trigger: nil))
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Show banners even while the panel has focus.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    /// Clicking opens the agent's chat, like its row in the panel, or the PR in the browser.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let agentID = info["agent"] as? String
        let url = (info["url"] as? String).flatMap(URL.init(string:))
        DispatchQueue.main.async { [store] in
            if let agentID, let agent = store.agents.first(where: { $0.agent.id == agentID })?.agent {
                ChatOpener.open(agent)
            } else if let url {
                Browser.open(url, activate: true)
            }
        }
        completionHandler()
    }
}

/// Opens PRBar's page in System Settings → Notifications, where macOS keeps the banner style and permission.
func openNotificationSettings() {
    let id = Bundle.main.bundleIdentifier ?? ""
    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
        NSWorkspace.shared.open(url)
    }
}
