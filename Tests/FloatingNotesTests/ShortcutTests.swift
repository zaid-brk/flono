import AppKit
import XCTest
@testable import FloatingNotes

final class ShortcutTests: XCTestCase {
    func testBothControlKeysTogetherAreNotATap() {
        var taps = DoubleControl()
        // Left down, right down, left up with right still held, right up.
        for (step, control) in [true, true, true, false].enumerated() {
            XCTAssertFalse(taps.handle(control: control, interrupted: false, time: Double(step) * 0.02))
        }
        XCTAssertFalse(taps.handle(control: true, interrupted: false, time: 0.15))
        XCTAssertFalse(taps.handle(control: false, interrupted: false, time: 0.2))
        XCTAssertFalse(taps.handle(control: true, interrupted: false, time: 0.3))
        XCTAssertTrue(taps.handle(control: false, interrupted: false, time: 0.35))
    }

    @MainActor func testPermissionFallbackAndRepeat() throws {
        _ = NSApplication.shared
        let shortcut = Shortcut()
        defer { shortcut.stop() }
        shortcut.trusted = { false }
        try shortcut.start(.control) {}
        XCTAssertTrue(shortcut.needsPermission)
        var count = 0
        try shortcut.start(.command) { count += 1 }
        XCTAssertFalse(shortcut.needsPermission)
        let id = try XCTUnwrap(shortcut.registrationID)
        XCTAssertFalse(shortcut.receive(id: id &+ 1, down: true))
        shortcut.receive(id: id, down: true)
        shortcut.receive(id: id, down: true)
        shortcut.receive(id: id, down: false)
        shortcut.receive(id: id, down: true)
        XCTAssertEqual(count, 2)
        try shortcut.start(.off) {}
        shortcut.receive(id: id, down: true)
        XCTAssertEqual(count, 2)
    }

    @MainActor func testConflictingShortcutKeepsPreviousChoice() throws {
        _ = NSApplication.shared
        let first = Shortcut()
        let second = Shortcut()
        defer { first.stop(); second.stop() }
        try first.start(.command) {}
        try second.start(.shift) {}
        XCTAssertThrowsError(try second.start(.command) {})
        XCTAssertEqual(second.binding, .shift)
        let old = try XCTUnwrap(second.registrationID)
        first.stop()
        try second.start(.command) {}
        XCTAssertEqual(second.binding, .command)
        XCTAssertFalse(second.receive(id: old, down: true))
    }
}
