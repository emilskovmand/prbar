import AppKit
import ImageIO
import PRBarCore

/// What each agent is working on, for the cards in the Agents window.
final class AgentWork: ObservableObject {
    /// By agent id.
    @Published private(set) var summaries: [String: T3Work.Summary] = [:]
    /// The thread you looked at last in T3 Code.
    @Published private(set) var lastViewed: OpenChat?

    private let work = T3Work()
    private let queue = DispatchQueue(label: "prbar.work", qos: .userInitiated)
    private var refreshing = false
    /// Told how requests that were open here have been closed.
    var answers: Answers?

    init(summaries: [String: T3Work.Summary] = [:]) {
        self.summaries = summaries
    }

    func summary(of agent: Agent) -> T3Work.Summary {
        // Agents outside T3 Code only have what their own session says.
        summaries[agent.id] ?? T3Work.Summary(latest: agent.detail)
    }

    func refresh(_ agents: [Agent]) {
        guard !refreshing else { return }
        refreshing = true
        let ids = agents.filter { $0.kind == .t3 && $0.id.hasPrefix("t3:") }.map { String($0.id.dropFirst(3)) }
        let open = summaries.values.flatMap(\.questions).map(\.id)
        queue.async { [weak self, work] in
            let read = try? work.summaries(ids)
            let viewed = try? work.lastViewed()
            // Questions that were open a moment ago: how they were answered.
            let still = Set((read ?? [:]).values.flatMap(\.questions).map(\.id))
            var closed: [String: [String: QuestionAnswer]] = [:]
            if read != nil { for id in open where !still.contains(id) { if let answers = try? work.answers(to: id) { closed[id] = answers } } }
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshing = false
                for (id, given) in closed { self.answers?.closed(id, with: given) }
                if let viewed, viewed != self.lastViewed { self.lastViewed = viewed }
                // T3's database can be busy for a moment; the last answer stays.
                guard let read else { return }
                let byAgent = Dictionary(uniqueKeysWithValues: read.map { ("t3:\($0.key)", $0.value) })
                if byAgent != self.summaries { self.summaries = byAgent }
            }
        }
    }
}

/// Screenshots scaled down to the size they're shown at, off the main thread.
enum ShotImages {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 120
        return cache
    }()

    static func cached(_ shot: T3Work.Shot, pixels: Int) -> NSImage? { cache.object(forKey: key(shot, pixels)) }

    static func load(_ shot: T3Work.Shot, pixels: Int) async -> NSImage? {
        if let image = cached(shot, pixels: pixels) { return image }
        return await Task.detached(priority: .userInitiated) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
            ]
            guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: shot.path) as CFURL, nil),
                  let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let image = NSImage(cgImage: scaled, size: .zero)
            cache.setObject(image, forKey: key(shot, pixels))
            return image
        }.value
    }

    private static func key(_ shot: T3Work.Shot, _ pixels: Int) -> NSString { "\(pixels) \(shot.id)" as NSString }
}
