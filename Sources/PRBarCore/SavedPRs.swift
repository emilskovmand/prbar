import Foundation

/// Where the PRs known to be worked on from this machine are kept between launches.
package struct SavedPRs {
    let load: () -> [String]
    let save: ([String]) -> Void

    #if os(macOS)
    package static let standard = defaults(.standard)

    static func defaults(_ defaults: UserDefaults) -> SavedPRs {
        let key = "localPRs"
        return SavedPRs(load: { defaults.stringArray(forKey: key) ?? [] }, save: { defaults.set($0, forKey: key) })
    }
    #else
    /// Not UserDefaults: saving to it crashes in a Linux binary that has Swift's libraries built in.
    /// This is in ~/.local/share on Linux and in AppData\Local on Windows.
    package static let standard = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        .map { file($0.appendingPathComponent("prbar/local-prs.json")) }
    #endif

    static func file(_ url: URL) -> SavedPRs {
        SavedPRs(
            load: { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [] },
            save: { keys in
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? JSONEncoder().encode(keys).write(to: url, options: .atomic)
            }
        )
    }
}
