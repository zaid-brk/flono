import XCTest
import AppKit
@testable import FloatingNotes

final class NotesTests: XCTestCase {
    func testShortcut() {
        var taps = DoubleControl()
        func event(_ time: Double, _ down: Bool, interrupted: Bool = false) -> Bool {
            taps.handle(control: down, interrupted: interrupted, time: time)
        }
        XCTAssertFalse(event(0, true))
        XCTAssertFalse(event(0.1, false))
        XCTAssertFalse(event(0.2, true))
        XCTAssertTrue(event(0.3, false))
        XCTAssertFalse(event(0.4, true))
        XCTAssertFalse(event(0.5, false))
        XCTAssertFalse(event(0.6, true, interrupted: true))
        XCTAssertFalse(event(0.7, false))
        XCTAssertFalse(event(0.8, true))
        XCTAssertFalse(event(0.9, false))
        XCTAssertFalse(event(1, true))
        XCTAssertFalse(event(1.5, false))
        XCTAssertFalse(event(2, true))
        XCTAssertFalse(event(2.1, false))
        XCTAssertFalse(event(3, true))
        XCTAssertFalse(event(3.1, false))
    }

    func testRecoveryAndOrderedWrites() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let db = try Store(url: url)
        var a = Note(text: "مرحبا")
        let b = Note(text: "Second\nline")
        db.enqueue(a) { XCTFail($0.localizedDescription) }
        a.text = "Updated"
        a.saved = true
        try db.flush(a)
        try db.flush(b)
        let read = try Store(url: url).load()
        XCTAssertEqual(read.count, 2)
        XCTAssertTrue(read.contains(a))
        XCTAssertTrue(read.contains(b))
        var blank = b
        blank.text = ""
        try db.flush(blank)
        XCTAssertEqual(try db.load(), [a])
    }

    @MainActor func testNativePanels() throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let app = App()
        app.store = try Store(url: url)
        let suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { app.defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(app.background, .pine)
        app.toggle()
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        let colors = try XCTUnwrap(menu.item(withTitle: "Background Tint")?.submenu)
        let purple = try XCTUnwrap(swatches(in: colors).first { $0.title == "Purple" })
        app.chooseTint(purple)
        XCTAssertEqual(app.background, .purple)
        XCTAssertEqual(UserDefaults(suiteName: suite)?.string(forKey: "backgroundTint"), "Purple")
        app.newNote()
        app.newNote()
        defer { app.panels.forEach { $0.orderOut(nil) } }
        XCTAssertEqual(app.panels.count, 3)
        let panel = try XCTUnwrap(app.panels.last)
        XCTAssertTrue(panel.firstResponder === panel.editor)
        panel.editor.insertText("Winter break", replacementRange: NSRange(location: 0, length: 0))
        let original = try XCTUnwrap(app.panels.first)
        original.makeKeyAndOrderFront(nil)
        let frames = Set(app.panels.map { NSStringFromRect($0.frame) })
        app.toggle()
        XCTAssertFalse(app.panels.contains { $0.isVisible })
        XCTAssertEqual(try Store(url: url).load().first?.text, "Winter break")
        app.toggle()
        XCTAssertTrue(app.panels.allSatisfy { $0.isVisible })
        XCTAssertTrue(app.panels.last === original)
        XCTAssertEqual(app.previous, original.frame)
        XCTAssertEqual(Set(app.panels.map { NSStringFromRect($0.frame) }), frames)
        XCTAssertTrue(panel.flush(save: true))
        panel.close()
        XCTAssertEqual(app.panels.count, 2)
        XCTAssertTrue(try XCTUnwrap(app.store.load().first).saved)
    }
}
