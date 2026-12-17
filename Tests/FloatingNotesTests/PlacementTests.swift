import XCTest
@testable import FloatingNotes

final class PlacementTests: XCTestCase {
    let main = CGRect(x: 0, y: 60, width: 1440, height: 810)
    let left = CGRect(x: -1200, y: 0, width: 1200, height: 800)

    func testDisconnectedDisplay() {
        let original = CGRect(x: -720, y: 100, width: 400, height: 440)
        let both = Placement(screens: [main, left], fallback: main)
        XCTAssertEqual(both.fit(original), original)
        let single = Placement(screens: [main], fallback: main)
        XCTAssertTrue(main.contains(single.fit(original)))
        XCTAssertEqual(single.fit(left), CGRect(x: 0, y: 60, width: 1200, height: 800))
    }

    func testThreeNotesAtBottomRight() {
        let layout = Placement(screens: [main], fallback: main)
        let first = CGRect(x: 1040, y: 60, width: 400, height: 440)
        let second = layout.place(first, avoiding: [first])
        let third = layout.place(second, avoiding: [first, second])
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(third, first)
        XCTAssertNotEqual(third, second)
        XCTAssertTrue(main.contains(second))
        XCTAssertTrue(main.contains(third))
    }

    func testStraddlingAndOversizedPanels() {
        let layout = Placement(screens: [main, left], fallback: main)
        let partlyLeft = CGRect(x: -300, y: 100, width: 400, height: 440)
        XCTAssertTrue(left.contains(layout.fit(partlyLeft)))
        XCTAssertEqual(layout.fit(CGRect(x: 50, y: 60, width: 1800, height: 1100)), main)
    }
}
