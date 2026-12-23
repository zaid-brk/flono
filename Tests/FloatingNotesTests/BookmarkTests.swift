import AppKit
import XCTest
@testable import FloatingNotes

final class BookmarkTests: XCTestCase {
    func testLegacyBookmarksHaveStableDistinctIdentities() throws {
        XCTAssertNil(Bookmark.legacy(.lime))
        let old = Accent.allCases.compactMap(Bookmark.legacy)
        XCTAssertEqual(Set(old.map(\.id)).count, Accent.allCases.count - 1)
        XCTAssertEqual(old, Accent.allCases.compactMap(Bookmark.legacy))
        XCTAssertEqual(try JSONDecoder().decode([Bookmark].self, from: JSONEncoder().encode(old)), old)
    }

    func testReparentingRejectsCyclesAndMissingParents() {
        let a = Bookmark(name: "School", accent: .sky)
        let b = Bookmark(name: "Courses", accent: .sky, parentID: a.id)
        let c = Bookmark(name: "Databases", accent: .coral, parentID: b.id)
        let d = Bookmark(name: "Work", accent: .mint)
        let all = [a, b, c, d]
        XCTAssertFalse(Bookmark.canMove(a.id, to: a.id, in: all))
        XCTAssertFalse(Bookmark.canMove(a.id, to: c.id, in: all))
        XCTAssertFalse(Bookmark.canMove(a.id, to: UUID(), in: all))
        XCTAssertTrue(Bookmark.canMove(c.id, to: d.id, in: all))
        XCTAssertTrue(Bookmark.canMove(b.id, to: nil, in: all))
        XCTAssertEqual(Bookmark.children(of: a.id, in: all), [b])
        XCTAssertEqual(Bookmark.children(of: nil, in: all), [a, d])
    }

    func testSuggestionLearnsOnlyFromAssignedSavedNotes() {
        let a = Bookmark(name: "First", accent: .sky)
        let b = Bookmark(name: "Second", accent: .sky)
        let bookmarks = [a, b]
        let query = Note(text: "database query indexes")
        var example = Note(text: "database query indexes transaction", saved: true)
        XCTAssertNil(Bookmark.suggestion(for: query, from: [example], bookmarks: bookmarks))
        example.bookmarkID = a.id
        XCTAssertEqual(Bookmark.suggestion(for: query, from: [example], bookmarks: bookmarks), a)
        var draft = example
        draft.saved = false
        XCTAssertNil(Bookmark.suggestion(for: query, from: [draft], bookmarks: bookmarks))
        var trash = example
        trash.deleted = .now
        XCTAssertNil(Bookmark.suggestion(for: query, from: [trash], bookmarks: bookmarks))
        var same = example
        same.id = query.id
        XCTAssertNil(Bookmark.suggestion(for: query, from: [same], bookmarks: bookmarks))
        XCTAssertNil(Bookmark.suggestion(for: Note(text: "database birds winter"), from: [example], bookmarks: bookmarks))
        var rival = example
        rival.id = UUID()
        rival.bookmarkID = b.id
        XCTAssertNil(Bookmark.suggestion(for: query, from: [example, rival], bookmarks: bookmarks))
        XCTAssertNil(Bookmark.suggestion(for: query, from: [example], bookmarks: [b]))
    }

