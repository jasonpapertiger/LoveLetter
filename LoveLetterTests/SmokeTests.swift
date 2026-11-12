import XCTest
@testable import LoveLetter

final class SmokeTests: XCTestCase {
    func testHostRunsInMemory() {
        XCTAssertTrue(LaunchMode.current.inMemory)
    }
}
