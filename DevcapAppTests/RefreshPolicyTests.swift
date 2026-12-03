import XCTest
@testable import DevcapApp

final class RefreshPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testDataOlderThanTheThresholdIsRefreshed() {
        let last = now.addingTimeInterval(-121)

        XCTAssertTrue(RefreshPolicy.shouldRefreshOnOpen(lastRefresh: last, isLoading: false, now: now))
    }

    func testRecentDataIsKept() {
        let last = now.addingTimeInterval(-30)

        XCTAssertFalse(RefreshPolicy.shouldRefreshOnOpen(lastRefresh: last, isLoading: false, now: now))
    }

    func testExactlyTheThresholdIsStale() {
        let last = now.addingTimeInterval(-RefreshPolicy.staleAfter)

        XCTAssertTrue(RefreshPolicy.shouldRefreshOnOpen(lastRefresh: last, isLoading: false, now: now))
    }

    func testClockMovedBackwardsCountsAsStale() {
        let last = now.addingTimeInterval(900)

        XCTAssertTrue(RefreshPolicy.shouldRefreshOnOpen(lastRefresh: last, isLoading: false, now: now))
    }

    func testNoRefreshWhileAScanRuns() {
        let last = now.addingTimeInterval(-3600)

        XCTAssertFalse(RefreshPolicy.shouldRefreshOnOpen(lastRefresh: last, isLoading: true, now: now))
    }

    func testNeverRefreshedDataIsRefreshed() {
        XCTAssertTrue(RefreshPolicy.shouldRefreshOnOpen(lastRefresh: nil, isLoading: false, now: now))
    }
}
