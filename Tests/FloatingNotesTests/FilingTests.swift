import AppKit
import SQLite3
import XCTest
@testable import FloatingNotes

/// Pins, tags, bookmark colors and archive.
final class FilingTests: XCTestCase {
    private let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
        super.tearDown()
    }

    private func note(_ title: String, age: Double = 1, tags: [String] = [], pinned: Bool = false,
                      archived: Bool = false, accent: Accent = .lime) -> Note {
        var note = Note(text: "body", saved: true, modified: Date(timeIntervalSinceReferenceDate: 1000 - age), title: title)
        note.tags = tags
        note.pinned = pinned
        note.archived = archived
        note.accent = accent
        return note
    }

    func testTagsAreCleanedUp() {
        XCTAssertEqual(Note.tags(in: " #School, winter  break,,#"), ["school", "winter-break"])
        XCTAssertEqual(Note.tags(in: "#a #b"), ["a", "b"])
        XCTAssertEqual(Note.tags(in: " # , "), [])
    }

    func testTagWordsFilterByTag() {
        let notes = [note("Essay", tags: ["school", "art"]), note("Lab", tags: ["school"]),
                     note("Clip", tags: ["article"]), note("school", tags: [])]
        func find(_ query: String) -> [String] { matching(notes, query).map(\.title) }
        XCTAssertEqual(find("#school"), ["Essay", "Lab"])
        XCTAssertEqual(find("#SCH"), ["Essay", "Lab"])
        XCTAssertEqual(find("lab #school"), ["Lab"])
        XCTAssertEqual(find("#school #art"), ["Essay"])
        // A whole tag wins over longer ones that start the same.
        XCTAssertEqual(find("#art"), ["Essay"])
        XCTAssertEqual(find("#arti"), ["Clip"])
        XCTAssertEqual(find("#"), ["Essay", "Lab", "Clip"])
        XCTAssertEqual(find("school"), ["school"])
        XCTAssertEqual(find("#none"), [])
    }

    func testFilingSurvivesStorageAndOlderNotesStillOpen() throws {
        let filed = note("Filed", tags: ["a"], pinned: true, archived: true)
        try Store(url: url).flush(filed)
        XCTAssertEqual(try Store(url: url).load(), [filed])
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(filed)) as? [String: Any])
        for key in ["pinned", "archived", "tags"] { XCTAssertNotNil(old.removeValue(forKey: key)) }
        let opened = try JSONDecoder().decode(Note.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(opened, note("Filed").with(id: filed.id))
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

    @MainActor private func titles(_ app: App) -> [String] { app.list.shown.map(\.title) }

    @MainActor private func recent(_ app: App) -> [String] {
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        return menu.items.filter { $0.representedObject is Note }.map(\.title)
    }

    @MainActor private func choose(_ label: String, in items: [NSMenuItem]) throws {
        let item = try XCTUnwrap(items.first { $0.title == label })
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
    }

    @MainActor func testPinnedNotesComeFirst() throws {
        let app = try launch([note("New", age: 1), note("Old pin", age: 99, pinned: true), note("Pin", age: 50, pinned: true)])
        app.showList()
        XCTAssertEqual(titles(app), ["Pin", "Old pin", "New"])
        XCTAssertEqual(recent(app), ["Pin", "Old pin", "New"])
    }

    @MainActor func testArchivedNotesShowOnlyInASearch() throws {
        let app = try launch([note("Plain"), note("Put away", archived: true)])
        app.showList()
        XCTAssertEqual(titles(app), ["Plain"])
        XCTAssertEqual(recent(app), ["Plain"])
        app.list.filter.currentEditor()?.insertText("put")
        XCTAssertEqual(titles(app), ["Put away"])
    }

    @MainActor func testArchivedHasItsOwnList() throws {
        let app = try launch([note("Plain"), note("Newer", age: 2, archived: true),
                              note("Older", age: 3, archived: true, accent: .sky)])
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        try choose("Archived", in: menu.items)
        XCTAssertEqual(titles(app), ["Newer", "Older"])
        XCTAssertTrue(app.list.restoreButton.isHidden)
        // Without bookmarks there is nothing to filter by.
        XCTAssertTrue(app.list.chips.isEmpty)
        app.list.filter.currentEditor()?.insertText("older")
        XCTAssertEqual(titles(app), ["Older"])
        app.list.filter.currentEditor()?.doCommand(by: #selector(NSResponder.insertNewline))
        let opened = try XCTUnwrap(app.panels.last)
        XCTAssertEqual(opened.note.title, "Older")
        opened.toggleArchived()
        app.showArchived()
        XCTAssertEqual(titles(app), ["Newer"])
        try app.store.erase(app.store.load())
        app.showArchived()
        XCTAssertEqual(app.list.emptyLabel.stringValue, "Nothing archived")
    }

    @MainActor func testFailedArchiveKeepsTheNoteOpenAndUnchanged() throws {
        let app = try launch()
        let panel = try XCTUnwrap(app.panels.first)
        panel.editor.string = "Stay"
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        var errors = 0
        panel.report = { _ in errors += 1 }
        panel.toggleArchived()
        XCTAssertEqual(errors, 1)
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.note.archived || panel.note.saved)
        XCTAssertEqual(panel.current.text, "Stay")
        XCTAssertEqual(sqlite3_exec(db, "ROLLBACK", nil, nil, nil), SQLITE_OK)
    }

    @MainActor func testBookmarksFilterAndClearOnASecondClick() throws {
        let sky = Bookmark(name: "Travel", accent: .sky), honey = Bookmark(name: "Home", accent: .honey)
        func filed(_ note: Note, _ item: Bookmark) -> Note { var note = note; note.bookmarkID = item.id; return note }
        let app = try launch([note("Loose", age: 1, accent: .sky), filed(note("Trip", age: 2), sky), filed(note("Trip two", age: 3), sky),
                              filed(note("Rent", age: 4), honey)])
        app.saveBookmarks([sky, honey, Bookmark(name: "Empty", accent: .mint)])
        app.showList()
        XCTAssertEqual(app.list.chips.map(\.title), ["Home", "Travel", "Unassigned"])
        let (home, travel, loose) = (app.list.chips[0], app.list.chips[1], app.list.chips[2])
        travel.performClick(nil)
        XCTAssertEqual(titles(app), ["Trip", "Trip two"])
        app.list.filter.currentEditor()?.insertText("two")
        XCTAssertEqual(titles(app), ["Trip two"])
        home.performClick(nil)
        XCTAssertEqual(travel.state, .off)
        XCTAssertEqual(app.list.emptyLabel.stringValue, "No matches")
        home.performClick(nil)
        XCTAssertEqual(titles(app), ["Trip two"])
        app.showList()
        XCTAssertEqual(titles(app).count, 4)
        // By bookmark, whatever color the note has.
        app.list.chips[2].performClick(nil)
        XCTAssertEqual(titles(app), ["Loose"])
        XCTAssertNotEqual(loose, app.list.chips[2])
        // Tab goes through them and back to the filter.
        app.showList()
        app.list.filter.currentEditor()?.doCommand(by: #selector(NSResponder.insertTab))
        for chip in app.list.chips {
            XCTAssertTrue(app.list.firstResponder === chip)
            app.list.selectNextKeyView(nil)
        }
        XCTAssertNotNil(app.list.filter.currentEditor())
        app.showDeleted()
        XCTAssertTrue(app.list.chips.isEmpty)
    }

    @MainActor func testResultOpensAtItsMatchAndKeepsTheDraft() throws {
        var long = note("Long")
        long.text = String(repeating: "filler\n", count: 100) + "call the plumber today"
        let app = try launch([long, note("Other")])
        let draft = try XCTUnwrap(app.panels.first)
        draft.editor.insertText("Half a thought", replacementRange: NSRange(location: 0, length: 0))
        app.showList()
        app.list.filter.currentEditor()?.insertText("plumer")
        XCTAssertEqual(titles(app), ["Long"])
        XCTAssertEqual(app.list.words, ["plumber"])
        app.list.filter.currentEditor()?.doCommand(by: #selector(NSResponder.insertNewline))
        let opened = try XCTUnwrap(app.panels.last)
        XCTAssertEqual(opened.note.id, long.id)
        XCTAssertEqual(opened.editor.selectedRange().location, 700 + "call the plumber".count)
        XCTAssertTrue(opened.firstResponder === opened.editor)
        XCTAssertTrue(draft.isVisible)
        XCTAssertEqual(draft.editor.string, "Half a thought")
        XCTAssertFalse(draft.note.saved)
        // Words typed a moment ago are found too.
        opened.editor.insertText(" and the electrician", replacementRange: opened.editor.selectedRange())
        app.showList()
        app.list.filter.currentEditor()?.insertText("electrician")
        XCTAssertEqual(titles(app), ["Long"])
    }

    @MainActor func testFilingFromTheMenuKeepsTheEditedDate() throws {
        let old = note("One", age: 500)
        let app = try launch([old, note("Other", tags: ["school"])])
        app.open(old)
        let panel = try XCTUnwrap(app.panels.last)
        panel.askForTags = { "#Winter Break" }
        try choose("Pin Note", in: panel.filingItems())
        try choose("#school", in: XCTUnwrap(panel.filingItems()[1].submenu).items)
        try choose("New Tag\u{2026}", in: XCTUnwrap(panel.filingItems()[1].submenu).items)
        var stored = try XCTUnwrap(app.store.load().first { $0.id == old.id })
        XCTAssertTrue(stored.pinned)
        XCTAssertEqual(stored.tags, ["school", "winter-break"])
        try choose("#school", in: XCTUnwrap(panel.filingItems()[1].submenu).items)
        app.showList()
        try choose("Archive Note", in: panel.filingItems())
        // An open list would still offer the note as it was before.
        XCTAssertFalse(app.list.isVisible)
        XCTAssertFalse(panel.isVisible)
        stored = try XCTUnwrap(app.store.load().first { $0.id == old.id })
        XCTAssertTrue(stored.archived)
        XCTAssertEqual(stored.tags, ["winter-break"])
        XCTAssertEqual(stored.modified, old.modified)
        app.bringUp(stored)
        let again = try XCTUnwrap(app.panels.last)
        try choose("Unarchive Note", in: again.filingItems())
        XCTAssertTrue(again.isVisible)
        XCTAssertFalse(again.note.archived)
    }

    @MainActor func testDeleteAndUndoKeepFiling() throws {
        let filed = note("Filed", tags: ["a"], pinned: true, archived: true)
        let app = try launch([filed])
        app.open(filed)
        try XCTUnwrap(app.panels.last).deleteNote()
        app.showDeleted()
        XCTAssertEqual(titles(app), ["Filed"])
        app.toast.undoPressed()
        let back = try XCTUnwrap(app.store.load().first)
        XCTAssertNil(back.deleted)
        XCTAssertTrue(back.pinned && back.archived)
        XCTAssertEqual(back.tags, ["a"])
    }

    @MainActor func testFilingADraftSavesIt() throws {
        let app = try launch()
        let panel = try XCTUnwrap(app.panels.first)
        // A blank note is not worth saving yet. The pin waits for its first words.
        panel.togglePinned()
        XCTAssertTrue(try app.store.load().isEmpty)
        panel.editor.string = "Words"
        panel.addTags(from: "x")
        let stored = try XCTUnwrap(app.store.load().first)
        XCTAssertTrue(stored.saved && stored.pinned)
        XCTAssertEqual(stored.tags, ["x"])
    }
}

private extension Panel {
    func addTags(from words: String) { askForTags = { words }; addTags() }
}

private extension Note {
    func with(id: UUID) -> Note { var note = self; note.id = id; return note }
}
