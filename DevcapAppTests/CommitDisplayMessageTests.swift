import XCTest
@testable import DevcapApp

final class CommitDisplayMessageTests: XCTestCase {
    private func commit(_ message: String, type: String?) -> Commit {
        Commit(hash: "a", message: message, commitType: type,
               timestamp: "2026-10-14T09:00:00Z", committerTimestamp: "2026-10-14T09:00:00Z",
               relativeTime: "1h ago", url: nil, diffStat: nil)
    }

    func testDetectedTypeStripsThePrefix() {
        XCTAssertEqual(commit("feat: add login", type: "feat").displayMessage, "add login")
    }

    func testScopedTypeStripsThePrefix() {
        XCTAssertEqual(commit("feat(auth): add login", type: "feat").displayMessage, "add login")
    }

    func testMessageWithoutTypeIsUnchanged() {
        XCTAssertEqual(commit("Bump to 1.2: hotfix", type: nil).displayMessage, "Bump to 1.2: hotfix")
        XCTAssertEqual(commit("WIP: login form", type: nil).displayMessage, "WIP: login form")
    }

    func testColonInsideScopeIsPartOfThePrefix() {
        XCTAssertEqual(commit("feat(a:b): add login", type: "feat").displayMessage, "add login")
    }

    func testTypedMessageWithoutPrefixIsUnchanged() {
        XCTAssertEqual(commit("fix (typo) see: issue 12", type: "fix").displayMessage, "fix (typo) see: issue 12")
        XCTAssertEqual(commit("feat add login", type: "feat").displayMessage, "feat add login")
    }

    func testEmptyBodyKeepsTheMessage() {
        XCTAssertEqual(commit("feat:", type: "feat").displayMessage, "feat:")
    }
}
