import AppKit
import SQLite3
import XCTest
@testable import FloatingNotes

/// Earlier versions and backups.
final class HistoryTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var url: URL { folder.appending(path: "notes.sqlite") }
    private var store: Store!
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    override func setUpWithError() throws { store = try Store(url: url) }

    override func tearDown() {
        store = nil
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func write(_ note: inout Note, _ text: String, after seconds: Double) throws {
        note.text = text
        note.modified = start.addingTimeInterval(seconds)
        try store.flush(note)
    }

    private func texts(_ note: Note) throws -> [String] { try store.versions(of: note.id).map(\.text) }

    func testVersionsStartAfterAPauseOrTenMinutes() throws {
        var note = Note(text: "one", saved: true, modified: start)
        try store.flush(note)
        try write(&note, "one two", after: 70)
        XCTAssertEqual(try texts(note), ["one"])
        try write(&note, "one two three", after: 75)
        XCTAssertEqual(try texts(note), ["one"])
        for step in 1...12 { try write(&note, "typing \(step)", after: 75 + Double(step) * 50) }
        XCTAssertEqual(try texts(note), ["typing 10", "one"])
        // Recoloring is not an edit.
        note.accent = .sky
        note.modified = start.addingTimeInterval(9000)
        try store.flush(note)
        XCTAssertEqual(try texts(note).count, 2)
    }

    func testDraftsHaveNoVersionsAndErasingTakesThemAll() throws {
        var draft = Note(text: "one", modified: start)
        try store.flush(draft)
        try write(&draft, "two", after: 500)
        XCTAssertEqual(try texts(draft), [])
        var note = Note(text: "zanzibarword", saved: true, modified: start)
        try store.flush(note)
        try write(&note, "two", after: 500)
        XCTAssertEqual(try texts(note), ["zanzibarword"])
        try store.erase([note])
        XCTAssertEqual(try texts(note), [])
        store = nil
        XCTAssertNil(try Data(contentsOf: url).range(of: Data("zanzibarword".utf8)))
    }

    func testRestoringIsANewEditAndCanBeReversed() throws {
        var note = Note(text: "old words", saved: true, modified: start, title: "T")
        try store.flush(note)
        note.pinned = true
        try write(&note, "new words", after: 500)
        let back = try XCTUnwrap(store.restore(XCTUnwrap(store.versions(of: note.id).first)))
        XCTAssertEqual(back.text, "old words")
        XCTAssertTrue(back.pinned)
        XCTAssertGreaterThan(back.modified, note.modified)
        XCTAssertEqual(try store.load(), [back])
        XCTAssertEqual(try store.search([["old"]]), [note.id])
        XCTAssertEqual(try texts(note), ["new words", "old words"])
        // Going back and forth adds no copies.
        _ = try store.restore(XCTUnwrap(store.versions(of: note.id).first))
        XCTAssertEqual(try store.load().first?.text, "new words")
        XCTAssertEqual(try texts(note).count, 2)
    }

    func testVersionsKeepTheirImagesAndExpireByWhenTheyWereKept() throws {
        let image = UUID()
        try store.saveImage(Data("picture".utf8), as: image)
        var note = Note(text: "a", saved: true, modified: start)
        note.images = [Placed(id: image, frame: CGRect(x: 0, y: 0, width: 10, height: 10))]
        try store.flush(note)
        note.images = []
        try write(&note, "b", after: 500)
        try store.dropUnusedImages()
        XCTAssertNotNil(try store.image(image))
        // The text is from long ago, but it was replaced just now.
        try store.dropOldVersions()
        XCTAssertEqual(try texts(note), ["a"])
        store = nil
        try sqlite("UPDATE versions SET kept = kept - 31 * 86400")
        store = try Store(url: url)
        try store.dropOldVersions()
        try store.dropUnusedImages()
        XCTAssertEqual(try texts(note), [])
        XCTAssertNil(try store.image(image))
    }

    func testOneBackupADayFor30Days() throws {
        let noon = Calendar.current.startOfDay(for: start).addingTimeInterval(43200)
        try store.flush(Note(text: "kept", saved: true))
        for day in 0..<40 {
            let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: day, to: noon))
            try store.backUp(now: date)
            try store.backUp(now: date.addingTimeInterval(3600))
        }
        XCTAssertEqual(store.listBackups().count, 31)
        for name in ["mine.txt", "2001-1-1 1.1.1.sqlite"] {
            try Data("mine".utf8).write(to: store.backups.appending(path: name))
        }
        // After a long break the old ones go only once there is a new one.
        try store.backUp(now: noon.addingTimeInterval(300 * 86400))
        XCTAssertEqual(store.listBackups().count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.backups.appending(path: "mine.txt").path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.backups.path).count, 3)
        // One backup from a clock that ran ahead does not bring on a new one every hour.
        for hour in 0..<3 { try store.backUp(now: noon.addingTimeInterval(200 * 86400 + Double(hour) * 3600)) }
        XCTAssertEqual(store.listBackups().count, 2)
    }

    func testDamagedLibraryKeepsItsOldBackups() throws {
        try store.flush((0..<200).map { Note(text: "note \($0) " + String(repeating: "x", count: 500), saved: true) })
        try store.backUp(now: start)
        store = nil
        try damageNotes()
        store = try Store(url: url)
        XCTAssertThrowsError(try store.backUp(now: start.addingTimeInterval(60 * 86400)))
        XCTAssertEqual(store.listBackups().count, 1)
    }

    func testBackupOpensInAnEmptyLibraryWithItsImages() throws {
        let image = UUID()
        try store.saveImage(Data("picture".utf8), as: image)
        var note = Note(text: "keep me", saved: true, modified: start)
        note.images = [Placed(id: image, frame: CGRect(x: 0, y: 0, width: 10, height: 10))]
        try store.flush(note)
        try store.backUp()
        let backup = try XCTUnwrap(store.listBackups().first).url
        let empty = folder.appending(path: "other/notes.sqlite")
        let fresh = try Store(url: empty)
        let copy = try fresh.prepare(backup)
        XCTAssertEqual(copy.deletingLastPathComponent().path, empty.deletingLastPathComponent().path)
        XCTAssertEqual(try fresh.load(), [])
        let restored = try Store(url: copy)
        XCTAssertEqual(try restored.load(), [note])
        XCTAssertEqual(try restored.image(image), Data("picture".utf8))
        XCTAssertEqual(try restored.search([["keep"]]), [note.id])

        try Data("not a database".utf8).write(to: backup)
        XCTAssertThrowsError(try fresh.prepare(backup))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertThrowsError(try fresh.prepare(folder.appending(path: "gone.sqlite")))
    }

    func testDamagedVersionDoesNotStopSaving() throws {
        var note = Note(text: "a", saved: true, modified: start)
        try store.flush(note)
        try write(&note, "b", after: 200)
        store = nil
        try sqlite("UPDATE versions SET document = x'00'")
        store = try Store(url: url)
        try write(&note, "c", after: 400)
        XCTAssertEqual(try store.load().first?.text, "c")
        XCTAssertEqual(try texts(note), ["b"])
        store = nil
        try sqlite("CREATE TRIGGER broken BEFORE INSERT ON versions BEGIN SELECT RAISE(FAIL, 'no'); END")
        store = try Store(url: url)
        try write(&note, "d", after: 900)
        XCTAssertEqual(try store.load().first?.text, "d")
    }

    func testVersionLabelShowsWhatDiffers() {
        let old = Note(text: "same\nold line", title: "T"), new = Note(text: "same\nnew line", title: "T")
        XCTAssertEqual(old.line(changedFrom: new), "old line")
        XCTAssertEqual(Note(text: "same", title: "T").line(changedFrom: new), "same")
        XCTAssertNil(Note().line(changedFrom: new))
    }

    /// Overwrites the first page of the notes table, as a bad disk could.
    private func damageNotes() throws {
        var db: OpaquePointer?, stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT rootpage, page_size FROM sqlite_schema, pragma_page_size WHERE name = 'notes'",
                                          -1, &stmt, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        let page = UInt64(sqlite3_column_int64(stmt, 0)), size = UInt64(sqlite3_column_int64(stmt, 1))
        sqlite3_finalize(stmt)
        // Any write makes other connections read the file again.
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE changed(x)", nil, nil, nil), SQLITE_OK)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seek(toOffset: (page - 1) * size)
        try file.write(contentsOf: Data(repeating: 0xFF, count: Int(size)))
    }

    private func sqlite(_ sql: String...) throws {
        let task = Process()
        task.executableURL = URL(filePath: "/usr/bin/sqlite3")
        task.arguments = [url.path] + sql
        try task.run()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0)
    }

    // MARK: Through the app

    @MainActor private func launch() throws -> App {
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        app.store = store
        addTeardownBlock { @MainActor in
            UserDefaults.standard.removePersistentDomain(forName: suite)
            app.list.orderOut(nil)
            app.panels.forEach { $0.orderOut(nil) }
        }
        return app
    }

    @MainActor func testChoosingAVersionChangesTheOpenNote() throws {
        var note = Note(text: "before", saved: true, modified: start)
        try store.flush(note)
        try write(&note, "after", after: 500)
        let app = try launch()
        app.toggle()
        app.open(note)
        let panel = try XCTUnwrap(app.panels.last)
        // Typed a moment ago and not written yet.
        panel.editor.insertText(" all", replacementRange: NSRange(location: 5, length: 0))
        let menu = try XCTUnwrap(panel.filingItems().last?.submenu)
        menu.delegate?.menuNeedsUpdate?(menu)
        let item = try XCTUnwrap(menu.items.last)
        XCTAssertTrue(item.title.hasPrefix(start.menuLabel) && item.title.hasSuffix("before"))
        panel.chooseVersion(item)
        let opened = try XCTUnwrap(app.panels.last)
        XCTAssertEqual(opened.editor.string, "before")
        XCTAssertTrue(opened.isVisible)
        XCTAssertEqual(app.panels.filter { $0.note.id == note.id }.count, 1)
        XCTAssertTrue(try texts(note).contains("after all"))
    }

    @MainActor func testEditingAListWithAPictureInAPanelKeepsAVersion() throws {
        let image = UUID()
        try store.saveImage(Data("picture".utf8), as: image)
        var note = Note(text: "\u{2022} item\nplain\n", saved: true, modified: start)
        note.images = [Placed(id: image, frame: CGRect(x: 0, y: 40, width: 10, height: 10))]
        try store.flush(note)
        let app = try launch()
        app.toggle()
        app.open(note)
        let panel = try XCTUnwrap(app.panels.last)
        XCTAssertTrue(panel.flush())
        XCTAssertEqual(try texts(note), [])
        panel.editor.insertText("X", replacementRange: NSRange(location: note.text.utf16.count, length: 0))
        XCTAssertTrue(panel.flush())
        XCTAssertEqual(try texts(note), [note.text])
        // A collapsed note takes a version too, and stays collapsed.
        panel.toggleCollapsed()
        panel.finishResize()
        let menu = try XCTUnwrap(panel.filingItems().last?.submenu)
        menu.delegate?.menuNeedsUpdate?(menu)
        panel.chooseVersion(try XCTUnwrap(menu.items.last))
        let opened = try XCTUnwrap(app.panels.last)
        XCTAssertEqual(opened.editor.string, note.text)
        XCTAssertTrue(opened.note.collapsed)
        XCTAssertEqual(opened.current.images.map(\.id), [image])
    }

    @MainActor func testRestoringOverADamagedLibraryKeepsUnsavedTyping() throws {
        let same = Note(text: "unchanged", saved: true), draft = Note(text: "unchanged draft")
        var edited = Note(text: "old", saved: true)
        for note in [same, draft, edited] { try store.flush(note) }
        try store.backUp(now: start)
        let image = UUID()
        try store.saveImage(Data("picture".utf8), as: image)
        edited.images = [Placed(id: image, frame: CGRect(x: 0, y: 0, width: 10, height: 10))]
        let app = try launch()
        var alerts = [String]()
        app.alert = { alerts.append($0.localizedDescription) }
        app.toggle()
        app.open(same)
        app.open(edited)
        try XCTUnwrap(app.panels.last).editor.insertText("typed and ", replacementRange: NSRange(location: 0, length: 0))
        try damageNotes()
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        XCTAssertNotNil(menu.item(withTitle: "Notes Could Not Be Read"))
        app.confirmRestore = { _ in true }
        let old = try XCTUnwrap(app.store)
        app.chooseBackup(try XCTUnwrap(menu.item(withTitle: "Restore Backup")?.submenu?.items.first))
        XCTAssertEqual(alerts.last, "The notes you had could not be checked. Their file is in the Backups folder.")
        let notes = try app.store.load()
        XCTAssertEqual(notes.map(\.text).sorted(), ["old", "typed and old", "unchanged", "unchanged draft"])
        XCTAssertEqual(try app.store.image(image), Data("picture".utf8))
        XCTAssertEqual(Set(app.panels.map(\.editor.string)), ["typed and old", "unchanged draft"])
        let files = try FileManager.default.contentsOfDirectory(atPath: app.store.backups.path)
        XCTAssertEqual(files.filter { $0.hasPrefix("Set Aside") }.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: "restoring.sqlite").path))
        // The replaced store must never write next to the restored file.
        XCTAssertThrowsError(try old.flush(Note(text: "late", saved: true)))
    }

    @MainActor func testFailedRestoreChangesNothing() throws {
        try store.flush(Note(text: "from the backup", saved: true))
        try store.backUp(now: start)
        try store.flush(Note(text: "since", saved: true))
        let app = try launch()
        var alerts = 0
        app.alert = { _ in alerts += 1 }
        app.confirmRestore = { _ in true }
        app.toggle()
        let panel = try XCTUnwrap(app.panels.first)
        panel.editor.insertText("typing", replacementRange: NSRange(location: 0, length: 0))
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        let item = try XCTUnwrap(menu.item(withTitle: "Restore Backup")?.submenu?.items.first)
        try Data("not a database".utf8).write(to: XCTUnwrap(item.representedObject as? URL))
        app.chooseBackup(item)
        XCTAssertEqual(alerts, 1)
        XCTAssertTrue(app.panels.first === panel && panel.isVisible)
        XCTAssertEqual(Set(try app.store.load().map(\.text)), ["from the backup", "since", "typing"])
    }

    @MainActor func testRestoreStopsWhenTheCurrentNotesCannotBeKept() throws {
        try store.flush(Note(text: "from the backup", saved: true))
        try store.backUp(now: start)
        try store.flush(Note(text: "since", saved: true))
        let app = try launch()
        var alerts = 0
        app.alert = { _ in alerts += 1 }
        app.confirmRestore = { _ in true }
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        let path = app.store.backups.path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }
        app.chooseBackup(try XCTUnwrap(menu.item(withTitle: "Restore Backup")?.submenu?.items.first))
        XCTAssertEqual(alerts, 1)
        XCTAssertTrue(try app.store.load().contains { $0.text == "since" })
    }

    func testTradingTakesTheJournalAlongAndCanBeUndone() throws {
        try store.flush(Note(text: "backup", saved: true))
        try store.backUp()
        try store.flush(Note(text: "since", saved: true))
        let copy = try store.prepare(XCTUnwrap(store.listBackups().first).url)
        let mine = url.path + "-journal", other = copy.path + "-journal"
        try Data("mine".utf8).write(to: URL(filePath: mine))
        try store.trade(with: copy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: mine))
        XCTAssertEqual(try String(contentsOfFile: other, encoding: .utf8), "mine")
        XCTAssertEqual(try Store(url: url).load().map(\.text), ["backup"])
        XCTAssertThrowsError(try store.load())
        try store.trade(with: copy)
        XCTAssertEqual(try String(contentsOfFile: mine, encoding: .utf8), "mine")
        XCTAssertFalse(FileManager.default.fileExists(atPath: other))
        try FileManager.default.removeItem(atPath: mine)
        XCTAssertEqual(try store.load().count, 2)
        try store.flush(Note(text: "later", saved: true))
        XCTAssertEqual(try Store(url: url).load().count, 3)
        // A copy put aside takes the journal along and is not one of the backups to rotate.
        try Data("mine".utf8).write(to: URL(filePath: mine))
        try store.setAside(now: start)
        try FileManager.default.removeItem(atPath: mine)
        let names = try FileManager.default.contentsOfDirectory(atPath: store.backups.path)
        XCTAssertEqual(names.filter { $0.hasPrefix("Set Aside") }.count, 2)
        XCTAssertEqual(store.listBackups().count, 1)
        // Without a copy there is nothing to trade with, and the library stays in use.
        store.clearUnfinished()
        XCTAssertThrowsError(try store.trade(with: copy))
        XCTAssertEqual(try store.load().count, 3)
    }

    @MainActor func testRestoringABackupReplacesTheLibraryAndKeepsTheCurrentOne() throws {
        try store.flush(Note(text: "from the backup", saved: true))
        try store.flush(Note(text: "old draft"))
        try store.backUp(now: start)
        try store.erase(store.load())
        try store.flush(Note(text: "written since", saved: true))
        let app = try launch()
        app.toggle()
        let panel = try XCTUnwrap(app.panels.first)
        panel.editor.insertText("new draft", replacementRange: NSRange(location: 0, length: 0))
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        let item = try XCTUnwrap(menu.item(withTitle: "Restore Backup")?.submenu?.items.first)
        app.confirmRestore = { _ in false }
        app.chooseBackup(item)
        XCTAssertEqual(panel.editor.string, "new draft")
        app.confirmRestore = { _ in true }
        app.chooseBackup(item)
        XCTAssertEqual(Set(try app.store.load().map(\.text)), ["from the backup", "old draft"])
        XCTAssertEqual(app.panels.map(\.editor.string), ["old draft"])
        let safety = try XCTUnwrap(app.store.listBackups().first).url
        XCTAssertEqual(Set(try Store(url: app.store.prepare(safety)).load().map(\.text)), ["written since", "new draft"])
        // What is written now reaches the restored file.
        try app.store.flush(Note(text: "later", saved: true))
        XCTAssertEqual(try Store(url: url).load().count, 3)
    }
}
