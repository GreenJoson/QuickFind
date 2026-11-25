import XCTest
@testable import QuickFind

final class DoubleTapCommandDetectorTests: XCTestCase {
    func testDoubleLeftCommandTriggers() {
        let d = DoubleTapCommandDetector()
        // First tap
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 55, commandPressed: true, otherModifiersPressed: false, timestamp: 1.00))
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 55, commandPressed: false, otherModifiersPressed: false, timestamp: 1.08))
        // Second tap within 400ms
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 55, commandPressed: true, otherModifiersPressed: false, timestamp: 1.22))
        XCTAssertTrue(d.handleFlagsChanged(keyCode: 55, commandPressed: false, otherModifiersPressed: false, timestamp: 1.30))
    }

    func testRightCommandDoesNotTrigger() {
        let d = DoubleTapCommandDetector()
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 54, commandPressed: true, otherModifiersPressed: false, timestamp: 1.00))
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 54, commandPressed: false, otherModifiersPressed: false, timestamp: 1.05))
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 54, commandPressed: true, otherModifiersPressed: false, timestamp: 1.15))
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 54, commandPressed: false, otherModifiersPressed: false, timestamp: 1.20))
    }

    func testCommandCDoesNotTrigger() {
        let d = DoubleTapCommandDetector()
        // User presses Cmd+C
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 55, commandPressed: true, otherModifiersPressed: false, timestamp: 1.00))
        d.handleInterruptingInput()
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 55, commandPressed: false, otherModifiersPressed: false, timestamp: 1.10))
        // Followed by a single Cmd tap
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 55, commandPressed: true, otherModifiersPressed: false, timestamp: 1.20))
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 55, commandPressed: false, otherModifiersPressed: false, timestamp: 1.25))
    }

    func testSlowTapsDoNotTrigger() {
        let d = DoubleTapCommandDetector()
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 55, commandPressed: true, otherModifiersPressed: false, timestamp: 1.00))
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 55, commandPressed: false, otherModifiersPressed: false, timestamp: 1.05))
        // 0.8s gap (> 0.4s)
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 55, commandPressed: true, otherModifiersPressed: false, timestamp: 1.85))
        XCTAssertFalse(d.handleFlagsChanged(keyCode: 55, commandPressed: false, otherModifiersPressed: false, timestamp: 1.90))
    }

    func testDoubleLeftOptionTriggersForDirectTranslation() {
        let optDetector = DoubleTapCommandDetector(targetKeyCode: DoubleTapCommandDetector.leftOptionKeyCode)
        XCTAssertFalse(optDetector.handleFlagsChanged(keyCode: 58, commandPressed: true, otherModifiersPressed: false, timestamp: 2.00))
        XCTAssertFalse(optDetector.handleFlagsChanged(keyCode: 58, commandPressed: false, otherModifiersPressed: false, timestamp: 2.07))
        XCTAssertFalse(optDetector.handleFlagsChanged(keyCode: 58, commandPressed: true, otherModifiersPressed: false, timestamp: 2.20))
        XCTAssertTrue(optDetector.handleFlagsChanged(keyCode: 58, commandPressed: false, otherModifiersPressed: false, timestamp: 2.27))
    }
}
