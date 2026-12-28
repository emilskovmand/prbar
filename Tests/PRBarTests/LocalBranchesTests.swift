import XCTest
@testable import PRBarCore

final class LocalBranchesTests: XCTestCase {
    private let created = "0 1 you <you@example.com> 1766000000 +0100\tbranch: Created from"
    private let commit = "1 2 you <you@example.com> 1766000100 +0100\tcommit: Fix the sync job"

    func testABranchMadeHereIsNotACopy() {
        XCTAssertFalse(LocalBranches.isOnlyACopy(log: "\(created) origin/main\n\(commit)\n", branch: "sync"))
        // Named after the commits were made on another branch.
        XCTAssertFalse(LocalBranches.isOnlyACopy(log: "\(created) HEAD\n", branch: "sync"))
        XCTAssertFalse(LocalBranches.isOnlyACopy(log: "", branch: "sync"), "its log has expired")
    }

    func testABranchCheckedOutFromGitHubIsACopyUntilYouWorkOnIt() {
        let pulled = "1 2 you <you@example.com> 1766000100 +0100\tpull: Fast-forward"
        XCTAssertTrue(LocalBranches.isOnlyACopy(log: "\(created) origin/me/sync\n\(pulled)\n", branch: "me/sync"))
        XCTAssertTrue(LocalBranches.isOnlyACopy(log: "\(created) refs/remotes/origin/me/sync\n", branch: "me/sync"))
        XCTAssertFalse(LocalBranches.isOnlyACopy(log: "\(created) origin/me/sync\n\(commit)\n", branch: "me/sync"))
    }

    func testRemoteRepos() {
        let config = """
            [remote "origin"]
            \turl = git@github.com:Acme/Shop.git
            \tfetch = +refs/heads/*:refs/remotes/origin/*
            [remote "fork"]
            \turl = https://github.com/you/shop.js
            [remote "work"]
            \turl = github-work:acme/api.git
            [url "git@github.com:"]
            \tinsteadOf = https://github.com/
            """
        XCTAssertEqual(LocalBranches.remoteRepos(inConfig: config), ["acme/shop", "you/shop.js", "acme/api"])
    }

    func testFindsBranchesThroughAWorktreeOfTheRightRepo() throws {
        let dir = try TemporaryDirectory()
        let main = dir.url.appendingPathComponent("shop").path
        let worktree = dir.url.appendingPathComponent("sync").path
        try FileManager.default.createDirectory(atPath: main, withIntermediateDirectories: true)

        func git(_ args: String...) throws {
            _ = try Shell.run(["git", "-c", "user.name=you", "-c", "user.email=you@example.com",
                               "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + args, cwd: main)
        }
        try git("init", "-q", "-b", "main")
        try git("remote", "add", "origin", "git@github.com:acme/shop.git")
        try git("commit", "-q", "--allow-empty", "-m", "Start")
        try git("worktree", "add", "-q", "-b", "me/sync", worktree)
        try git("branch", "packed")
        try git("pack-refs", "--all")
        try git("update-ref", "refs/remotes/origin/elsewhere", "HEAD")
        try git("branch", "elsewhere", "origin/elsewhere")

        let prs = [makePR(1, branch: "me/sync"), makePR(2, branch: "packed"), makePR(3, branch: "elsewhere"),
                   makePR(4, branch: "never-here"), makePR(5, repo: "acme/api", branch: "me/sync")]
        XCTAssertEqual(LocalBranches.madeHere(prs, folders: [worktree]), ["acme/shop#1", "acme/shop#2"])
        XCTAssertEqual(LocalBranches.madeHere(prs, folders: [dir.url.path]), [])
    }
}
