import AppKit
import XCTest
@testable import FloatingNotes

final class AnswerTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var store: Store!
    private let reader = Reader()

    override func setUpWithError() throws { store = try Store(url: folder.appending(path: "notes.sqlite")) }

    override func tearDown() {
        store = nil
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    @discardableResult
    private func add(_ title: String, _ text: String, image: String? = nil) throws -> Note {
        var note = Note(text: text, saved: true, title: title)
        if let image {
            let id = UUID()
            try store.saveImage(Data("picture".utf8), as: id)
            try store.keep(image, readIn: id)
            note.images = [Placed(id: id, frame: CGRect(x: 10, y: 900, width: 100, height: 50))]
        }
        try store.flush(note)
        return note
    }

    private func ask(_ query: String) throws -> [Row] { rows(query, in: try store.load(), store, reader).rows }

    func testAnswersComeBeforeNotesThatOnlyHoldTheWords() throws {
        try add("Cabin trip", "Bring firewood\nWifi is PineLodge, password maple-tractor-19")
        try add("Ideas", "a cabin with good wifi")
        let rows = try ask("cabin wifi")
        XCTAssertEqual(rows.map(\.note.title), ["Cabin trip", "Ideas"])
        XCTAssertEqual(rows.map(\.answer), ["maple-tractor-19", nil])
    }

    func testTitlesStayFirst() throws {
        try add("Home", "garage code 7730")
        try add("Garage", "sweep it")
        XCTAssertEqual(try ask("garage").map(\.note.title), ["Garage", "Home"])
    }

    func testClosestLinesSaySoAndGiveNoAnswer() throws {
        try add("Car", "plate KLM 4821")
        let row = try XCTUnwrap(ask("boat plate").first)
        XCTAssertNil(row.answer)
        let shown = excerpt(of: try XCTUnwrap(row.fact), isClosest: row.isClosest)
        XCTAssertEqual(shown.line, "Closest: plate KLM 4821")
        XCTAssertNil(shown.answer)
    }

    func testAChangedNoteGivesTheNewAnswer() throws {
        var note = try add("Home", "garage code 7730")
        XCTAssertEqual(try ask("garage code").first?.answer, "7730")
        note.text = "garage code 9914"
        try store.flush(note)
        XCTAssertEqual(try ask("garage code").map(\.answer), ["9914"])
    }

    func testAChangedFactGoesBeforeTheOldOne() throws {
        try add("Gym", "locker combo 14-32-6\nclass is tues 6:15am")
        XCTAssertEqual(try ask("gym locker combo").first?.answer, "14-32-6")
        // It does not say locker, so neither is certain.
        try add("gym update", "combo is now 28-5-19")
        XCTAssertEqual(try ask("gym locker combo").map(\.note.title), ["gym update", "Gym"])
        XCTAssertEqual(try ask("gym locker combo").compactMap(\.answer), [])
        try add("standup", "we push launch to Nov 18")
        try add("launch", "launch moved again, now Dec 2")
        XCTAssertEqual(try ask("launch date").first?.answer, "Dec 2")
    }

    func testNewInATitleIsNotAChange() throws {
        try add("New York trip", "hotel confirmation 4471902")
        try add("Boston", "hotel confirmation 8820417")
        XCTAssertEqual(try ask("boston hotel confirmation").first?.answer, "8820417")
    }

    func testDatesAndSpacesStayWhole() throws {
        try add("Flat", "lease ends 30 September\ngate code 7744  9912")
        XCTAssertEqual(try ask("lease end").first?.answer, "30 September")
        XCTAssertEqual(try ask("gate code").first?.answer, "7744  9912")
    }

    func testShowsTheBestLineOfANoteThatHasTheWords() throws {
        try add("Dinner", "", image: "THE COPPER LADLE\nTable 14\nTOTAL $40.59")
        let fact = try XCTUnwrap(ask("copper ladle total").first?.fact)
        XCTAssertEqual(excerpt(of: fact).line, "Image: TOTAL $40.59")
    }

    func testMarksTheRightOneOfTwoEqualValues() throws {
        let text = "seat 42A, gate 4\ncall mom\ncall"
        try add("Flight", text)
        let fact = try XCTUnwrap(ask("gate").first?.fact), place = try XCTUnwrap(FloatingNotes.place(of: fact, ["gate"], in: text))
        XCTAssertEqual(place, NSRange(location: 15, length: 1))
        XCTAssertEqual(excerpt(of: fact).answer, place)
    }

    func testEndlessTextDoesNotHoldUpTheList() throws {
        let hex = String((0..<40_000).map { "0123456789abcdef".randomElement(using: &random) ?? Character(String($0)) })
        try add("Log", "key, 5 " + hex + "\nwork email a-" + String(repeating: "a-", count: 10_000) + "\n" + String(repeating: "1,", count: 10_000))
        for query in ["gate", "work email", "work link", "work price", "work address", "when work", "work phone", "work code", "key"] {
            let start = Date()
            _ = try ask(query)
            XCTAssertLessThan(Date().timeIntervalSince(start), 1, query)
        }
    }
    private var random = SystemRandomNumberGenerator()

    func testManyNewNotesAreReadInTheBackground() throws {
        let notes = (0..<300).map { (id: UUID(), page: Page(title: "Note \($0)", text: "garage code \(7000 + $0)", images: [])) }
        let ready = expectation(description: "ready")
        reader.prepare(notes) { ready.fulfill() }
        XCTAssertEqual(reader.pull("garage code", from: notes), [])
        wait(for: [ready], timeout: 5)
        XCTAssertEqual(reader.pull("note 41 garage code", from: notes).first?.value, "7041")
        // Few changes are read at once.
        reader.prepare(notes + [(UUID(), Page(title: "", text: "shed code 12", images: []))]) { XCTFail() }
    }

    func testTagsNarrowTheNotes() throws {
        var home = try add("Home", "alarm code 7730")
        home.tags = ["home"]
        try store.flush(home)
        try add("Work", "alarm code 1122")
        XCTAssertEqual(try ask("#home alarm code").compactMap(\.answer), ["7730"])
    }

    func testLongLinesAreCutNearTheAnswer() throws {
        try add("Plumber", "\u{2610} " + String(repeating: "he talked for a while about pipes ", count: 4) + "and the shutoff code is 5580 by the way")
        let fact = try XCTUnwrap(ask("shutoff code").first?.fact), shown = excerpt(of: fact)
        XCTAssertTrue(shown.line.hasPrefix("\u{2026}"), shown.line)
        XCTAssertEqual((shown.line as NSString).substring(with: try XCTUnwrap(shown.answer)), "5580")
        let short = excerpt(of: Fact(value: "5580", line: "\u{2610} code 5580", range: NSRange(location: 7, length: 4), start: 0, note: 0, image: nil, isAnswer: true))
        XCTAssertEqual(short.line, "code 5580")
        XCTAssertEqual(short.answer, NSRange(location: 5, length: 4))
    }

    @MainActor func testCommandCCopiesOnlyAnswersAndReturnOpensThere() throws {
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString, board = NSPasteboard(name: .init(UUID().uuidString))
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let text = "Bring firewood\nWifi is PineLodge, password maple-tractor-19"
        let cabin = try add("Cabin trip", text), pass = try add("Iceland", "pack warm", image: "Boarding pass\nGate 47 Seat 12A")
        app.store = store
        app.list.clipboard = board
        defer {
            board.releaseGlobally()
            app.list.orderOut(nil)
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        func type(_ words: String) {
            app.showList()
            app.list.filter.stringValue = words
            // As after typing, with nothing selected.
            app.list.filter.currentEditor()?.selectedRange = NSRange(location: words.utf16.count, length: 0)
            app.list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        func copy() throws {
            _ = app.list.performKeyEquivalent(with: try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: app.list.windowNumber, context: nil,
                characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8)))
        }
        type("cabin wifi")
        try copy()
        XCTAssertEqual(board.string(forType: .string), "maple-tractor-19")
        XCTAssertFalse(app.list.isVisible)

        board.clearContents()
        type("boat seat")
        XCTAssertNil(app.list.rows.first?.answer)
        try copy()
        XCTAssertNil(board.string(forType: .string))

        type("cabin wifi")
        app.list.choose?(app.list.rows[0])
        var panel = try XCTUnwrap(app.panels.first { $0.note.id == cabin.id })
        XCTAssertEqual(panel.editor.selectedRange().location, (text as NSString).range(of: "maple-tractor-19").upperBound)
        type("gate")
        XCTAssertEqual(app.list.rows.first?.answer, "47")
        app.list.choose?(app.list.rows[0])
        panel = try XCTUnwrap(app.panels.first { $0.note.id == pass.id })
        XCTAssertTrue(panel.editor.visibleRect.contains(try XCTUnwrap(panel.editor.pictures.first).frame))
    }
}
