import AppKit
import XCTest
@testable import FloatingNotes

/// Notes this build cannot decode, such as ones with a tint it does not know.
final class UnreadableTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var url: URL { folder.appending(path: "notes.sqlite") }
    private var store: Store!
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let picture = UUID()

    override func setUpWithError() throws { store = try Store(url: url) }

    override func tearDown() {
        store = nil
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    @discardableResult private func sqlite(_ sql: String, in file: URL? = nil) throws -> String {
        let task = Process(), out = Pipe()
        task.executableURL = URL(filePath: "/usr/bin/sqlite3")
        task.arguments = [(file ?? url).path, sql]
        task.standardOutput = out
        try task.run()
        let bytes = out.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0)
        return String(decoding: bytes, as: UTF8.self)
    }

    private let unknownTint = "CAST(replace(CAST(document AS TEXT), '\"Pine\"', '\"Neon\"') AS BLOB)"
    private let brokenJSON = "CAST('{' || CAST(document AS TEXT) AS BLOB)"
    /// Good JSON whose images are not what the index expects.
    private let oddImages = "CAST(replace(CAST(document AS TEXT), '\"images\":[', '\"images\":[\"odd\",') AS BLOB)"

    /// Two good notes and one for each kind of damage, with the store open again.
    private func fixture(_ damage: [String]) throws -> (good: [Note], bad: [Note]) {
        try store.saveImage(Data("picture".utf8), as: picture)
        let hour = Date.now.addingTimeInterval(-3600)
        func note(_ title: String) -> Note {
            var note = Note(text: "\u{2610} \(title)", saved: true, modified: start, title: title)
            note.tint = .pine
            note.bookmarkID = Bookmark.legacy(.sky)?.id
            note.accent = .sky
            note.reminders = [Reminder(item: nil, due: hour, repeats: Repeat(unit: .day, start: Clock.reading(at: hour).addingTimeInterval(-864_000),
                                                                            round: Clock.reading(at: hour).addingTimeInterval(-864_000),
                                                                            next: Clock.reading(at: hour)))]
            return note
        }
        let good = [note("Apricot"), note("Quince")]
        var bad = damage.indices.map { note("Broken\($0)") }
        for index in bad.indices {
            bad[index].images = [Placed(id: picture, frame: CGRect(x: 0, y: 0, width: 10, height: 10))]
        }
        try store.flush(good + bad)
        store = nil
        for (note, change) in zip(bad, damage) {
            try sqlite("UPDATE notes SET document = \(change) WHERE id = '\(note.id)'")
        }
        store = try Store(url: url)
        return (good, bad)
    }

    private func rows(_ notes: [Note], in file: URL? = nil) throws -> [String] {
        try notes.map { try sqlite("SELECT typeof(document), hex(document) FROM notes WHERE id = '\($0.id)'", in: file) }
    }

    func testOthersLoadAndUnreadableOnesStayAsTheyWere() throws {
        let (good, bad) = try fixture([unknownTint, brokenJSON, oddImages, "x''"]), before = try rows(bad)
        XCTAssertEqual(Set(try store.load().map(\.id)), Set(good.map(\.id)))
        XCTAssertEqual(store.unreadable, Set(bad.map(\.id.uuidString)))
        for note in bad { XCTAssertNil(try store.savedNote(note.id)) }

        var edited = good[0]
        edited.text += " and more"
        edited.modified = start.addingTimeInterval(500)
        try store.flush(edited)
        XCTAssertEqual(try store.versions(of: edited.id).count, 1)
        try store.settle(except: [])
        XCTAssertEqual(Set(try store.due().map(\.note)), Set(good.map(\.id)))
        XCTAssertNotEqual(try store.savedNote(good[1].id)?.reminders, good[1].reminders)
        var books = try store.bookmarks()
        books[0].accent = .coral
        try store.saveBookmarks(books)
        XCTAssertEqual(try store.load().map(\.accent), [.coral, .coral])
        try store.dropUnusedImages()
        XCTAssertNotNil(try store.image(picture))
        XCTAssertEqual(try rows(bad), before)
        XCTAssertEqual(store.unreadable.count, 4)
    }

    func testBackupIncludesUnreadableNotesAndCanBeRestored() throws {
        let (good, bad) = try fixture([unknownTint, brokenJSON]), before = try rows(bad)
        try store.backUp(now: start)
        let backup = try XCTUnwrap(store.listBackups().first).url
        XCTAssertEqual(try rows(bad, in: backup), before)
        try store.erase(good)
        let copy = try store.prepare(backup)
        // Typing in a note the backup cannot read arrives as a new draft beside it.
        var typed = bad[0]
        typed.text = "typed"
        try store.carry([typed], into: copy)
        try store.trade(with: copy)
        store = try Store(url: url)
        XCTAssertEqual(Set(try store.load().map(\.title)), ["Apricot", "Quince", "Broken0"])
        XCTAssertEqual(store.unreadable.count, 2)
        XCTAssertEqual(try rows(bad), before)
        // An older backup may be the only one that still has the note in a readable form.
        try store.backUp(now: start.addingTimeInterval(60 * 86400))
        XCTAssertEqual(store.listBackups().count, 2)
    }

    func testUnreadableNotesKeepOldCopies() throws {
        XCTAssertFalse(store.keepsOldCopies)
        _ = try fixture([brokenJSON])
        _ = try store.load()
        XCTAssertTrue(store.keepsOldCopies)
    }

    func testCleanupKeepsImagesWhileANoteIsUnreadable() throws {
        for damage in ["x''", "substr(document, 1, 20)"] {
            let image = UUID(), unused = UUID()
            var note = Note(text: "Medlar", saved: true)
            note.images = [Placed(id: image, frame: CGRect(x: 0, y: 0, width: 10, height: 10))]
            for id in [image, unused] { try store.saveImage(Data("picture".utf8), as: id) }
            try store.flush(note)
            store = nil
            try sqlite("UPDATE notes SET document = \(damage) WHERE id = '\(note.id)'")
            store = try Store(url: url)
            // Without a load before it, as the cleanup must not depend on one.
            try store.dropUnusedImages()
            XCTAssertNotNil(try store.image(image), damage)
            XCTAssertNotNil(try store.image(unused), damage)
            try sqlite("DELETE FROM notes WHERE id = '\(note.id)'")
            try store.dropUnusedImages()
            XCTAssertNil(try store.image(image), damage)
            XCTAssertNil(try store.image(unused), damage)
        }
    }

    func testNothingIsSavedOverAnUnreadableNote() throws {
        let (good, bad) = try fixture([unknownTint, brokenJSON]), before = try rows(bad)
        for note in bad {
            XCTAssertThrowsError(try store.flush(note))
            XCTAssertThrowsError(try store.saveCapture(note, png: nil))
            // An empty draft is removed instead of written.
            XCTAssertThrowsError(try store.flush(Note(id: note.id)))
            XCTAssertNil(try store.restore(note))
        }
        XCTAssertEqual(try rows(bad), before)
        // Refusing is not a sign of a damaged index.
        XCTAssertEqual(try store.search([["quince"]]), [good[1].id])
    }

    func testSearchIndexWorksAroundUnreadableNotes() throws {
        let (good, bad) = try fixture([unknownTint, brokenJSON, oddImages, "x''"]), before = try rows(bad)
        // Twice, with the triggers of the last build and then with an index made from scratch.
        for version in [3, 1] {
            store = nil
            try sqlite("DELETE FROM seen; PRAGMA user_version = \(version)")
            store = try Store(url: url)
            XCTAssertEqual(try store.search([["quince"]]), [good[1].id])
            var note = good[0]
            note.text = "medlar"
            note.images = [Placed(id: picture, frame: CGRect(x: 0, y: 0, width: 10, height: 10))]
            try store.flush(note)
            try store.keep("tiramisu", readIn: picture)
            XCTAssertEqual(try store.search([["medlar"]]), [note.id])
            XCTAssertTrue(try store.search([["tiramisu"]]).contains(note.id))
            // The triggers let a new one in as well.
            try sqlite("INSERT INTO notes VALUES ('\(UUID())', CAST('{broken' AS BLOB))")
        }
        XCTAssertEqual(try rows(bad), before)
    }

    func testLegacyBookmarkOfAnUnreadableNoteLeavesItsRowAlone() throws {
        let (good, bad) = try fixture([unknownTint]), before = try rows(bad)
        try store.erase(good)
        XCTAssertEqual(try store.bookmarks(), [])
        try store.saveBookmarks([Bookmark(name: "New", accent: .mint)])
        XCTAssertEqual(try rows(bad), before)
    }

    private let bookmarkRow = "SELECT typeof(document), hex(document) FROM bookmarks WHERE id = 'library'"
    private let books = [Bookmark(name: "School", accent: .coral), Bookmark(name: "Garden", accent: .mint)]

    /// An accent this build does not know, broken JSON and an empty row.
    private let damagedBookmarks = ["CAST(replace(CAST(document AS TEXT), 'Coral', 'Neon') AS BLOB)", "substr(document, 1, 20)", "x''"]

    private func damageBookmarks(_ change: String) throws -> String {
        try store.saveBookmarks(books)
        store = nil
        let before = try sqlite(bookmarkRow)
        try sqlite("UPDATE bookmarks SET document = \(change) WHERE id = 'library'")
        let after = try sqlite(bookmarkRow)
        XCTAssertNotEqual(after, before, change)
        store = try Store(url: url)
        return after
    }

    func testNothingIsSavedOverUnreadableBookmarks() throws {
        for damage in damagedBookmarks {
            try sqlite("DELETE FROM bookmarks")
            let before = try damageBookmarks(damage)
            XCTAssertThrowsError(try store.bookmarks(), damage)
            XCTAssertThrowsError(try store.saveBookmarks([Bookmark(name: "New", accent: .sky)]), damage)
            XCTAssertEqual(try sqlite(bookmarkRow), before, damage)
        }
        // A list that can be read is still replaced.
        try sqlite("DELETE FROM bookmarks")
        try store.saveBookmarks(books)
        try store.saveBookmarks([books[1]])
        XCTAssertEqual(try store.bookmarks(), [books[1]])
    }

    func testBackupIncludesUnreadableBookmarksAndKeepsOlderOnes() throws {
        try store.saveBookmarks(books)
        try store.backUp(now: start)
        for (index, damage) in damagedBookmarks.enumerated() {
            let before = try damageBookmarks(damage)
            // Long after the first one would have gone, as it is the last with the whole list.
            try store.backUp(now: start.addingTimeInterval(Double(60 + index) * 86400))
            XCTAssertEqual(store.listBackups().count, index + 2, damage)
            let newest = try XCTUnwrap(store.listBackups().first).url
            XCTAssertEqual(try sqlite(bookmarkRow, in: newest), before, damage)
            try store.trade(with: store.prepare(newest))
            store = try Store(url: url)
            XCTAssertEqual(try sqlite(bookmarkRow), before, damage)
            try sqlite("DELETE FROM bookmarks")
        }
        let oldest = try XCTUnwrap(store.listBackups().last).url
        try store.trade(with: store.prepare(oldest))
        store = try Store(url: url)
        XCTAssertEqual(try store.bookmarks(), books)
    }

    @MainActor func testAppReportsUnreadableBookmarksAndRefusesToChangeThem() throws {
        let before = try damageBookmarks(damagedBookmarks[0])
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        app.store = store
        var alerts = 0
        app.alert = { _ in alerts += 1 }
        addTeardownBlock { @MainActor in
            UserDefaults.standard.removePersistentDomain(forName: suite)
            app.panels.forEach { $0.orderOut(nil) }
        }
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        XCTAssertNotNil(menu.item(withTitle: "Bookmarks Could Not Be Read"))
        app.saveBookmarks([Bookmark(name: "New", accent: .sky)])
        XCTAssertEqual(alerts, 1)
        XCTAssertEqual(app.bookmarks, [])
        XCTAssertEqual(try sqlite(bookmarkRow), before)

        // The list may be fine and only the reading of it have failed. What the app shows is then still not the list.
        try sqlite("DELETE FROM bookmarks")
        try store.saveBookmarks(books)
        app.saveBookmarks([Bookmark(name: "New", accent: .sky)])
        XCTAssertEqual(alerts, 2)
        XCTAssertEqual(try store.bookmarks(), books)

        app.store = try Store(url: url)
        XCTAssertEqual(app.bookmarks, books)
        app.menuNeedsUpdate(menu)
        XCTAssertNil(menu.item(withTitle: "Bookmarks Could Not Be Read"))
        app.saveBookmarks([books[1]])
        XCTAssertEqual(alerts, 2)
        XCTAssertEqual(try store.bookmarks(), [books[1]])
    }

    func testAlertsOfUnreadableNotesStay() {
        let kept = Due(note: UUID(), item: nil, date: .now.addingTimeInterval(600), words: "")
        let gone = Due(note: UUID(), item: UUID(), date: .now.addingTimeInterval(600), words: "")
        XCTAssertEqual(Alerts.changes([kept.id, gone.id], [], unreadable: [kept.note.uuidString]).cancel, [gone.id])
    }

    @MainActor func testMenuSaysHowManyAndAReminderSaysWhyNothingOpens() throws {
        let (_, bad) = try fixture([unknownTint, brokenJSON])
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        app.store = store
        app.alert = { XCTFail($0.localizedDescription) }
        addTeardownBlock { @MainActor in
            UserDefaults.standard.removePersistentDomain(forName: suite)
            app.captureToast.orderOut(nil)
            app.panels.forEach { $0.orderOut(nil) }
        }
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        XCTAssertNotNil(menu.item(withTitle: "Apricot"))
        XCTAssertNil(try XCTUnwrap(menu.item(withTitle: "2 Notes Could Not Be Read")).action)
        XCTAssertNotNil(menu.item(withTitle: "Restore Backup"))
        app.openReminder(UUID(), item: nil)
        XCTAssertFalse(app.captureToast.isVisible)
        app.openReminder(bad[0].id, item: nil)
        XCTAssertTrue(app.captureToast.isVisible)
        XCTAssertEqual(app.panels.count, 0)
        try sqlite("DELETE FROM notes WHERE id = '\(bad[1].id)'")
        app.menuNeedsUpdate(menu)
        XCTAssertNotNil(menu.item(withTitle: "1 Note Could Not Be Read"))
    }
}
