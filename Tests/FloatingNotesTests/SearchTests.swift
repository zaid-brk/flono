import AppKit
import SQLite3
import XCTest
@testable import FloatingNotes

final class SearchTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var url: URL { folder.appending(path: "notes.sqlite") }
    private var store: Store!

    override func setUpWithError() throws { store = try Store(url: url) }

    override func tearDown() {
        store = nil
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    @discardableResult
    private func add(_ title: String, _ text: String = "", tags: [String] = [], archived: Bool = false) throws -> Note {
        var note = Note(text: text, saved: true, title: title)
        note.tags = tags
        note.archived = archived
        try store.flush(note)
        return note
    }

    private func find(_ query: String) throws -> Found {
        search(query, in: try store.load().filter { $0.saved && $0.deleted == nil }, store)
    }
    private func titles(_ query: String) throws -> [String] { try find(query).notes.map(\.heading) }

    func testRanksTitlesThenPhrasesThenScatteredWords() throws {
        try add("Scattered", "a list of things, some grocery related")
        try add("Phrase", "remember the grocery list")
        try add("My grocery list")
        try add("Grocery list for Sunday")
        try add("Grocery list")
        try add("Other", "nothing here")
        XCTAssertEqual(try titles("grocery list"),
                       ["Grocery list", "Grocery list for Sunday", "My grocery list", "Phrase", "Scattered"])
    }

    func testFindsPrefixesAccentsInsidesAndSymbols() throws {
        try add("A", "the keynote was at a caf\u{e9}")
        try add("B", "learn C++ someday, don\u{2019}t wait")
        try add("C", "cats and cake")
        XCTAssertEqual(try titles("keyn"), ["A"])
        XCTAssertEqual(try titles("CAFE"), ["A"])
        XCTAssertEqual(try titles("note"), ["A"])
        XCTAssertEqual(try titles("c++"), ["B"])
        XCTAssertEqual(try titles("don't"), ["B"])
        XCTAssertEqual(try titles("\"cake"), [])
        XCTAssertEqual(try titles("cake OR"), [])
    }

    func testTyposOnlyWhenNothingElseMatches() throws {
        try add("Dinner", "book the restaurant")
        try add("Trip", "from Houston to Austin")
        XCTAssertEqual(try titles("restaraunt"), ["Dinner"])
        XCTAssertEqual(try find("restaraunt").words, ["restaurant"])
        XCTAssertEqual(try titles("book restaurnat"), ["Dinner"])
        XCTAssertEqual(try titles("huoston"), ["Trip"])
        XCTAssertEqual(try titles("frm"), [])
        XCTAssertEqual(try titles("zebra"), [])
        try add("Misspelled", "restaraunt")
        XCTAssertEqual(try titles("restaraunt"), ["Misspelled"])
        XCTAssertEqual(typos("teh", "the"), 1)
        XCTAssertEqual(typos("", "ab"), 2)
    }

    func testTagsNarrowTheSearch() throws {
        try add("Essay", "due friday", tags: ["school"])
        try add("Rent", "due friday", tags: ["home"])
        XCTAssertEqual(try titles("friday #school"), ["Essay"])
        XCTAssertEqual(try titles("#home due"), ["Rent"])
        XCTAssertEqual(try titles("#school"), ["Essay"])
        XCTAssertEqual(try find("#school").words, [])
    }

    func testIndexFollowsEditsDeletesRestoresAndErases() throws {
        var note = try add("Twin", "apricot")
        let twin = try add("Twin", "apricot")
        XCTAssertEqual(Set(try store.search([["apricot"]])), [note.id, twin.id])
        note.text = "blueberry"
        try store.flush(note)
        XCTAssertEqual(try store.search([["apricot"]]), [twin.id])
        XCTAssertEqual(try store.search([["blueberry"]]), [note.id])
        note.deleted = .now
        try store.flush(note)
        XCTAssertEqual(try store.search([["blueberry"]]), [])
        note.deleted = nil
        try store.flush(note)
        XCTAssertEqual(try store.search([["blueberry"]]), [note.id])
        try store.erase([note])
        XCTAssertEqual(try store.search([["blueberry"]]), [])
        XCTAssertEqual(try store.terms(near: "bluebery"), [])
        // A draft is not in the library yet.
        try store.flush(Note(text: "cranberry"))
        XCTAssertEqual(try store.search([["cranberry"]]), [])
        try add("Old", "elderberry", archived: true)
        XCTAssertEqual(try titles("elderberry"), ["Old"])
    }

    func testErasedWordsLeaveTheFile() throws {
        let note = try add("Secret", "zanzibarword")
        try add("Keep", "ordinary")
        try store.erase([note])
        store = nil
        XCTAssertNil(try Data(contentsOf: url).range(of: Data("zanzibarword".utf8)))
    }

    func testIndexesNotesFromAnEarlierBuild() throws {
        let note = try add("Before", "persimmon")
        store = nil
        try sqlite("""
            DROP TRIGGER words_replace; DROP TRIGGER words_add; DROP TRIGGER words_remove;
            DROP TABLE terms; DROP TABLE words; PRAGMA user_version = 1;
            """)
        store = try Store(url: url)
        XCTAssertEqual(try store.search([["persimmon"]]), [note.id])
        XCTAssertEqual(try store.load(), [note])
    }

    func testDamagedIndexDoesNotStopSavingOrErasing() throws {
        var note = try add("Kept", "persimmon")
        let gone = try add("Gone", "quince")
        store = nil
        try sqlite(".dbconfig defensive off", "UPDATE words_data SET block = x'ffffffffffff'")
        store = try Store(url: url)
        note.text = "medlar"
        try store.flush(note)
        try store.erase([gone])
        XCTAssertEqual(try store.load(), [note])
        // Until the next launch, search reads the notes.
        XCTAssertThrowsError(try store.search([["medlar"]]))
        XCTAssertEqual(try titles("medlar"), ["Kept"])
        store = nil
        store = try Store(url: url)
        XCTAssertEqual(try store.search([["medlar"]]), [note.id])
        XCTAssertEqual(try store.search([["quince"]]), [])
        // Erasing is also the first write after the damage in some sessions.
        store = nil
        try sqlite(".dbconfig defensive off", "UPDATE words_data SET block = x'ffffffffffff'")
        store = try Store(url: url)
        try store.erase([note])
        XCTAssertEqual(try store.load(), [])
    }

    func testBusyDatabaseKeepsTheIndex() throws {
        let note = try add("Kept", "persimmon")
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &other), SQLITE_OK)
        defer { sqlite3_close(other) }
        XCTAssertEqual(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        XCTAssertThrowsError(try store.flush(note))
        XCTAssertEqual(sqlite3_exec(other, "COMMIT", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(try store.search([["persimmon"]]), [note.id])
        try store.flush(note)
    }

    /// Damage that SQLite reports as something other than corruption. An index with unreadable settings cannot be dropped.
    func testBrokenIndexPartsDoNotStopSaving() throws {
        for (damage, rebuilt) in [("DROP TABLE words_content", true), ("DROP TABLE words", true),
                                  ("UPDATE words_data SET block = x'' WHERE id = 10", true),
                                  ("DELETE FROM words_config", false), ("DROP TABLE words_config", false)] {
            var note = try add("Kept", "persimmon")
            let gone = try add("Gone", "quince")
            store = nil
            try sqlite(".dbconfig defensive off", damage)
            for text in ["medlar", "damson"] {
                store = try Store(url: url)
                note.text = text
                try store.flush(note)
                if text == "medlar" { try store.erase([gone]) }
                XCTAssertEqual(try store.load(), [note], damage)
                XCTAssertEqual(try titles(text), ["Kept"], damage)
                store = nil
            }
            store = try Store(url: url)
            XCTAssertEqual((try? store.search([["damson"]])) == [note.id], rebuilt, damage)
            store = nil
            try FileManager.default.removeItem(at: folder)
            store = try Store(url: url)
        }
    }

    func testTypoPointsOutTypedWordsAndStaysInsideTheTag() throws {
        let text = "they gathered other things there, then bathed\nbook the restaurant"
        try add("Dinner", text, tags: ["home"])
        let found = try find("the restaraunt")
        XCTAssertEqual(found.words, ["the", "restaurant"])
        XCTAssertEqual(place(of: found.words, in: text), (text as NSString).range(of: "the restaurant"))
        try add("Same typo", "restaraunt", tags: ["work"])
        XCTAssertEqual(try titles("restaraunt #home"), ["Dinner"])
    }

    func testEitherApostropheLeadsToTheLine() throws {
        let text = "first line\nplease don\u{2019}t forget"
        try add("Note", text)
        try add("Don\u{2019}t")
        XCTAssertEqual(try titles("don't"), ["Don\u{2019}t", "Note"])
        for query in ["don't", "don\u{2019}t"] {
            let words = try find(query).words
            XCTAssertEqual(place(of: words, in: text), NSRange(location: 18, length: 5))
            XCTAssertEqual(excerpt(of: Note(text: text, title: "Note"), words), "please don\u{2019}t forget")
            XCTAssertEqual(matches(of: words, in: "don\u{2019}t").count, 1)
        }
    }

    func testJoinedScriptsAlwaysLookInsideWords() throws {
        for index in 0..<8 { try add("\(index)", "\u{4F1A}\u{8B70}") }
        try store.flush((0..<150).map { Note(text: "\u{7B2C}\($0)\u{56DE}\u{4F1A}\u{8B70}", saved: true) })
        try add("Inside", "\u{660E}\u{65E5}\u{306E}\u{4F1A}\u{8B70}")
        XCTAssertEqual(try titles("\u{4F1A}\u{8B70}").count, 159)
    }

    private func sqlite(_ sql: String...) throws {
        let task = Process()
        task.executableURL = URL(filePath: "/usr/bin/sqlite3")
        task.arguments = [url.path] + sql
        try task.run()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0)
    }

    func testPassageAndExcerpt() {
        let text = "winter\n\u{2610} pack skis\nthe long drive up to the cabin takes all day so pack winter boots early"
        let words = ["winter", "pack"]
        let hit = place(of: words, in: text)!
        // Both words are on the last line, where pack comes first.
        XCTAssertEqual(hit.location, (text as NSString).range(of: "pack winter").location)
        XCTAssertEqual(excerpt(of: Note(text: text, title: "Trip"), words), "\u{2026}cabin takes all day so pack winter boots early")
        XCTAssertEqual(excerpt(of: Note(text: text, title: "Trip"), ["skis"]), "pack skis")
        // The title already shows a match on the first line.
        XCTAssertEqual(excerpt(of: Note(text: text), ["winter"]), "pack skis")
        XCTAssertNil(excerpt(of: Note(title: "Trip"), ["trip"]))
        XCTAssertNil(place(of: ["absent"], in: text))
        XCTAssertNil(place(of: [], in: text))
        XCTAssertEqual(place(of: ["note"], in: "keynote note")?.location, 8)
    }

    @MainActor func testJumpPutsTheCursorAfterTheMatch() throws {
        let note = try add("Long", String(repeating: "line\n", count: 200) + "needle here\n")
        let panel = Panel(note, store: store, frame: CGRect(x: 0, y: 0, width: 400, height: 440))
        panel.jump(to: place(of: ["needle"], in: note.text)!)
        XCTAssertEqual(panel.editor.selectedRange(), NSRange(location: 1006, length: 0))
        XCTAssertGreaterThan(panel.current.scroll, 1000)
        panel.jump(to: NSRange(location: 5000, length: 3))
        XCTAssertEqual(panel.editor.selectedRange().location, 1006)
    }

    /// The find bar pushes the top of the page down, to a negative scroll position.
    @MainActor func testFindBarCoversNothingAndIsNotSavedAsScrolling() throws {
        let note = try add("Top", String(repeating: "line\n", count: 80))
        let panel = Panel(note, store: store, frame: CGRect(x: 0, y: 0, width: 400, height: 440))
        let sender = NSMenuItem(), clip = try XCTUnwrap(panel.editor.superview as? NSClipView)
        sender.tag = NSTextFinder.Action.showFindInterface.rawValue
        panel.editor.performTextFinderAction(sender)
        panel.contentView?.layoutSubtreeIfNeeded()
        let bar = clip.contentInsets.top
        XCTAssertGreaterThan(bar, 0)
        clip.scroll(to: CGPoint(x: 0, y: -bar))
        panel.editor.insertText("new\n", replacementRange: NSRange(location: 25, length: 0))
        XCTAssertEqual(clip.bounds.minY, -bar)
        XCTAssertEqual(panel.current.scroll, 0)
    }

    /// The target is 100 ms from a change to the first results.
    func testTenThousandNotes() throws {
        let words = try String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8).split(separator: "\n")
        var random = SystemRandomNumberGenerator()
        var notes = [Note]()
        for index in 0..<10_000 {
            let text = (0..<80).map { _ in words[Int.random(in: 0..<20_000, using: &random) * 11] }.joined(separator: " ")
            notes.append(Note(text: text + (index == 7000 ? "\nthe quiet restaurant by the harbor" : ""), saved: true, title: "Note \(index)"))
        }
        try store.flush(notes)
        for query in ["a", "no", "note", "note 70", "restaurant harbor", "restaraunt", "qqqqq", "over the s",
                      words.prefix(100).joined(separator: " ")] {
            let times = (0..<5).map { _ in ContinuousClock().measure { _ = search(query, in: notes, store) } }.sorted()
            print("search", query.prefix(20), times[2], times[4])
            XCTAssertLessThan(times[2], .milliseconds(250), query)
        }
        XCTAssertEqual(search("restaraunt harbor", in: notes, store).notes.map(\.title), ["Note 7000"])
    }
}
