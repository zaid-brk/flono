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
        let school = try XCTUnwrap(picker.item(withTitle: "School")?.submenu)
        let courses = try XCTUnwrap(school.item(withTitle: "Courses")?.submenu)
        let database = try XCTUnwrap(courses.item(withTitle: "Databases"))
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
}
