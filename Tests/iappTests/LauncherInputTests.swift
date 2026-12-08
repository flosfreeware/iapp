import XCTest
@testable import iapp

final class LauncherInputTests: XCTestCase {
    func testTypingAndDeletePreserveExpectedQuery() {
        var input = LauncherInput()
        input.append("dscird")
        input.deleteBackward()
        input.append("o")
        XCTAssertEqual(input.query, "dsciro")
        input.clear()
        XCTAssertEqual(input.query, "")
    }

    func testDeleteOnEmptyQueryIsSafe() {
        var input = LauncherInput()
        input.deleteBackward()
        XCTAssertEqual(input.query, "")
    }

    func testEscapeAndReturnHaveDedicatedImmediateActions() {
        XCTAssertEqual(LauncherKeyAction.resolve(keyCode: 53, text: nil, commandHeld: false), .dismiss)
        XCTAssertEqual(LauncherKeyAction.resolve(keyCode: 36, text: "\r", commandHeld: false), .submit)
        XCTAssertEqual(LauncherKeyAction.resolve(keyCode: 76, text: "\r", commandHeld: false), .submit)
    }

    func testCommandShortcutsAreNeverConsumedAsSearchText() {
        XCTAssertEqual(LauncherKeyAction.resolve(keyCode: 17, text: "t", commandHeld: true), .ignore)
    }

    func testTypedTextAndBackspaceAreMappedPredictably() {
        XCTAssertEqual(LauncherKeyAction.resolve(keyCode: 2, text: "d", commandHeld: false), .append("d"))
        XCTAssertEqual(LauncherKeyAction.resolve(keyCode: 51, text: nil, commandHeld: false), .deleteBackward)
    }

    func testInputHandlingHasNoNoticeableWorkPerKeystroke() {
        var input = LauncherInput()
        let startedAt = ContinuousClock.now
        for _ in 0..<10_000 {
            input.append("a")
            input.deleteBackward()
        }
        XCTAssertLessThan(startedAt.duration(to: .now), .milliseconds(100))
    }
}
