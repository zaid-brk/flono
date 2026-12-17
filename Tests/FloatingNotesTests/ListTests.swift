import AppKit
import XCTest
@testable import FloatingNotes

final class ListTests: XCTestCase {
    private let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
        super.tearDown()
    }

    @MainActor private func launch(_ notes: [Note]) throws -> App {
        _ = NSApplication.shared
        let app = App()
        let suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        app.store = try Store(url: url)
        for note in notes { try app.store.flush(note) }
        app.toggle()
        return app
    }

    private func note(_ title: String, _ text: String, age: Double) -> Note {
        Note(text: text, saved: true, modified: Date(timeIntervalSinceNow: -age), title: title)
    }

    @MainActor private func type(_ text: String, in list: NotesList) {
        list.filter.currentEditor()?.insertText(text)
    }

    @MainActor private func press(_ command: Selector, in list: NotesList) {
        list.filter.currentEditor()?.doCommand(by: command)
    }

    func testFilterNeedsEveryWordInTitleOrText() {
        let notes = [note("Winter break", "Back up my Mac", age: 1), note("", "Café budget\nwinter", age: 2)]
        XCTAssertEqual(matching(notes, "  "), notes)
        XCTAssertEqual(matching(notes, "WINTER"), notes)
        XCTAssertEqual(matching(notes, "mac wint"), [notes[0]])
        XCTAssertEqual(matching(notes, "cafe"), [notes[1]])
        XCTAssertEqual(matching(notes, "winter zebra"), [])
    }

    @MainActor func testTypeAndReturnOpensTheNoteAndLeavesTheDraftAlone() throws {
        var strip = note("Grocery list", "eggs", age: 50)
        strip.collapsed = true
        strip.fullSize = Panel.defaultSize
        let app = try launch([note("Winter break", "", age: 10), strip, note("Old", "", age: 99)])
        defer { app.panels.forEach { $0.orderOut(nil) } }
        let draft = try XCTUnwrap(app.panels.first)
        draft.editor.string = "Half a thought"
        app.showList()
        XCTAssertEqual(app.list.shown.map(\.heading), ["Winter break", "Grocery list", "Old"])
        type("groc", in: app.list)
        XCTAssertEqual(app.list.shown.map(\.heading), ["Grocery list"])
        press(#selector(NSResponder.insertNewline), in: app.list)
        XCTAssertFalse(app.list.isVisible)
        XCTAssertEqual(app.panels.count, 2)
        let opened = try XCTUnwrap(app.panels.last)
        XCTAssertEqual(opened.current.title, "Grocery list")
        XCTAssertFalse(opened.note.collapsed)
        XCTAssertTrue(opened.firstResponder === opened.editor)
        XCTAssertTrue(draft.isVisible)
        XCTAssertEqual(draft.editor.string, "Half a thought")
        // Choosing it again raises the same window.
        app.showList()
        type("groc", in: app.list)
        press(#selector(NSResponder.insertNewline), in: app.list)
        XCTAssertEqual(app.panels.count, 2)
    }

    @MainActor func testArrowsStayInRangeAndEscapeGoesBack() throws {
        let app = try launch([note("One", "", age: 1), note("Two", "", age: 2)])
        defer { app.panels.forEach { $0.orderOut(nil) } }
        app.showList()
        XCTAssertEqual(app.list.table.selectedRow, 0)
        press(#selector(NSResponder.moveUp), in: app.list)
        XCTAssertEqual(app.list.table.selectedRow, 0)
        for _ in 0..<3 { press(#selector(NSResponder.moveDown), in: app.list) }
        XCTAssertEqual(app.list.table.selectedRow, 1)
        press(#selector(NSResponder.cancelOperation), in: app.list)
        XCTAssertFalse(app.list.isVisible)
        XCTAssertEqual(app.panels.count, 1)
    }

    @MainActor func testCommandKShowsUnsavedEditsAndEscapeReturnsToTheSameNote() throws {
        let app = try launch([])
        defer { app.panels.forEach { $0.orderOut(nil) } }
        app.open(note("", "old words", age: 5))
        let panel = try XCTUnwrap(app.panels.last)
        XCTAssertTrue(panel.flush())
        panel.editor.string = "new words"
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "k", charactersIgnoringModifiers: "k",
            isARepeat: false, keyCode: 40))
        XCTAssertTrue(panel.performKeyEquivalent(with: key))
        XCTAssertTrue(app.list.isKeyWindow)
        XCTAssertEqual(app.list.shown.map(\.text), ["new words"])
        press(#selector(NSResponder.cancelOperation), in: app.list)
        XCTAssertTrue(panel.isKeyWindow)
        XCTAssertTrue(panel.firstResponder === panel.editor)
    }

    @MainActor func testEmptyStates() throws {
        let app = try launch([])
        defer { app.panels.forEach { $0.orderOut(nil) } }
        app.showList()
        XCTAssertFalse(app.list.emptyLabel.isHidden)
        XCTAssertEqual(app.list.emptyLabel.stringValue, "No saved notes")
        press(#selector(NSResponder.insertNewline), in: app.list)
        XCTAssertTrue(app.list.isVisible)
        app.toggle()
        XCTAssertFalse(app.list.isVisible)
        try app.store.flush(note("One", "", age: 1))
        app.showList()
        type("zebra", in: app.list)
        XCTAssertEqual(app.list.emptyLabel.stringValue, "No matches")
    }

    @MainActor func testOnlyTypingCountsAsAnEdit() throws {
        let app = try launch([])
        let old = note("One", "", age: 1000)
        app.open(old)
        defer { app.panels.forEach { $0.orderOut(nil) } }
        let panel = try XCTUnwrap(app.panels.last)
        panel.chooseAccent(swatches(in: panel.accentMenu())[1])
        panel.toggleCollapsed()
        panel.toggleCollapsed()
        XCTAssertEqual(panel.current.modified, old.modified)
        panel.editor.insertText("x", replacementRange: panel.editor.selectedRange())
        XCTAssertGreaterThan(panel.current.modified, old.modified)
    }

    @MainActor func testMenuShowsTheFiveNewest() throws {
        let app = try launch((1...8).map { note("Note \($0)", "", age: Double($0)) })
        defer { app.panels.forEach { $0.orderOut(nil) } }
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.map(\.title).filter { $0.hasPrefix("Note ") }, (1...5).map { "Note \($0)" })
        XCTAssertNotNil(menu.item(withTitle: "All Notes"))
    }

    @MainActor func testClickingAButtonLeavesTheCursorInTheText() throws {
        let app = try launch([])
        let panel = try XCTUnwrap(app.panels.first)
        defer { panel.orderOut(nil) }
        XCTAssertTrue(panel.closeButton.acceptsFirstResponder)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        NSApp.postEvent(click, atStart: true)
        _ = NSApp.nextEvent(matching: .leftMouseDown, until: nil, inMode: .default, dequeue: true)
        XCTAssertFalse(panel.closeButton.acceptsFirstResponder)
        XCTAssertFalse(panel.listButton.acceptsFirstResponder)
    }
}
