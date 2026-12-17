import AppKit
import SQLite3
import XCTest
@testable import FloatingNotes

final class DraftTests: XCTestCase {
    private let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
        super.tearDown()
    }

    @MainActor private func launch(_ path: URL) throws -> App {
        _ = NSApplication.shared
        let app = App()
        let suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        app.store = try Store(url: path)
        app.toggle()
        return app
    }

    @MainActor func testCloseChoicesAndSavedEdits() throws {
        let app = try launch(url)
        let first = try XCTUnwrap(app.panels.first)
        first.editor.string = "Keep me"
        first.askBeforeClosing = { .cancel }
        first.requestClose()
        XCTAssertTrue(first.isVisible)
        app.newNote()
        let second = try XCTUnwrap(app.panels.last)
        second.editor.string = "Throw away"
        XCTAssertTrue(second.flush())
        second.askBeforeClosing = { .discard }
        second.requestClose()
        XCTAssertTrue(try app.store.load().isEmpty)
        XCTAssertEqual(app.panels.count, 1)
        first.askBeforeClosing = { .save }
        first.requestClose()
        XCTAssertTrue(app.panels.isEmpty)
        app.toggle()
        let blank = try XCTUnwrap(app.panels.first)
        XCTAssertTrue(blank.editor.string.isEmpty)
        blank.requestClose()
        let saved = try XCTUnwrap(app.store.load().first)
        XCTAssertTrue(saved.saved)
        app.open(saved)
        let editing = try XCTUnwrap(app.panels.first)
        editing.editor.string = "Edited"
        editing.requestClose()
        XCTAssertEqual(try app.store.load().first?.text, "Edited")
    }

    @MainActor func testBlankDraftClosesWithoutAsking() throws {
        let app = try launch(url)
        var asked = 0
        for (text, close) in [("", "x"), (" \n\t ", "x"), (" \n", "save")] {
            app.newNote()
            let panel = try XCTUnwrap(app.panels.last)
            panel.askBeforeClosing = { asked += 1; return .cancel }
            panel.editor.string = text
            XCTAssertTrue(panel.flush())
            close == "x" ? panel.requestClose() : panel.saveAndExit()
            XCTAssertFalse(panel.isVisible)
        }
        XCTAssertEqual(asked, 0)
        XCTAssertTrue(try app.store.load().isEmpty)
        app.panels.forEach { $0.orderOut(nil) }
    }

    func testSecondCopyCannotClaimTheSameNotes() throws {
        XCTAssertTrue(try claim(url))
        XCTAssertFalse(try claim(url))
        let other = url.appending(path: "other")
        XCTAssertTrue(try claim(other))
    }

    func testNotesFromEarlierBuildsStillOpen() throws {
        let old = #"{"id":"6F1F4E0C-6C5B-4D0B-9C64-0C2B7C1B8E11","text":"\n Old note","saved":true,"cursor":3,"modified":1}"#
        let note = try JSONDecoder().decode(Note.self, from: Data(old.utf8))
        XCTAssertEqual(note.heading, "Old note")
        XCTAssertEqual(note.accent, .lime)
        XCTAssertFalse(note.collapsed)
    }

    @MainActor func testNoteColorIsItsOwnAndSurvivesRestart() throws {
        let app = try launch(url)
        let panel = try XCTUnwrap(app.panels.first)
        defer { panel.orderOut(nil) }
        panel.editor.string = "Purple"
        let item = NSMenuItem()
        item.representedObject = Tint.purple
        panel.chooseColor(item)
        XCTAssertTrue(panel.flush())
        XCTAssertEqual(try app.store.load().first?.tint, .purple)
        app.newNote()
        XCTAssertNil(app.panels.last?.note.tint)
        app.panels.last?.orderOut(nil)
        panel.chooseColor(NSMenuItem())
        XCTAssertNil(panel.note.tint)
    }

    @MainActor private func press(_ key: String, _ flags: NSEvent.ModifierFlags = .command, in panel: Panel) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: panel.windowNumber, context: nil, characters: key,
                                     charactersIgnoringModifiers: key, isARepeat: false, keyCode: 6)!
        _ = panel.performKeyEquivalent(with: event)
    }

    @MainActor func testUndoNeverTouchesHiddenText() throws {
        let app = try launch(url)
        let panel = try XCTUnwrap(app.panels.first)
        defer { panel.orderOut(nil) }
        panel.editor.insertText("Precious", replacementRange: panel.editor.selectedRange())
        // Undo in the title leaves the body alone.
        panel.makeFirstResponder(panel.titleField)
        panel.titleField.currentEditor()?.insertText("Title")
        for _ in 0..<3 { press("z", in: panel) }
        XCTAssertEqual(panel.current.title, "")
        XCTAssertEqual(panel.editor.string, "Precious")
        // So does undo on a collapsed strip.
        panel.toggleCollapsed()
        press("z", in: panel)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(panel.editor.string, "Precious")
        XCTAssertEqual(try app.store.load().first?.text, "Precious")
        // In the body it works, and can be reversed.
        panel.toggleCollapsed()
        press("z", in: panel)
        XCTAssertEqual(panel.editor.string, "")
        press("Z", [.command, .shift], in: panel)
        XCTAssertEqual(panel.editor.string, "Precious")
    }

    @MainActor func testControlsAreReachableByKeyboard() throws {
        let app = try launch(url)
        let panel = try XCTUnwrap(app.panels.first)
        defer { panel.orderOut(nil) }
        panel.makeFirstResponder(panel.titleField)
        let field = try XCTUnwrap(panel.titleField.currentEditor())
        field.doCommand(by: #selector(NSResponder.insertBacktab))
        XCTAssertTrue(panel.firstResponder === panel.closeButton)
        panel.selectPreviousKeyView(nil)
        XCTAssertTrue(panel.firstResponder === panel.ribbon)
        panel.selectNextKeyView(nil)
        panel.selectNextKeyView(nil)
        XCTAssertNotNil(panel.titleField.currentEditor())
    }

    @MainActor func testReducedMotionAndTransparency() throws {
        let app = try launch(url)
        let panel = try XCTUnwrap(app.panels.first)
        defer { panel.orderOut(nil) }
        panel.reduceMotion = { true }
        panel.reduceTransparency = { true }
        panel.apply(.pine, opacity: 0.3)
        XCTAssertEqual(panel.backdrop.opacity, 1)
        let full = panel.frame
        panel.toggleCollapsed()
        XCTAssertEqual(panel.frame.size, Panel.strip)
        panel.toggleCollapsed()
        XCTAssertEqual(panel.frame, full)
        app.toggle()
        app.toggle()
        XCTAssertEqual(panel.alphaValue, 1)
    }

    @MainActor func testDisplayChangeDuringCollapseSettlesFirst() throws {
        let app = try launch(url)
        let panel = try XCTUnwrap(app.panels.first)
        defer { panel.orderOut(nil) }
        panel.toggleCollapsed()
        app.applicationDidChangeScreenParameters(Notification(name: NSApplication.didChangeScreenParametersNotification))
        XCTAssertEqual(panel.frame.size, Panel.strip)
        let moved = panel.frame.offsetBy(dx: -50, dy: -50)
        panel.setFrame(moved, display: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(panel.frame, moved)
    }

    @MainActor func testTitleAloneIsWorthKeeping() throws {
        let app = try launch(url)
        let panel = try XCTUnwrap(app.panels.first)
        panel.titleField.stringValue = "Groceries"
        var asked = 0
        panel.askBeforeClosing = { asked += 1; return .save }
        panel.requestClose()
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(try app.store.load().first?.heading, "Groceries")
    }

    @MainActor func testCollapseKeepsPlaceAndSize() throws {
        let app = try launch(url)
        let panel = try XCTUnwrap(app.panels.first)
        defer { app.panels.forEach { $0.orderOut(nil) } }
        panel.editor.string = (1...200).map { "Line \($0)" }.joined(separator: "\n")
        panel.editor.setSelectedRange(NSRange(location: 900, length: 4))
        panel.editor.scrollRangeToVisible(NSRange(location: 900, length: 4))
        let before = panel.current
        XCTAssertGreaterThan(before.scroll, 0)
        let full = panel.frame
        panel.toggleCollapsed()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(panel.frame.size, Panel.strip)
        XCTAssertEqual(CGPoint(x: panel.frame.maxX, y: panel.frame.maxY), CGPoint(x: full.maxX, y: full.maxY))
        XCTAssertTrue(panel.firstResponder === panel.header)
        XCTAssertEqual(panel.fullFrame, full)
        // Survives a restart while collapsed.
        XCTAssertTrue(panel.flush())
        let again = Panel(try XCTUnwrap(app.store.load().first), store: app.store, frame: panel.frame)
        for each in [panel, again] {
            each.toggleCollapsed()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            XCTAssertEqual(each.frame, full)
            XCTAssertEqual(each.current.scroll, before.scroll, accuracy: 1)
            XCTAssertEqual(each.current.cursor, 900)
        }
        XCTAssertEqual(panel.editor.selectedRange(), NSRange(location: 900, length: 4))
        // A new note opened from a strip gets a normal size.
        panel.toggleCollapsed()
        app.newNote()
        XCTAssertEqual(app.panels.last?.frame.size, full.size)
        XCTAssertNotEqual(app.panels.last?.note.accent, panel.note.accent)
    }

    @MainActor func testThreeNotesKeepStackingOrder() throws {
        let app = try launch(url)
        app.newNote()
        app.newNote()
        let notes = app.panels
        defer { notes.forEach { $0.orderOut(nil) } }
        notes[0].makeKeyAndOrderFront(nil)
        notes[1].makeKeyAndOrderFront(nil)
        func stack() -> [Int] {
            let mine = notes.map(\.windowNumber)
            return (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue).filter(mine.contains)
        }
        let expected = [notes[1], notes[0], notes[2]].map(\.windowNumber)
        XCTAssertEqual(stack(), expected)
        app.toggle()
        XCTAssertEqual(stack(), [])
        app.toggle()
        XCTAssertEqual(stack(), expected)
    }

    @MainActor func testMenuTargetsFocusedNote() throws {
        let app = try launch(url)
        let first = try XCTUnwrap(app.panels.first)
        first.editor.string = "First"
        app.newNote()
        let second = try XCTUnwrap(app.panels.last)
        defer { second.orderOut(nil) }
        first.makeKeyAndOrderFront(nil)
        let other = NSWindow(contentRect: first.frame, styleMask: .titled, backing: .buffered, defer: false)
        defer { other.orderOut(nil) }
        other.makeKeyAndOrderFront(nil)
        XCTAssertFalse(app.panels.contains(where: { $0.isKeyWindow }))
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        let save = try XCTUnwrap(menu.item(withTitle: "Save and Exit"))
        XCTAssertTrue(save.target === first)
        menu.performActionForItem(at: menu.index(of: save))
        XCTAssertTrue(second.isVisible)
        XCTAssertFalse(first.isVisible)
        XCTAssertEqual(try app.store.load().first?.text, "First")
    }

    @MainActor func testRejectedWriteRetainsDraftForRetry() throws {
        let app = try launch(url)
        let panel = try XCTUnwrap(app.panels.first)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        var errors = 0
        panel.report = { _ in errors += 1 }
        panel.editor.string = "Retry"
        panel.saveAndExit()
        XCTAssertEqual(errors, 1)
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.note.saved)
        XCTAssertEqual(panel.editor.string, "Retry")
        XCTAssertEqual(sqlite3_exec(db, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        panel.saveAndExit()
        XCTAssertTrue(app.panels.isEmpty)
        XCTAssertEqual(try app.store.load().first?.text, "Retry")
    }

    @MainActor func testAbruptExitDuringTyping() throws {
        let key = "FLOATING_NOTES_CRASH_FIXTURE"
        if let id = ProcessInfo.processInfo.environment[key], UUID(uuidString: id) != nil {
            let path = FileManager.default.temporaryDirectory.appending(path: id)
            let app = try launch(path)
            let panel = try XCTUnwrap(app.panels.first)
            for _ in 0..<20 {
                panel.editor.insertText("a", replacementRange: panel.editor.selectedRange())
                RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            }
            // No termination callbacks, destructor flushes or explicit save.
            withExtendedLifetime(app) { _exit(72) }
        }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        child.arguments = ["xctest", "-XCTest", "FloatingNotesTests.DraftTests/testAbruptExitDuringTyping",
                           Bundle(for: DraftTests.self).bundlePath]
        child.environment = ProcessInfo.processInfo.environment.merging([key: url.lastPathComponent]) { _, new in new }
        try child.run()
        child.waitUntilExit()
        XCTAssertEqual(child.terminationStatus, 72)
        let restored = try launch(url)
        let panel = try XCTUnwrap(restored.panels.first)
        defer { panel.orderOut(nil) }
        XCTAssertFalse(panel.note.saved)
        XCTAssertGreaterThanOrEqual(panel.editor.string.count, 10)
        XCTAssertEqual(panel.editor.selectedRange().location, panel.editor.string.utf16.count)
    }
}
