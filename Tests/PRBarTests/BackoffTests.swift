import XCTest
@testable import PRBarCore

final class BackoffTests: XCTestCase {
    func testDoublesFromTheRetryUpToTheCapAndResets() {
        var backoff = Backoff(interval: 45, retry: 5, maxDelay: 45)
        XCTAssertEqual(backoff.delay, 45)
        var delays: [TimeInterval] = []
        for _ in 0..<5 { backoff.failed(); delays.append(backoff.delay) }
        XCTAssertEqual(delays, [5, 10, 20, 40, 45])
        backoff.succeeded()
        XCTAssertEqual(backoff.delay, 45)
        for _ in 0..<100 { backoff.failed() }
        XCTAssertEqual(backoff.delay, 45)
    }
}
