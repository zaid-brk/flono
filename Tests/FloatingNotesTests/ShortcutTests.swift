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
        // Both held, then a letter, then both released, followed by one real tap.
        taps = DoubleControl()
        for (step, letter) in [false, false, true, false].enumerated() {
            XCTAssertFalse(taps.handle(control: true, interrupted: letter, time: Double(step) * 0.02))
        }
        for (time, control) in [(0.08, false), (0.15, true), (0.2, false)] {
            XCTAssertFalse(taps.handle(control: control, interrupted: false, time: time))
        }
    }

    // macOS drops the release of Control + Command + F while an app enters or leaves full screen.
    func testDoubleTapWorksAfterALostRelease() {
        for interrupted in [true, false] {
            var taps = DoubleControl()
            XCTAssertFalse(taps.handle(control: true, interrupted: false, time: 0))
            if interrupted { XCTAssertFalse(taps.handle(control: true, interrupted: true, time: 0.05)) }
            XCTAssertFalse(taps.handle(control: true, interrupted: false, time: 1))
            XCTAssertFalse(taps.handle(control: false, interrupted: false, time: 1.05))
            XCTAssertFalse(taps.handle(control: true, interrupted: false, time: 1.15))
            XCTAssertTrue(taps.handle(control: false, interrupted: false, time: 1.2))
        }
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

    @MainActor func testPullHasItsOwnShortcut() throws {
        _ = NSApplication.shared
        let notes = Shortcut(), pull = Shortcut()
        defer { notes.stop(); pull.stop() }
        var fired = [String]()
        try notes.start(.command) { fired.append("notes") }
        // The installed and QA builds can both own Pull shortcuts.
        let answer = { fired.append("pull") }
        do { try pull.start(.pullShift, toggle: answer) }
        catch { try pull.start(.pullSpace, toggle: answer) }
        let id = try XCTUnwrap(pull.registrationID)
        XCTAssertFalse(notes.receive(id: id, down: true))
        XCTAssertTrue(pull.receive(id: id, down: true))
        XCTAssertEqual(fired, ["pull"])
    }

    @MainActor func testConflictingShortcutKeepsPreviousChoice() throws {
        _ = NSApplication.shared
        let first = Shortcut()
        let second = Shortcut()
        defer { first.stop(); second.stop() }
        try first.start(.command) {}
        try second.start(.captureFour) {}
        XCTAssertThrowsError(try second.start(.command) {})
        XCTAssertEqual(second.binding, .captureFour)
        let old = try XCTUnwrap(second.registrationID)
        first.stop()
        try second.start(.command) {}
        XCTAssertEqual(second.binding, .command)
        XCTAssertFalse(second.receive(id: old, down: true))
    }
}
