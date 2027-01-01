import Foundation
import PRBarCore

/// Reads from git what a branch changes. It only reads, and takes no locks the agent could run into.
enum ProofCode {
    private static func git(_ args: [String], in repo: [String]) throws -> String {
        String(decoding: try Shell.run(["git", "--no-optional-locks", "-c", "core.quotepath=off"] + repo + args, timeout: 60), as: UTF8.self)
    }

    /// The repository a folder belongs to, which stays when a worktree is removed.
    static func repository(of folder: String) -> String? {
        (try? git(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: ["-C", folder]))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The changes since `commit`, which are those in the files as they are now when there's no other commit in `to`.
    private static func diff(from commit: String, to: [String], in repo: [String]) throws -> String {
        try git(["diff", "-U0", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames", "--full-index", "--src-prefix=a/", "--dst-prefix=b/", commit] + to, in: repo)
    }

    private static func changes(_ base: String?, _ target: String, _ commits: [String], in repo: [String]) throws -> CodeState {
        var from: String?
        let named = base.map { $0.contains("/") ? [$0] : ["origin/\($0)", $0] } ?? []
        for candidate in named + ["origin/HEAD", "origin/main", "origin/master"] where from == nil {
            from = try? git(["merge-base", candidate, target], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let from, !from.isEmpty else { throw Shell.Failure(description: "No branch to compare with") }
        var state = CodeState(diff: try diff(from: from, to: commits, in: repo))
        state.start = from
        return state
    }

    /// What a commit changes, compared with where its branch left `base`.
    static func state(of commit: String, base: String?, repository: String) -> CodeState? {
        try? changes(base, commit, [commit], in: ["--git-dir", repository])
    }

    /// What the files in a folder change as they are now, also when that isn't committed.
    static func state(of folder: String, base: String?) -> CodeState? {
        let repo = ["-C", folder]
        guard let root = try? git(["rev-parse", "--show-toplevel"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines),
              var state = try? changes(base, "HEAD", [], in: ["-C", root]),
              let untracked = try? git(["ls-files", "--others", "--exclude-standard", "-z"], in: ["-C", root]) else { return nil }
        for path in untracked.split(separator: "\0") {
            let file = URL(fileURLWithPath: root).appendingPathComponent(String(path))
            // A dump or a recording isn't part of the work.
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 2_000_000, let content = try? Data(contentsOf: file) else { continue }
            state.add(untracked: String(path), content)
        }
        return state
    }

    /// Whether the work in a folder is another than it was, also when it went straight into the base branch since.
    static func differs(_ now: CodeState, from before: CodeState, in folder: String) -> Bool {
        guard before.differs(from: now) else { return false }
        guard let start = before.start, let missing = before.missing(from: now),
              let all = try? CodeState(diff: diff(from: start, to: [], in: ["-C", folder])) else { return true }
        return missing.contains { all.files[$0] != before.files[$0] }
    }
}
