import XCTest
@testable import PRBar

final class GitHubTests: XCTestCase {
    private func review(_ pr: PullRequest, requested: Date? = nil, reviewedAt: Date? = nil, commit: String? = nil) -> ReviewPR {
        ReviewPR(pr: pr, requestedAt: requested, myReview: "APPROVED", myReviewAt: reviewedAt, myReviewCommit: commit)
    }

    func testNewCommitsComparesTheReviewedCommitWithTheHead() {
        let now = Date()
        // Rebased after the review: the commit date is older than the review, but the head moved.
        let rebased = makePR(1, lastCommitAt: now.addingTimeInterval(-3600), headSha: "new")
        XCTAssertTrue(review(rebased, reviewedAt: now, commit: "old").hasNewCommits)
        // Reviewed the head: nothing new, even if the commit's date is after the review.
        let same = makePR(2, lastCommitAt: now, headSha: "abc")
        XCTAssertFalse(review(same, reviewedAt: now.addingTimeInterval(-60), commit: "abc").hasNewCommits)
        // Without commit ids, the dates decide.
        XCTAssertTrue(review(makePR(3, lastCommitAt: now), reviewedAt: now.addingTimeInterval(-60)).hasNewCommits)
        XCTAssertFalse(review(makePR(4, lastCommitAt: now.addingTimeInterval(-120)), reviewedAt: now).hasNewCommits)
    }

    func testReviewQueueIsSortedAndUpdatedSkipsRequests() {
        let now = Date()
        let requested = [
            review(makePR(1), requested: now.addingTimeInterval(-60)),
            review(makePR(2), requested: nil),
            review(makePR(3), requested: now.addingTimeInterval(-7200)),
        ]
        let reviewed = [
            review(makePR(10, lastCommitAt: now.addingTimeInterval(-500), headSha: "b"), commit: "a"),
            review(makePR(11, lastCommitAt: now.addingTimeInterval(-10), headSha: "b"), commit: "a"),
            review(makePR(12, headSha: "same"), commit: "same"),
            review(makePR(1, headSha: "b"), commit: "a"),
        ]
        let queue = GitHub.sortedReviewQueue(requested: requested, reviewed: reviewed)
        XCTAssertEqual(queue.requested.map(\.pr.number), [3, 1, 2], "longest waiting first, unknown last")
        XCTAssertEqual(queue.updated.map(\.pr.number), [11, 10], "newest commit first, no requests, no unchanged")
    }

    func testParsesThePullRequestFields() throws {
        let node: [String: Any] = [
            "number": 5, "title": "Fix", "url": "https://github.com/acme/shop/pull/5", "isDraft": false,
            "headRefName": "bli-1-fix", "headRefOid": "abc123", "reviewDecision": "APPROVED", "mergeable": "MERGEABLE",
            "createdAt": "2026-10-21T10:24:41Z", "author": ["login": "you"], "repository": ["nameWithOwner": "acme/shop"],
            "reviewThreads": ["nodes": [["isResolved": false], ["isResolved": true]]],
            "commits": ["nodes": [["commit": [
                "committedDate": "2026-10-22T10:00:00Z",
                "statusCheckRollup": ["contexts": ["nodes": [
                    // An older run of the same job, cancelled by the newer one, doesn't count.
                    ["__typename": "CheckRun", "name": "test", "status": "COMPLETED", "conclusion": "CANCELLED",
                     "startedAt": "2026-10-22T10:01:00Z"],
                    ["__typename": "CheckRun", "name": "test", "status": "COMPLETED", "conclusion": "SUCCESS",
                     "startedAt": "2026-10-22T10:05:00Z"],
                    ["__typename": "CheckRun", "name": "lint", "status": "IN_PROGRESS", "startedAt": "2026-10-22T10:05:00Z"],
                    ["__typename": "StatusContext", "state": "FAILURE"],
                ]]],
            ]]]],
        ]
        let pr = try XCTUnwrap(GitHub.pullRequest(node))
        XCTAssertEqual(pr.headSha, "abc123")
        XCTAssertEqual(pr.unresolvedThreads, 1)
        XCTAssertEqual([pr.checksPassed, pr.checksFailed, pr.checksPending], [1, 1, 1])
        XCTAssertEqual(pr.ci, .failing)
        XCTAssertEqual(pr.key, "acme/shop#5")
    }

    func testErrorsSayWhatToDo() {
        XCTAssertEqual(GitHub.describe(Shell.Failure(description: "env: gh: No such file or directory", status: 127)),
                       "gh isn't installed. Install it with `brew install gh`.")
        XCTAssertEqual(GitHub.describe(Shell.Failure(description: "To get started with GitHub CLI, please run:  gh auth login", status: 4)),
                       "gh isn't logged in. Run `gh auth login`.")
        XCTAssertEqual(GitHub.describe(Shell.Failure(description: "error connecting to api.github.com", status: 1)),
                       "Can't reach GitHub (offline?); retrying.")
        XCTAssertEqual(GitHub.describe(Shell.Failure(description: "something else", status: 1)), "something else")
    }
}
