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
        // No note shares three words, but several notes use each of these.
        let notes = [filed("Midterm covers recursion and pointers", school), filed("Professor moved the midterm", school),
                     filed("Recursion homework from the professor", school),
                     filed("Book the hotel in Kyoto", trip)]
        XCTAssertEqual(Bookmark.suggestion(for: Note(text: "Ask professor about recursion on the midterm"), from: notes, bookmarks: all), school)
        // Words found under both say nothing.
        let shared = [filed("Meeting budget tomorrow", school), filed("Meeting budget tomorrow", trip)]
        XCTAssertNil(Bookmark.suggestion(for: Note(text: "Meeting budget tomorrow"), from: shared, bookmarks: all))
        // Two ordinary words in a long note are not enough.
        let long = "professor midterm " + (0..<20).map { "filler\($0)" }.joined(separator: " ")
        XCTAssertNil(Bookmark.suggestion(for: Note(text: long), from: notes, bookmarks: all))
        XCTAssertTrue(Bookmark.ranked(for: Note(text: "groceries"), from: notes, bookmarks: all).isEmpty)
    }

    func testSuggestionStaysQuietForOrdinaryNotes() {
        let other = Bookmark(name: "Zebra", accent: .mint)
        for (name, text) in [("To do", "What to do about rent"), ("Me", "Remind me to buy milk"), ("How to", "Ask how to get there"),
                             ("C++", "Buy vitamin C"), ("Work", "Does this work tomorrow"), ("Orange", "Buy orange juice")] {
            XCTAssertNil(Bookmark.suggestion(for: Note(text: text), from: [], bookmarks: [Bookmark(name: name, accent: .sky), other]), name)
        }
        // A bookmark with many notes holds many everyday words.
        let school = Bookmark(name: "School", accent: .sky), trip = Bookmark(name: "Japan trip", accent: .coral)
        let notes = [
            "Call the registrar tomorrow about the transcript",
            "Email professor before Friday and send the draft",
            "Need to finish homework this week, start with chapter three",
            "Meeting with advisor Monday morning",
            "Remember to print the form and pick up the books",
            "Lunch with the study group, bring money for the room",
            "Check the schedule, office hours changed to evening",
            "Order the lab kit online and look for a cheaper calculator",
        ].map { Note(text: $0, saved: true, bookmarkID: school.id) }
        for text in ["Call mom tomorrow morning", "Pick up groceries, need money for lunch", "Order new shoes online this week",
                     "Send the landlord an email before Friday", "Dentist Monday morning, check the time"] {
            XCTAssertNil(Bookmark.suggestion(for: Note(text: text), from: notes, bookmarks: [school, trip]), text)
        }
        XCTAssertEqual(Bookmark.suggestion(for: Note(text: "School homework"), from: notes, bookmarks: [school, trip]), school)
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
        var a = Bookmark(name: "A", accent: .sky)
        let b = Bookmark(name: "B", accent: .sky, parentID: a.id), c = Bookmark(name: "C", accent: .sky)
        a.parentID = b.id
        XCTAssertEqual(Set(Bookmark.tree([a, b, c]).map(\.bookmark.name)), ["A", "B", "C"])
        // A damaged list with one ID twice must not crash.
        XCTAssertEqual(Bookmark.ranked(for: Note(text: "C"), from: [], bookmarks: [c, c]).count, 1)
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

    @MainActor func testNotesListNamesTheBookmark() throws {
        _ = NSApplication.shared
        let trips = Bookmark(name: "Trips", accent: .coral), long = Bookmark(name: String(repeating: "Very long name ", count: 9), accent: .sky)
        let notes = [Note(text: "Lake", saved: true, bookmarkID: trips.id), Note(text: "Loose", saved: true),
                     Note(text: "Title that has to stay readable", saved: true, bookmarkID: long.id)]
        let list = NotesList()
        defer { list.orderOut(nil) }
        list.bookmarks = [trips, long]
        func labels(_ kind: NotesList.Kind, _ row: Int) throws -> [NSTextField] {
            list.show(notes, kind, at: CGRect(origin: CGPoint(x: -9000, y: -9000), size: NotesList.fullSize(kind)))
            if kind == .pull {
                list.filter.stringValue = "lake"
                list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            }
            let table = NSTableView()
            return try XCTUnwrap(list.tableView(table, viewFor: nil, row: row)).subviews.compactMap { $0 as? NSTextField }
        }
        let short = try XCTUnwrap(try labels(.saved, 0).first { $0.stringValue == "Trips" })
        XCTAssertGreaterThanOrEqual(short.frame.width, short.fittingSize.width)
        XCTAssertEqual(try labels(.saved, 1).count, 2)
        let row = try labels(.saved, 2)
        let name = try XCTUnwrap(row.first { $0.stringValue == long.name }), title = try XCTUnwrap(row.first { $0.stringValue.hasPrefix("Title") })
        XCTAssertLessThanOrEqual(title.frame.maxX, name.frame.minX)
        XCTAssertGreaterThan(title.frame.width, 150)
        XCTAssertGreaterThanOrEqual(name.frame.width, 70)
        XCTAssertFalse(try labels(.pull, 0).contains { $0.stringValue == "Trips" })
    }

    @MainActor func testListFiltersByBookmarkAndFollowsThePointer() throws {
        _ = NSApplication.shared
        let home = Bookmark(name: "Home", accent: .sky), bills = Bookmark(name: "Bills", accent: .mint, parentID: home.id)
        let old = Bookmark(name: "Old", accent: .coral)
        let notes = [Note(text: "Rent", saved: true, bookmarkID: bills.id), Note(text: "Garden", saved: true, bookmarkID: home.id),
                     Note(text: "Loose", saved: true, accent: .sky), Note(text: "Gone", saved: true, bookmarkID: UUID()),
                     Note(text: "Put away", saved: true, bookmarkID: old.id, archived: true)]
        let list = NotesList()
        defer { list.orderOut(nil) }
        func show(_ kind: NotesList.Kind) { list.show(notes, kind, at: CGRect(origin: CGPoint(x: -9000, y: -9000), size: NotesList.fullSize(kind))) }
        list.bookmarks = [home, bills, old]
        show(.saved)
        // Old has only an archived note, which this list does not show.
        XCTAssertEqual(list.chips.map(\.title), ["Home", "Bills", "Unassigned"])
        func click(_ index: Int) -> [String] { list.chips[index].performClick(nil); return list.shown.map(\.text) }
        XCTAssertEqual(click(0), ["Rent", "Garden"])
        XCTAssertEqual(click(1), ["Rent"])
        XCTAssertEqual(click(2), ["Loose", "Gone"])
        XCTAssertEqual(click(2).count, 4)
        list.table.hovered?(2)
        XCTAssertEqual(list.table.selectedRow, 2)
        list.table.hovered?(40)
        XCTAssertEqual(list.table.selectedRow, 2)
        // Scrolling moves the notes under a pointer that stays still.
        let many = (0..<30).map { Note(text: "Note \($0)", saved: true) }
        list.show(many, .saved, at: CGRect(origin: CGPoint(x: -9000, y: -9000), size: NotesList.fullSize(.saved)))
        let scroll = try XCTUnwrap(list.table.enclosingScrollView)
        let still = scroll.convert(CGPoint(x: 60, y: scroll.bounds.midY), to: nil)
        list.pointer = { still }
        list.table.point(still)
        let before = list.table.selectedRow
        list.table.scroll(CGPoint(x: 0, y: list.table.rowHeight * 5))
        XCTAssertEqual(list.table.selectedRow, before)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        XCTAssertEqual(list.table.selectedRow, before + 5)
        // Shift-Tab gets back to the search field, also after the list was opened before.
        for _ in 0..<2 {
            show(.saved)
            XCTAssertTrue(list.makeFirstResponder(list.chips[1]))
            list.selectPreviousKeyView(nil)
            XCTAssertTrue(list.firstResponder === list.chips[0])
            list.selectPreviousKeyView(nil)
            XCTAssertNotNil(list.filter.currentEditor())
        }
        // Answers that come late still show after the pointer moved the highlight, but not after a key did.
        var searches = 0
        list.search = { searches += 1; return (matching($1, $0).map { Row(note: $0) }, []) }
        list.filter.stringValue = "o"
        list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        XCTAssertGreaterThan(list.shown.count, 1)
        list.table.hovered?(1)
        list.searchAgain()
        XCTAssertEqual(searches, 2)
        _ = list.control(list.filter, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        list.searchAgain()
        XCTAssertEqual(searches, 2)
        list.search = nil
        // Buttons act on the selected row here, so the pointer must not change it on the way.
        show(.deleted)
        XCTAssertTrue(list.chips.isEmpty)
        list.table.hovered?(2)
        XCTAssertEqual(list.table.selectedRow, 0)
        list.bookmarks = []
        show(.saved)
        XCTAssertTrue(list.chips.isEmpty)
    }
}
