import AppKit
import SQLite3
import XCTest
@testable import FloatingNotes

final class ImageTextTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var url: URL { folder.appending(path: "notes.sqlite") }
    private var store: Store!

    override func setUpWithError() throws { store = try Store(url: url) }

    override func tearDown() {
        store = nil
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func screenshot(_ lines: String) throws -> Data {
        let size = CGSize(width: 700, height: 240)
        let image = NSImage(size: size, flipped: false) { area in
            NSColor.white.setFill()
            area.fill()
            (lines as NSString).draw(in: area.insetBy(dx: 20, dy: 20), withAttributes: [
                .font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.black])
            return true
        }
        return try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
    }

    /// A note with images, whose words are given rather than read.
    @discardableResult
    private func add(_ title: String, _ text: String = "", images: [String]) throws -> Note {
        var note = Note(text: text, saved: true, title: title)
        for words in images {
            let id = UUID()
            try store.saveImage(Data("picture".utf8), as: id)
            note.images.append(Placed(id: id, frame: CGRect(x: 0, y: 900, width: 100, height: 50)))
            try store.keep(words, readIn: id)
        }
        try store.flush(note)
        return note
    }
    private func find(_ query: String) throws -> Found {
        search(query, in: try store.load().filter { $0.saved && $0.deleted == nil }, store)
    }
    private func line(_ note: Note, _ query: String) throws -> String? {
        excerpt(of: note, try find(query).words) { self.store.words(inImage: $0) }
    }

    func testReadsWordsInAPicture() throws {
        let text = try XCTUnwrap(words(in: screenshot("Boarding pass\nGate 47 Reykjavik")))
        XCTAssertTrue(text.contains("Boarding pass"), text)
        XCTAssertTrue(text.contains("47"), text)
        XCTAssertEqual(words(in: try screenshot("")), "")
        XCTAssertNil(words(in: Data("not a picture".utf8)))
    }

    func testEveryImageIsReadOnce() throws {
        let id = UUID()
        try store.saveImage(Data("picture".utf8), as: id)
        XCTAssertEqual(try store.unread(), [id])
        try store.keep("", readIn: id)
        XCTAssertEqual(try store.unread(), [])
        XCTAssertEqual(store.words(inImage: id), "")
        // No note has it, so the next launch forgets its words too.
        try store.dropUnusedImages()
        XCTAssertNil(store.words(inImage: id))
    }

    func testFindsNotesByTheWordsInTheirImages() throws {
        let trip = try add("Trip", "flights", images: ["Boarding pass\nGate 47 Reykjavik"])
        try add("Iceland", "Reykjavik in March", images: [])
        // The note that says it itself comes first. Starts of words, the inside of words and typos work too.
        XCTAssertEqual(try find("reykjavik").notes.map(\.title), ["Iceland", "Trip"])
        XCTAssertEqual(try find("boarding").notes.map(\.title), ["Trip"])
        XCTAssertEqual(try find("oardin").notes.map(\.title), ["Trip"])
        XCTAssertEqual(try find("bording").notes.map(\.title), ["Trip"])
        XCTAssertEqual(try find("flights gate").notes.map(\.title), ["Trip"])
        XCTAssertEqual(try line(trip, "reykjavik"), "Image: Gate 47 Reykjavik")
        XCTAssertEqual(try line(trip, "bording"), "Image: Boarding pass")
        XCTAssertEqual(try line(trip, "flights"), "flights")
        XCTAssertEqual(try line(trip, "trip"), "flights")
        XCTAssertEqual(try line(trip, "trip gate"), "Image: Gate 47 Reykjavik")
        XCTAssertNil(picture(of: [], in: trip) { _ in "Gate" })
    }

    func testWordsReadLaterFindTheNote() throws {
        var note = try add("Menu", images: [])
        let id = UUID()
        try store.saveImage(Data("picture".utf8), as: id)
        note.images = [Placed(id: id, frame: .zero)]
        try store.flush(note)
        XCTAssertEqual(try find("tiramisu").notes, [])
        try store.keep("Tiramisu", readIn: id)
        XCTAssertEqual(try find("tiramisu").notes.map(\.id), [note.id])
        // Typing goes on without losing them.
        note.text = "dinner"
        try store.flush(note)
        XCTAssertEqual(try store.search([["tiramisu"]]), [note.id])
        // Taking the image out takes its words out, and undo brings them back.
        let images = note.images
        note.images = []
        try store.flush(note)
        XCTAssertEqual(try store.search([["tiramisu"]]), [])
        note.images = images
        try store.flush(note)
        XCTAssertEqual(try store.search([["tiramisu"]]), [note.id])
        note.deleted = .now
        try store.flush(note)
        XCTAssertEqual(try store.search([["tiramisu"]]), [])
    }

    func testDeletedNotesAndDraftsStayOut() throws {
        var note = Note(text: "a", saved: false)
        let id = UUID()
        try store.saveImage(Data("picture".utf8), as: id)
        note.images = [Placed(id: id, frame: .zero)]
        try store.flush(note)
        try store.keep("tiramisu", readIn: id)
        XCTAssertEqual(try store.search([["tiramisu"]]), [])
    }

    func testChineseAndSignsReadTheImagesThemselves() throws {
        let note = try add("Sign", images: ["\u{5317}\u{4EAC}\u{706B}\u{8F66}\u{7AD9} C++"])
        XCTAssertEqual(try find("\u{706B}\u{8F66}").notes.map(\.id), [note.id])
        XCTAssertEqual(try find("C++").notes.map(\.id), [note.id])
    }

    func testLibraryFromTheEarlierIndex() throws {
        let note = try add("Before", "persimmon", images: ["tiramisu"])
        store = nil
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        // The index of the build before this one has no column for images.
        XCTAssertEqual(sqlite3_exec(db, """
            DROP TRIGGER words_replace; DROP TRIGGER words_add; DROP TRIGGER words_remove; DROP TRIGGER words_seen;
            DROP TABLE terms; DROP TABLE words; DROP TABLE seen;
            CREATE VIRTUAL TABLE words USING fts5(id UNINDEXED, title, text);
            CREATE VIRTUAL TABLE terms USING fts5vocab(words, row);
            CREATE TRIGGER words_add AFTER INSERT ON notes BEGIN
                INSERT INTO words(rowid, id, title, text) VALUES (new.rowid, new.id, '', ''); END;
            PRAGMA user_version = 2;
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        store = try Store(url: url)
        XCTAssertEqual(try store.search([["persimmon"]]), [note.id])
        let id = try XCTUnwrap(store.unread().first)
        try store.keep("tiramisu", readIn: id)
        XCTAssertEqual(try store.search([["tiramisu"]]), [note.id])
    }

    func testDamagedEarlierIndexDoesNotStopSaving() throws {
        for damage in ["DELETE FROM words_config", "DROP TABLE words_config", "UPDATE words_config SET v = 99"] {
            var note = try add("Kept", "persimmon", images: ["tiramisu"])
            let gone = try add("Gone", images: [])
            store = nil
            // The shell can switch off the protection that keeps the app from doing this.
            let shell = Process()
            shell.executableURL = URL(filePath: "/usr/bin/sqlite3")
            shell.arguments = [url.path, ".dbconfig defensive off", damage, "PRAGMA user_version = 2"]
            shell.standardOutput = FileHandle.nullDevice
            try shell.run()
            shell.waitUntilExit()
            XCTAssertEqual(shell.terminationStatus, 0)
            for text in ["medlar", "quince"] {
                store = try Store(url: url)
                note.text = text
                try store.flush(note)
                XCTAssertEqual(try store.load().first { $0.id == note.id }?.text, text)
                XCTAssertEqual(try find(text).notes.map(\.id), [note.id])
                XCTAssertEqual(try find("tiramisu").notes.map(\.id), [note.id])
                store = nil
            }
            store = try Store(url: url)
            try store.erase([gone, note])
            XCTAssertEqual(try store.load(), [])
            store = nil
            try FileManager.default.removeItem(at: folder)
            store = try Store(url: url)
        }
    }

    @MainActor func testAnUnreadableImageDoesNotHoldUpTheOthers() throws {
        _ = NSApplication.shared
        let bad = UUID(), good = UUID(), app = App()
        try store.saveImage(Data(), as: bad)
        try store.saveImage(Data("not a picture".utf8), as: UUID())
        try store.saveImage(try screenshot("Gate 47"), as: good)
        app.store = store
        let end = Date(timeIntervalSinceNow: 15)
        while store.words(inImage: good) == nil, end > .now { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
        XCTAssertEqual(store.words(inImage: good), "Gate 47")
        XCTAssertEqual(try store.unread().count, 2)
    }

    @MainActor func testImagesOfARestoredBackupAreReadAgain() throws {
        _ = NSApplication.shared
        let id = UUID(), app = App(), backup = try Store(url: folder.appending(path: "backup.sqlite")), bytes = try screenshot("Gate 47")
        for library in [store!, backup] {
            try library.saveImage(bytes, as: id)
            app.store = library
            let end = Date(timeIntervalSinceNow: 15)
            while library.words(inImage: id) == nil, end > .now { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
            XCTAssertEqual(library.words(inImage: id), "Gate 47")
        }
    }

    @MainActor func testAppReadsImagesAndOpensAtThem() throws {
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let id = UUID()
        var note = Note(text: "flights", saved: true, title: "Trip")
        try store.saveImage(try screenshot("Gate 47 Reykjavik"), as: id)
        note.images = [Placed(id: id, frame: CGRect(x: 10, y: 1500, width: 280, height: 96))]
        try store.flush(note)
        app.store = store
        defer {
            app.list.orderOut(nil)
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        let end = Date(timeIntervalSinceNow: 15)
        while store.words(inImage: id) == nil, end > .now { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
        app.showList()
        app.list.filter.stringValue = "reykjavik"
        app.list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        XCTAssertEqual(app.list.shown.map(\.id), [note.id])
        app.list.choose?(app.list.rows[0])
        let panel = try XCTUnwrap(app.panels.first { $0.note.id == note.id }), image = try XCTUnwrap(panel.editor.pictures.first)
        XCTAssertTrue(panel.editor.visibleRect.contains(image.frame))
        // The keyboard stays in the text, or Delete would remove the image.
        XCTAssertTrue(panel.firstResponder === panel.editor)
    }
}
