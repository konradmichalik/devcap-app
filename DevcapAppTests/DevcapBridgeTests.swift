import XCTest
@testable import DevcapApp

final class DevcapBridgeTests: XCTestCase {
    private func failureMessage(_ result: Result<[ProjectLog], ScanFailure>) -> String? {
        if case .failure(let failure) = result { return failure.message }
        return nil
    }

    func testSuccessEnvelopeYieldsProjects() {
        let result = DevcapBridge.decode(#"{"ok":true,"projects":[]}"#)

        XCTAssertEqual(try? result.get().count, 0)
    }

    func testFailureEnvelopeKeepsTheMessage() {
        let result = DevcapBridge.decode(#"{"ok":false,"error":"Unknown period: fortnight"}"#)

        XCTAssertEqual(failureMessage(result), "Unknown period: fortnight")
    }

    func testUndecodableJSONIsAFailureNotAnEmptyResult() {
        guard case .failure(let failure) = DevcapBridge.decode(#"[{"unexpected":1}]"#) else {
            return XCTFail("expected a failure")
        }

        XCTAssertTrue(failure.message.hasPrefix("The scan result could not be read"))
    }

    func testOkWithoutProjectsIsAFailure() {
        guard case .failure = DevcapBridge.decode(#"{"ok":true}"#) else {
            return XCTFail("expected a failure")
        }
    }

    func testMissingFolderNamesTheFolder() {
        let result = DevcapBridge.scan(path: "/nonexistent/devcap-test-folder", period: "today", author: nil)

        XCTAssertEqual(failureMessage(result), "The scan folder /nonexistent/devcap-test-folder does not exist.")
    }
}
