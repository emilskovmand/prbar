import PRBarCore
import SwiftUI

/// The made-up CEO chat and screenshots for the README images of the Agents window.
extension Demo {
    static let ceoChat: CEO.Chat = {
        let contents: [CEO.Entry.Content] = [
            .you("Get the sync fix merge-ready first. Pause the CSV export until it's in."),
            .action(CEO.Action(kind: .sent, target: "Fix flaky inventory sync")),
            .action(CEO.Action(kind: .stopped, target: "Export orders as CSV")),
            .action(CEO.Action(kind: .started, target: "Review the sync fix")),
            .reply("""
                Done. **Fix flaky inventory sync** now has the merge conflict and the failing check as its next task, \
                and a new thread reviews the fix.

                Apple Pay is waiting on you: should the button go above or below the card form?
                """),
        ]
        var entries = contents.map { CEO.Entry(content: $0) }
        let news = CEO.Entry(content: .reply("**Gift card balance API** finished the checkout page. Look at the screenshot, and tell me if it can go to review."),
                             at: Date(timeIntervalSinceNow: -120), unprompted: true)
        entries.append(news)
        return CEO.Chat(entries: entries, started: ["t3:review"], unread: [news.id])
    }()

    /// What the agents are working on, with drawn screenshots saved in `folder`.
    @MainActor static func work(in folder: URL) throws -> [String: T3Work.Summary] {
        func shot(_ name: String, ago: TimeInterval, _ screen: DemoScreen) throws -> [T3Work.Shot] {
            let file = folder.appendingPathComponent("\(name).png")
            let renderer = ImageRenderer(content: screen)
            renderer.scale = 2
            guard let tiff = renderer.nsImage?.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return [] }
            try png.write(to: file)
            return [T3Work.Shot(path: file.path, at: Date(timeIntervalSinceNow: -ago))]
        }
        return try [
            "Apple Pay checkout": T3Work.Summary(
                shots: shot("checkout", ago: 200, DemoScreen(title: "Checkout", rows: ["Card number", "Expiry date", "Name on card"], button: "Pay $48.00", phone: true)),
                questions: [QuestionSet(id: "demo", threadID: "demo", title: "Apple Pay checkout", questions: [
                    .init(id: "1", text: "Should the Apple Pay button go above or below the card form?",
                          options: [.init(label: "Above (Recommended)", description: "Most people with a wallet use it."), .init(label: "Below")]),
                ], isRequest: true)]),
            "Gift card balance API": T3Work.Summary(
                shots: shot("gift-card", ago: 45, DemoScreen(title: "Gift card", rows: ["Balance: $25.00", "Expires in 11 months"], button: "Use on this order", phone: false))),
            "Export orders as CSV": T3Work.Summary(
                shots: shot("export", ago: 300, DemoScreen(title: "Orders", rows: ["#1042  Ready to ship", "#1041  Shipped", "#1040  Shipped"], button: "Export CSV", phone: false))),
            "Fix flaky inventory sync": T3Work.Summary(
                latest: "The race is in the retry path: two workers can claim the same batch. Writing a test that reproduces it before I change the lock."),
            "t3:review": T3Work.Summary(latest: "Reading the diff on #418. The lock now covers the retry too, so I'm checking what happens when a worker dies while it holds it."),
        ]
    }
}

/// A made-up app screen that stands in for an agent's screenshot.
struct DemoScreen: View {
    let title: String
    let rows: [String]
    let button: String
    let phone: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 22, weight: .bold))
            ForEach(rows, id: \.self) { row in
                Text(row)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(white: 0.35))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(11)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.95)))
            }
            Spacer(minLength: 0)
            Text(button)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: phone ? .infinity : 180)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color(red: 0.15, green: 0.36, blue: 0.85)))
        }
        .padding(22)
        .frame(width: phone ? 250 : 560, height: phone ? 440 : 340)
        .background(Color.white)
        .foregroundStyle(.black)
    }
}
