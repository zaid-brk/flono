import AppKit
import SQLite3
import XCTest
@testable import FloatingNotes

final class DeleteTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var url: URL { folder.appending(path: "notes.sqlite") }

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    @MainActor private func launch(_ notes: [Note] = []) throws -> App {
        _ = NSApplication.shared
        let app = App()
        let suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        app.store = try Store(url: url)
        for note in notes { try app.store.flush(note) }
        addTeardownBlock { @MainActor in
            UserDefaults.standard.removePersistentDomain(forName: suite)
            app.toast.dismiss()
            app.list.orderOut(nil)
            app.panels.forEach { $0.orderOut(nil) }
        }
        app.toggle()
        return app
    }

    private func gone(_ title: String, days: Double, saved: Bool = true) -> Note {
        var note = Note(text: "body of " + title, saved: saved, title: title)
        note.deleted = Date(timeIntervalSinceNow: -days * 86400)
        return note
    }

    @MainActor private func press(_ key: String, repeated: Bool = false, in panel: Panel) -> Bool {
        panel.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: key,
            charactersIgnoringModifiers: key, isARepeat: repeated, keyCode: 51)!)
    }

    @MainActor func testDeleteThenUndoBringsEverythingBack() throws {
        let app = try launch()
        app.newNote()
        app.newNote()
        let others = Array(app.panels.prefix(2))
        let frames = others.map(\.frame)
        let panel = try XCTUnwrap(app.panels.last)
        panel.editor.string = "Keep me"
        panel.titleField.stringValue = "Title"
        panel.chooseAccent(swatches(in: panel.accentMenu())[1])
        let purple = NSMenuItem()
        purple.representedObject = Tint.purple
        panel.chooseColor(purple)
        XCTAssertTrue(panel.flush(save: true))
        // Not written yet when the note is deleted.
        panel.editor.string = "Keep me, edited"
        let before = panel.current
        panel.deleteNote()
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(app.panels, others)
        XCTAssertEqual(others.map(\.frame), frames)
        XCTAssertTrue(app.toast.isVisible)
        app.showList()
        XCTAssertTrue(app.list.shown.isEmpty)
        app.showDeleted()
        XCTAssertEqual(app.list.shown.map(\.title), ["Title"])
        app.toast.undoPressed()
        XCTAssertFalse(app.toast.isVisible)
        let back = try XCTUnwrap(app.panels.last)
        XCTAssertEqual(back.current, before)
        XCTAssertNil(try app.store.load().first { $0.id == before.id }?.deleted)
    }

    @MainActor func testUndoCannotOverwriteANoteRestoredFromTheList() throws {
        let app = try launch()
        let panel = try XCTUnwrap(app.panels.first)
        panel.editor.string = "Old"
        panel.deleteNote()
        app.showDeleted()
        app.list.restoreButton.performClick(nil)
        XCTAssertFalse(app.toast.isVisible)
        let back = try XCTUnwrap(app.panels.last)
        back.editor.string = "Newer"
        XCTAssertTrue(back.flush())
        app.toast.undoPressed()
        XCTAssertEqual(try app.store.load().map(\.text), ["Newer"])
    }

    @MainActor func testUndoUsesTheStoredNoteNotAnOldCopy() throws {
        let app = try launch()
        let panel = try XCTUnwrap(app.panels.first)
        panel.editor.string = "Old"
        app.showList()
        panel.deleteNote()
        XCTAssertFalse(app.list.isVisible)
        // The note changes while Undo is still showing.
        var stored = try XCTUnwrap(app.store.load().first)
        stored.deleted = nil
        stored.text = "Newer"
        try app.store.flush(stored)
        app.toast.undoPressed()
        XCTAssertEqual(try app.store.load().map(\.text), ["Newer"])
        XCTAssertEqual(app.panels.last?.editor.string, "Newer")
    }

    @MainActor func testUndoCannotBringBackAnErasedNote() throws {
        let app = try launch()
        let panel = try XCTUnwrap(app.panels.first)
        panel.editor.string = "Gone"
        panel.deleteNote()
        try app.store.erase(app.store.load())
        app.toast.undoPressed()
        XCTAssertTrue(try app.store.load().isEmpty)
        XCTAssertTrue(app.panels.isEmpty)
        XCTAssertFalse(app.toast.isVisible)
    }

    func testTextLeftByEarlierBuildsIsCleaned() throws {
        let long = { (word: String) in String(repeating: word + " ", count: 4000) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        for sql in ["PRAGMA secure_delete = OFF", "CREATE TABLE notes(id TEXT PRIMARY KEY, document BLOB NOT NULL)",
                    "INSERT INTO notes VALUES ('a', CAST('\(long("leftover"))' AS BLOB))", "DELETE FROM notes"] {
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        }
        sqlite3_close(db)
        func holds(_ word: String) throws -> Bool { try Data(contentsOf: url).range(of: Data(word.utf8)) != nil }
        XCTAssertTrue(try holds("leftover leftover"))
        let store = try Store(url: url)
        XCTAssertFalse(try holds("leftover leftover"))
        let note = Note(text: long("secret"), saved: true)
        try store.flush(note)
        XCTAssertTrue(try holds("secret secret"))
        try store.erase([note])
        XCTAssertFalse(try holds("secret secret"))
    }

    @MainActor func testMenusOfferDeleteAndUndo() throws {
        let app = try launch()
        let panel = try XCTUnwrap(app.panels.first)
        panel.editor.string = "Note"
        XCTAssertEqual(panel.surface.contextMenu?()?.items.last?.action, #selector(Panel.deleteNote))
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        XCTAssertEqual(panel.textView(panel.editor, menu: NSMenu(), for: click, at: 0)?.items.last?.action,
                       #selector(Panel.deleteNote))
        let menu = NSMenu()
        func choose(_ title: String) throws {
            app.menuNeedsUpdate(menu)
            menu.performActionForItem(at: menu.index(of: try XCTUnwrap(menu.item(withTitle: title))))
        }
        try choose("Delete Note")
        XCTAssertNotNil(try app.store.load().first?.deleted)
        XCTAssertFalse(app.toast.canBecomeKey)
        XCTAssertFalse(app.toast.canHide)
        try choose("Recently Deleted")
        XCTAssertTrue(app.list.trash)
        try choose("Undo Delete")
        XCTAssertNil(try app.store.load().first?.deleted)
        app.menuNeedsUpdate(menu)
        XCTAssertNil(menu.item(withTitle: "Undo Delete"))
    }

    @MainActor func testEraseTakesTheSelectedRowAndDeleteAllIgnoresTheFilter() throws {
        let app = try launch([gone("First", days: 1), gone("Second", days: 2), gone("Third", days: 3)])
        app.confirm = { _, _ in true }
        app.showDeleted()
        app.list.filter.currentEditor()?.doCommand(by: #selector(NSResponder.moveDown(_:)))
        app.list.eraseButton.performClick(nil)
        XCTAssertEqual(app.list.shown.map(\.title), ["First", "Third"])
        app.list.filter.currentEditor()?.insertText("First")
        XCTAssertEqual(app.list.shown.count, 1)
        app.list.emptyButton.performClick(nil)
        XCTAssertTrue(try app.store.load().isEmpty)
    }

    @MainActor func testFailedDeleteKeepsTheNoteOpen() throws {
        let app = try launch()
        let panel = try XCTUnwrap(app.panels.first)
        panel.editor.string = "Stay"
        XCTAssertTrue(panel.flush(save: true))
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        var errors = 0
        panel.report = { _ in errors += 1 }
        panel.deleteNote()
        XCTAssertEqual(errors, 1)
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(app.toast.isVisible)
        XCTAssertNil(panel.note.deleted)
        XCTAssertEqual(sqlite3_exec(db, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        XCTAssertTrue(panel.flush())
        XCTAssertNil(try app.store.load().first?.deleted)
    }

    @MainActor func testDeletedDraftStaysDeletedAfterRestartAndBlankOnesLeaveNoTrace() throws {
        let app = try launch()
        let blank = try XCTUnwrap(app.panels.first)
        blank.deleteNote()
        XCTAssertFalse(app.toast.isVisible)
        XCTAssertTrue(try app.store.load().isEmpty)
        app.newNote()
        let draft = try XCTUnwrap(app.panels.last)
        draft.editor.string = "Draft"
        draft.deleteNote()
        let again = try launch()
        XCTAssertEqual(again.panels.map(\.editor.string), [""])
        // Restoring an unsaved draft opens it, since it is not in the saved list.
        again.showDeleted()
        again.list.restoreButton.performClick(nil)
        XCTAssertEqual(again.panels.last?.editor.string, "Draft")
        XCTAssertFalse(try XCTUnwrap(again.store.load().first).saved)
    }

    @MainActor func testTrashButtonsAreReachableByKeyboard() throws {
        let app = try launch([gone("First", days: 1)])
        app.showDeleted()
        let list = app.list
        list.filter.currentEditor()?.doCommand(by: #selector(NSResponder.insertTab))
        XCTAssertTrue(list.firstResponder === list.restoreButton)
        list.selectNextKeyView(nil)
        XCTAssertTrue(list.firstResponder === list.eraseButton)
        list.selectNextKeyView(nil)
        XCTAssertTrue(list.firstResponder === list.emptyButton)
        list.selectNextKeyView(nil)
        XCTAssertNotNil(list.filter.currentEditor())
        list.filter.currentEditor()?.doCommand(by: #selector(NSResponder.insertBacktab))
        XCTAssertTrue(list.firstResponder === list.emptyButton)
        list.cancelOperation(nil)
        XCTAssertFalse(list.isVisible)
    }

    @MainActor func testCommandDeleteOnlyOutsideText() throws {
        let app = try launch()
        let panel = try XCTUnwrap(app.panels.first)
        panel.editor.string = "Words"
        XCTAssertFalse(press("\u{7f}", in: panel))
        panel.makeFirstResponder(panel.titleField)
        XCTAssertFalse(press("\u{7f}", in: panel))
        XCTAssertTrue(panel.isVisible)
        panel.toggleCollapsed()
        // While the keys are held the note stays and takes the repeats.
        var held = true
        panel.isHeld = { _ in held }
        XCTAssertTrue(press("\u{7f}", in: panel))
        XCTAssertTrue(press("\u{7f}", repeated: true, in: panel))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(panel.isVisible)
        held = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertFalse(panel.isVisible)
        XCTAssertNotNil(try app.store.load().first?.deleted)
    }

    @MainActor func testNotesExpireAfterThirtyDays() throws {
        XCTAssertEqual(gone("", days: 0).daysLeft(), 30)
        XCTAssertEqual(gone("", days: 29.5).daysLeft(), 1)
        XCTAssertEqual(gone("", days: 30.01).daysLeft(), 0)
        XCTAssertNil(Note().daysLeft())
        var kept = Note(text: "Old but not deleted", saved: true)
        kept.modified = .distantPast
        let app = try launch([gone("Newer", days: 1), gone("Last day", days: 29.5), gone("Due", days: 31), kept])
        app.showDeleted()
        XCTAssertEqual(app.list.shown.map(\.title), ["Newer", "Last day"])
        XCTAssertEqual(try app.store.load().count, 3)
    }

    @MainActor func testPermanentDeletionSaysHowLongBackupsKeepACopy() throws {
        let app = try launch([gone("First", days: 1)])
        var said = [String]()
        app.confirm = { said.append($1); return false }
        app.showDeleted()
        app.list.eraseButton.performClick(nil)
        app.backupFailed = true
        app.list.eraseButton.performClick(nil)
        app.backupFailed = false
        try app.store.setAside()
        app.list.eraseButton.performClick(nil)
        let longer = "You can't undo this. Backups can keep a copy for longer than 30 days."
        XCTAssertEqual(said, ["You can't undo this. Backups can keep a copy for up to 30 days.", longer, longer])
    }

    @MainActor func testPermanentDeletionAsksAndLeavesNoText() throws {
        let app = try launch([gone("First", days: 1), gone("Second", days: 2), gone("Third", days: 3)])
        var asked = [String]()
        var answer = false
        app.confirm = { question, _ in asked.append(question); return answer }
        app.showDeleted()
        app.list.eraseButton.performClick(nil)
        XCTAssertEqual(try app.store.load().count, 3)
        XCTAssertTrue(app.list.isVisible)
        answer = true
        app.list.eraseButton.performClick(nil)
        XCTAssertEqual(app.list.shown.map(\.title), ["Second", "Third"])
        XCTAssertNil(try Data(contentsOf: url).range(of: Data("body of First".utf8)))
        app.list.emptyButton.performClick(nil)
        XCTAssertTrue(try app.store.load().isEmpty)
        XCTAssertEqual(app.list.emptyLabel.stringValue, "Nothing deleted")
        XCTAssertTrue(app.list.emptyButton.isHidden)
        XCTAssertEqual(asked.last, "Delete 2 notes permanently?")
    }
}
