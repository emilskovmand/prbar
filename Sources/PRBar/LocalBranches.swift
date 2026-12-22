import Foundation

/// Finds the PRs whose branch was made in a git checkout on this Mac, for PRs no chat is linked to.
/// Reads git's own files, since running `git` for every PR and checkout would be slow.
enum LocalBranches {
    /// Keys of the PRs whose branch was made in one of the checkouts that `folders` are in.
    static func madeHere(_ prs: [PullRequest], folders: Set<String>) -> Set<String> {
        var keys = Set<String>()

        for git in Set(folders.compactMap(gitDirectory(containing:))) {
            let config = (try? String(contentsOf: git.appendingPathComponent("config"), encoding: .utf8)) ?? ""
            let repos = remoteRepos(inConfig: config)
            let candidates = prs.filter { repos.contains($0.repo.lowercased()) }
            guard !candidates.isEmpty else { continue }

            let packed = (try? String(contentsOf: git.appendingPathComponent("packed-refs"), encoding: .utf8)) ?? ""
            let packedRefs = Set(packed.split(separator: "\n").compactMap { $0.split(separator: " ").last })

            for pr in candidates {
                let ref = "refs/heads/\(pr.headRef)"
                let exists = packedRefs.contains(Substring(ref))
                    || FileManager.default.fileExists(atPath: git.appendingPathComponent(ref).path)
                guard exists else { continue }
                let log = (try? String(contentsOf: git.appendingPathComponent("logs/\(ref)"), encoding: .utf8)) ?? ""
                if !isOnlyACopy(log: log, branch: pr.headRef) { keys.insert(pr.key) }
            }
        }
        return keys
    }

    /// Whether the branch was only checked out from GitHub, to look at or test work done elsewhere: its
    /// log starts at the remote's copy of it and nothing was committed since. Git drops log entries after
    /// 90 days; a branch without a log counts as made here.
    static func isOnlyACopy(log: String, branch: String) -> Bool {
        // "<old> <new> <name> <email> <time>\t<message>"
        let messages = log.split(separator: "\n").compactMap { (line: Substring) -> Substring? in
            line.firstIndex(of: "\t").map { line[line.index(after: $0)...] }
        }
        guard let first = messages.first else { return false }

        let fromRemote = first.hasPrefix("branch: Created from ") && first.hasSuffix("/\(branch)")
            || first.hasPrefix("fetch") || first.hasPrefix("clone:")
        let work = ["commit", "rebase", "cherry-pick", "revert", "am:"]
        return fromRemote && !messages.contains { message in work.contains { message.hasPrefix($0) } }
    }

    /// The repos a git config's remotes point at, as lowercase "owner/name". The host isn't checked,
    /// because an SSH alias can stand in for github.com.
    static func remoteRepos(inConfig config: String) -> Set<String> {
        let pattern = #"(?m)^\s*url\s*=\s*\S*[:/]([^/:\s]+/[^/\s]+?)(?:\.git)?/?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let matches = regex.matches(in: config, range: NSRange(config.startIndex..., in: config))
        return Set(matches.compactMap { Range($0.range(at: 1), in: config).map { config[$0].lowercased() } })
    }

    /// The `.git` folder that holds the branches of the checkout `path` is in; a worktree shares its main
    /// checkout's.
    private static func gitDirectory(containing path: String) -> URL? {
        var dir = URL(fileURLWithPath: path).standardizedFileURL
        while dir.path != "/" {
            let git = dir.appendingPathComponent(".git")
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: git.path, isDirectory: &isDir) {
                if isDir.boolValue { return git }
                guard let link = try? String(contentsOf: git, encoding: .utf8), link.hasPrefix("gitdir: "),
                      let end = link.range(of: "/worktrees/", options: .backwards) else { return nil }
                return URL(fileURLWithPath: String(link[..<end.lowerBound].dropFirst("gitdir: ".count)))
            }
            dir.deleteLastPathComponent()
        }
        return nil
    }
}
