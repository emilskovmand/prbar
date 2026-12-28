import AppKit
import PRBarCore

/// Checks GitHub for a newer release tag and, for Homebrew installs, upgrades and restarts PRBar.
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle
        case updating
        case failed(String)
    }

    @Published private(set) var latest: String?
    @Published private(set) var state: State = .idle

    let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"

    /// A newer release than the one running, if any. Dev builds ("0.1.4-3-gabc") compare by their base version.
    var available: String? { Self.newer(latest, than: current) }

    static func newer(_ latest: String?, than current: String) -> String? {
        guard let latest, let a = Version(latest), let b = Version(current), a > b else { return nil }
        return latest
    }

    private var timer: Timer?
    private let tagsURL = URL(string: "https://api.github.com/repos/emilskovmand/prbar/tags?per_page=100")!
    /// A tag is pushed before the tap's formula points at it, and until then `brew upgrade` finds
    /// nothing new, so Homebrew installs offer the version the formula has.
    private static let formulaPath = "repos/emilskovmand/homebrew-tap/contents/Formula/prbar.rb"
    private let formulaURL = URL(string: "https://raw.githubusercontent.com/emilskovmand/homebrew-tap/main/Formula/prbar.rb")!

    func start() {
        check()
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func check() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let latest = isHomebrewInstall
                ? self.fetch(ghPath: Self.formulaPath, raw: true, url: self.formulaURL)
                    .flatMap { Self.formulaVersion(in: String(decoding: $0, as: UTF8.self)) }
                : self.fetch(ghPath: "repos/emilskovmand/prbar/tags?per_page=100", raw: false, url: self.tagsURL)
                    .flatMap(Self.newestTag(in:))
            // An answer that didn't come leaves what's known.
            guard let latest else { return }
            DispatchQueue.main.async { self.latest = latest }
        }
    }

    /// A logged-in gh gets GitHub's per-user rate limit. Plain requests share 60 an hour with
    /// everything else on the network, which an office network can use up.
    private func fetch(ghPath: String, raw: Bool, url: URL) -> Data? {
        let accept = raw ? ["-H", "Accept: application/vnd.github.raw"] : []
        if let data = try? Shell.run(["gh", "api"] + accept + [ghPath], timeout: 20) { return data }
        var req = URLRequest(url: url)
        if !raw { req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
        req.timeoutInterval = 20
        var result: Data?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 { result = data }
            done.signal()
        }.resume()
        done.wait()
        return result
    }

    /// The highest "v1.2.3" tag, without its "v".
    static func newestTag(in data: Data) -> String? {
        guard let tags = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return tags
            .compactMap { $0["name"] as? String }
            .compactMap { name in Version(name).map { (name, $0) } }
            .max { $0.1 < $1.1 }
            .map { String($0.0.drop { $0 == "v" }) }
    }

    /// The release a Homebrew formula installs: its `version`, else the tag in its `url`.
    static func formulaVersion(in formula: String) -> String? {
        for pattern in [#"(?m)^\s*version\s+"v?([0-9][0-9.]*)""#, #"(?m)^\s*url\s+"[^"]*/v?([0-9][0-9.]*)\.tar\.gz""#] {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: formula, range: NSRange(formula.startIndex..., in: formula)),
               let range = Range(match.range(at: 1), in: formula) {
                return String(formula[range])
            }
        }
        return nil
    }

    /// Homebrew installs upgrade in place; other builds get the release page.
    func update() {
        guard isHomebrewInstall else {
            NSWorkspace.shared.open(URL(string: "https://github.com/emilskovmand/prbar#install")!)
            return
        }
        state = .updating
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                // `brew upgrade` only auto-refreshes taps once a day, so fetch the new formula first.
                _ = try Shell.run(["brew", "update", "--quiet"], timeout: 300)
                _ = try Shell.run(["brew", "upgrade", "emilskovmand/tap/prbar"], timeout: 900)
                // Restarting into the same version would offer the same update again, in a loop.
                guard let installed = Self.installedVersion(), Self.newer(installed, than: self?.current ?? "0") != nil else {
                    throw Shell.Failure(description: "Homebrew has no newer PRBar yet; try again later")
                }
                DispatchQueue.main.async { Self.restart() }
            } catch {
                DispatchQueue.main.async { self?.state = .failed("\(error)") }
            }
        }
    }

    /// The newest PRBar Homebrew has installed, from `brew list --versions prbar` ("prbar 0.1.47 0.1.48").
    private static func installedVersion() -> String? {
        guard let out = try? Shell.run(["brew", "list", "--versions", "prbar"], timeout: 60) else { return nil }
        return String(decoding: out, as: UTF8.self).split(whereSeparator: \.isWhitespace).dropFirst()
            .compactMap { word in Version(String(word)).map { (String(word), $0) } }
            .max { $0.1 < $1.1 }?.0
    }

    /// Relaunches the newly installed version. Under `brew services`, launchd restarts the job;
    /// otherwise a new instance is opened before this one quits.
    private static func restart() {
        let label = "sh.brew.prbar"
        if ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label {
            _ = try? Shell.run(["launchctl", "kickstart", "-k", "gui/\(getuid())/\(label)"], timeout: 10)
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        let app = URL(fileURLWithPath: stableAppPath)
        NSWorkspace.shared.openApplication(at: app, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

/// A "1.2.3" version, ignoring a leading "v" and any "-suffix".
struct Version: Comparable {
    let parts: [Int]

    init?(_ string: String) {
        let core = string.drop { $0 == "v" }.split(separator: "-").first.map(String.init) ?? ""
        let parts = core.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        self.parts = parts.compactMap { $0 }
    }

    static func < (a: Version, b: Version) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }
}