    @MainActor func testNestedMenuAssignsAndMovesOnlyToValidDestinations() throws {
        _ = NSApplication.shared
        let root = Bookmark(name: "School", accent: .sky)
        let child = Bookmark(name: "Courses", accent: .coral, parentID: root.id)
        let grandchild = Bookmark(name: "Databases", accent: .violet, parentID: child.id)
        let other = Bookmark(name: "Work", accent: .mint)
        let all = [root, child, grandchild, other]
        var assigned: Bookmark? = nil
        var saved = all
        let picker = BookmarkMenus.choose(nil, in: all, assign: { assigned = $0 }, save: { saved = $0 })
        XCTAssertNil(picker.item(withTitle: "School")?.submenu)
        XCTAssertEqual(["School", "Courses", "Databases", "Work"].map { picker.item(withTitle: $0)?.indentationLevel }, [0, 1, 2, 0])
        let database = try XCTUnwrap(picker.item(withTitle: "Databases"))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(database.action), to: database.target, from: database))
        XCTAssertEqual(assigned, grandchild)
        let clear = try XCTUnwrap(picker.item(withTitle: "Unassigned"))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(clear.action), to: clear.target, from: clear))
        XCTAssertNil(assigned)

        let settings = BookmarkMenus.manage(root.id, in: all, save: { saved = $0 })
        let destinations = try XCTUnwrap(settings.item(withTitle: "Move To")?.submenu)
        XCTAssertNil(destinations.item(withTitle: "School"))
        XCTAssertNil(destinations.item(withTitle: "Courses"))
        XCTAssertNil(destinations.item(withTitle: "Databases"))
        let work = try XCTUnwrap(destinations.item(withTitle: "Work"))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(work.action), to: work.target, from: work))
        XCTAssertEqual(saved.first(where: { $0.id == root.id })?.parentID, other.id)
        XCTAssertEqual(saved.first(where: { $0.id == child.id }), child)
        let colors = try XCTUnwrap(settings.item(withTitle: "Color")?.submenu)
        let orange = try XCTUnwrap(colors.item(withTitle: "Orange"))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(orange.action), to: orange.target, from: orange))
        XCTAssertEqual(saved.first(where: { $0.id == root.id })?.accent, .orange)
    }

    func testNamesAndAllNotesOfABookmarkCount() {
        let school = Bookmark(name: "School", accent: .sky), trip = Bookmark(name: "Japan trip", accent: .coral)
        let all = [school, trip]
        func filed(_ text: String, _ item: Bookmark) -> Note { Note(text: text, saved: true, bookmarkID: item.id) }
        // The name alone.
        XCTAssertEqual(Bookmark.suggestion(for: Note(text: "Japan trip packing"), from: [], bookmarks: all), trip)
        // Half the name is a hint for the menu, not a suggestion.
        XCTAssertNil(Bookmark.suggestion(for: Note(text: "Japan economy"), from: [], bookmarks: all))
        XCTAssertEqual(Bookmark.ranked(for: Note(text: "Japan economy"), from: [], bookmarks: all).map(\.bookmark), [trip])
        // One word from each of two notes.
        let notes = [filed("Midterm covers recursion and pointers", school), filed("Professor moved office hours", school),
                     filed("Book the hotel in Kyoto", trip)]
        XCTAssertEqual(Bookmark.suggestion(for: Note(text: "Ask professor about midterm"), from: notes, bookmarks: all), school)
        // Words found under both say nothing.
        let shared = [filed("Meeting budget tomorrow", school), filed("Meeting budget tomorrow", trip)]
        XCTAssertNil(Bookmark.suggestion(for: Note(text: "Meeting budget tomorrow"), from: shared, bookmarks: all))
        // Two ordinary words in a long note are not enough.
        let long = "professor midterm " + (0..<20).map { "filler\($0)" }.joined(separator: " ")
        XCTAssertNil(Bookmark.suggestion(for: Note(text: long), from: notes, bookmarks: all))
        XCTAssertTrue(Bookmark.ranked(for: Note(text: "groceries"), from: notes, bookmarks: all).isEmpty)
    }

    @MainActor func testMenuOffersMatchesFirstAndEditsAnyBookmark() throws {
        _ = NSApplication.shared
        let a = Bookmark(name: "Home", accent: .sky), b = Bookmark(name: "Work", accent: .mint)
        let inside = Bookmark(name: "Invoices", accent: .coral, parentID: b.id)
        var assigned: Bookmark?, saved = [Bookmark]()
        let menu = BookmarkMenus.choose(a.id, in: [a, b, inside], likely: [b], assign: { assigned = $0 }, save: { saved = $0 })
        XCTAssertEqual(menu.items.prefix(3).map(\.title), ["Suggested", "Work", "All Bookmarks"])
        menu.performActionForItem(at: 1)
        XCTAssertEqual(assigned, b)
        let edit = try XCTUnwrap(menu.item(withTitle: "Edit Bookmarks")?.submenu)
        XCTAssertEqual(edit.items.map(\.title), ["Home", "Work", "Invoices"])
        let work = try XCTUnwrap(edit.item(withTitle: "Work")?.submenu)
        let ask = BookmarkMenus.confirmDelete
        defer { BookmarkMenus.confirmDelete = ask }
        BookmarkMenus.confirmDelete = { _ in false }
        work.performActionForItem(at: work.indexOfItem(withTitle: "Delete…"))
        XCTAssertTrue(saved.isEmpty)
        BookmarkMenus.confirmDelete = { _ in true }
        work.performActionForItem(at: work.indexOfItem(withTitle: "Delete…"))
        XCTAssertEqual(saved.map(\.name), ["Home", "Invoices"])
        XCTAssertNil(saved.last?.parentID)
    }

    func testTreeShowsOrphansAndSurvivesLoops() {
        let lost = Bookmark(name: "Lost", accent: .sky, parentID: UUID())
        let child = Bookmark(name: "Child", accent: .sky, parentID: lost.id)
        XCTAssertEqual(Bookmark.tree([child, lost]).map(\.bookmark), [lost, child])
        XCTAssertEqual(Bookmark.tree([child, lost]).map(\.depth), [0, 1])
    }

    @MainActor private func app(_ bookmarks: [Bookmark], _ notes: [Note]) throws -> App {
        _ = NSApplication.shared
        let app = App(), root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        app.store = try Store(url: root.appending(path: "notes.sqlite"))
        app.saveBookmarks(bookmarks)
        try app.store.flush(notes)
        return app
    }

    @MainActor func testDeletingABookmarkKeepsItsNotesEvenOneBeingEdited() throws {
        let gone = Bookmark(name: "Old", accent: .sky), kept = Bookmark(name: "Kept", accent: .mint)
        func note(_ text: String, _ item: Bookmark, deleted: Date? = nil) -> Note {
            Note(text: text, saved: true, accent: item.accent, bookmarkID: item.id, deleted: deleted)
        }
        let closed = note("closed", gone), open = note("open", gone), other = note("other", kept)
        let trashed = note("trashed", gone, deleted: .now)
        let app = try app([gone, kept], [closed, open, other, trashed])
        let panel = Panel(open, store: app.store, frame: CGRect(x: 0, y: 0, width: 400, height: 440))
        panel.owner = app
        app.panels = [panel]
        panel.editor.insertText("still ", replacementRange: NSRange(location: 0, length: 0))
        app.saveBookmarks(Bookmark.removing(gone.id, from: app.bookmarks))
        // Writing the open note must not bring the deleted bookmark back.
        XCTAssertTrue(panel.flush())
        let notes = Dictionary(uniqueKeysWithValues: try app.store.load().map { ($0.id, $0) })
        XCTAssertEqual(notes.count, 4)
        XCTAssertEqual(notes[open.id]?.text, "still open")
        for id in [closed.id, open.id, trashed.id] {
            XCTAssertNotNil(notes[id])
            XCTAssertNil(notes[id]?.bookmarkID)
            XCTAssertEqual(notes[id]?.accent, .lime)
        }
        XCTAssertNotNil(notes[trashed.id]?.deleted)
        XCTAssertEqual(notes[other.id]?.bookmarkID, kept.id)
        XCTAssertEqual(try app.store.bookmarks(), [kept])
    }

    @MainActor func testFilingFromTheListKeepsUnsavedTyping() throws {
        let work = Bookmark(name: "Work", accent: .mint)
        let closed = Note(text: "closed", saved: true), open = Note(text: "open", saved: true)
        let app = try app([work], [closed, open])
        let panel = Panel(open, store: app.store, frame: CGRect(x: 0, y: 0, width: 400, height: 440))
        panel.owner = app
        app.panels = [panel]
        panel.editor.insertText("still ", replacementRange: NSRange(location: 0, length: 0))
        app.fileNote(closed.id, under: work)
        app.fileNote(open.id, under: work)
        XCTAssertEqual(try app.store.savedNote(closed.id)?.bookmarkID, work.id)
        XCTAssertEqual(try app.store.savedNote(closed.id)?.accent, .mint)
        XCTAssertEqual(try app.store.savedNote(open.id)?.bookmarkID, work.id)
        XCTAssertEqual(try app.store.savedNote(open.id)?.text, "still open")
        app.fileNote(closed.id, under: nil)
        XCTAssertNil(try app.store.savedNote(closed.id)?.bookmarkID)
    }
}
