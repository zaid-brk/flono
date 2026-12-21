import AppKit
import XCTest
@testable import FloatingNotes

final class FormatTests: XCTestCase {
    private let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
        super.tearDown()
    }

    @MainActor private func open(_ note: Note = Note()) throws -> Panel {
        _ = NSApplication.shared
        let panel = Panel(note, store: try Store(url: url), frame: CGRect(x: 100, y: 100, width: 400, height: 440))
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(panel.editor)
        addTeardownBlock { @MainActor in panel.orderOut(nil) }
        return panel
    }

    /// One keystroke at a time, each in its own pass of the run loop, as real typing is.
    @MainActor private func type(_ text: String, in editor: Editor) {
        for letter in text {
            if letter == "\n" { editor.insertNewline(nil) }
            else { editor.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0)) }
            pass()
        }
    }

    /// Undo steps end with the event that made them.
    @MainActor private func pass() {
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
        while let event = NSApp.nextEvent(matching: .applicationDefined, until: nil, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.001))
    }

    @MainActor private func font(_ editor: Editor, _ at: Int) -> NSFont? {
        editor.textStorage?.attribute(.font, at: at, effectiveRange: nil) as? NSFont
    }

    @MainActor func testTypingMakesListsHeadingsAndChecklists() throws {
        let editor = try open().editor
        type("# Trip\n- one\ntwo\n\n[] pack\ntickets\n\nend", in: editor)
        XCTAssertEqual(editor.string, "Trip\n\u{2022} one\n\u{2022} two\n\u{2610} pack\n\u{2610} tickets\nend")
        let format = try XCTUnwrap(editor.format)
        XCTAssertEqual(format.headings, [0])
        XCTAssertEqual(format.items.map(\.at), [17, 24])
        XCTAssertEqual(Set(format.items.map(\.id)).count, 2)
        XCTAssertEqual(font(editor, 0)?.pointSize, 18)
        XCTAssertEqual(font(editor, 8)?.pointSize, 15)
        // Only at the start of a line.
        type(" - # [] ok", in: editor)
        XCTAssertTrue(editor.string.hasSuffix("end - # [] ok"))
    }

    @MainActor func testUndoBringsBackWhatWasTyped() throws {
        for (typed, made) in [("# ", ""), ("- ", "\u{2022} "), ("[] ", "\u{2610} ")] {
            let editor = try open().editor
            type("a\n" + typed, in: editor)
            XCTAssertEqual(editor.string, "a\n" + made)
            editor.undoManager?.undo()
            XCTAssertEqual(editor.string, "a\n" + typed)
            type("x", in: editor)
            XCTAssertEqual(editor.string, "a\n" + typed + "x")
            XCTAssertNil(editor.format)
        }
    }

    @MainActor func testEverythingSurvivesUndoHideAndRestart() throws {
        let panel = try open()
        let editor = panel.editor
        type("# Plan\n[] first\nsecond", in: editor)
        editor.setSelectedRange(NSRange(location: 7, length: 5))
        editor.toggleStrong()
        pass()
        let before = editor.format
        XCTAssertEqual(before?.bold, [.init(at: 7, length: 5)])
        // Checking keeps the identity of the item.
        editor.setSelectedRange(NSRange(location: 8, length: 0))
        editor.toggleChecked()
        pass()
        XCTAssertEqual(editor.string, "Plan\n\u{2611} first\n\u{2610} second")
        XCTAssertEqual(editor.format?.items, before?.items)
        XCTAssertNotNil(editor.textStorage?.attribute(.strikethroughStyle, at: 8, effectiveRange: nil))
        editor.undoManager?.undo()
        XCTAssertEqual(editor.string, "Plan\n\u{2610} first\n\u{2610} second")
        XCTAssertEqual(editor.format, before)
        XCTAssertNil(editor.textStorage?.attribute(.strikethroughStyle, at: 8, effectiveRange: nil))
        editor.undoManager?.undo()
        XCTAssertEqual(editor.format?.bold, [])
        editor.undoManager?.redo()
        editor.undoManager?.redo()
        XCTAssertEqual(editor.string, "Plan\n\u{2611} first\n\u{2610} second")
        let after = editor.format
        XCTAssertEqual(after?.items, before?.items)
        XCTAssertEqual(after?.bold, before?.bold)
        // Deleting everything and undoing restores it all too.
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        pass()
        XCTAssertNil(editor.format)
        editor.undoManager?.undo()
        XCTAssertEqual(editor.format, after)

        XCTAssertTrue(panel.flush())
        let stored = try XCTUnwrap(Store(url: url).load().first)
        XCTAssertEqual(stored.format, after)
        let again = try open(stored)
        XCTAssertEqual(again.editor.string, editor.string)
        XCTAssertEqual(again.editor.format, after)
        XCTAssertEqual(font(again.editor, 0)?.pointSize, 18)
        XCTAssertEqual(again.current, stored)
    }

    @MainActor func testOldNotesAreLeftAlone() throws {
        let text = "# not a heading\n- dash\n[] box\n\u{0645}\u{0631}\u{062D}\u{0628}\u{0627} \u{1F600}\r\nwindows\n"
        let panel = try open(Note(text: text, saved: true))
        XCTAssertEqual(panel.editor.string, text)
        XCTAssertNil(panel.current.format)
        let json = try JSONEncoder().encode(panel.current)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("format"))
        // Positions past the end, for example after an older build shortened the text, are ignored.
        let broken = Format(bold: [.init(at: 3, length: 900), .init(at: 5000, length: 2)], headings: [0, 77, -4],
                            items: [.init(id: UUID(), at: 99), .init(id: UUID(), at: 1)])
        let odd = try open(Note(text: "Short", format: broken))
        XCTAssertEqual(odd.editor.string, "Short")
        XCTAssertEqual(odd.editor.format, Format(bold: [.init(at: 3, length: 2)], headings: [0]))
    }

    @MainActor func testEditingAroundMarks() throws {
        let editor = try open().editor
        type("[] one\ntwo", in: editor)
        // The cursor never sits before the box. Left from the first letter goes up a line.
        editor.setSelectedRange(NSRange(location: 6, length: 0))
        XCTAssertEqual(editor.selectedRange().location, 8)
        editor.moveLeft(nil)
        XCTAssertEqual(editor.selectedRange().location, 5)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertEqual(editor.selectedRange().location, 2)
        // Deleting forward at the end of an item joins them without a stray box.
        editor.setSelectedRange(NSRange(location: 5, length: 0))
        editor.deleteForward(nil)
        pass()
        XCTAssertEqual(editor.string, "\u{2610} onetwo")
        editor.undoManager?.undo()
        XCTAssertEqual(editor.string, "\u{2610} one\n\u{2610} two")
        // Return in the middle splits an item. Backspace at its start makes it ordinary text.
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        type("\n", in: editor)
        XCTAssertEqual(editor.string, "\u{2610} on\n\u{2610} e\n\u{2610} two")
        XCTAssertEqual(Set(editor.format?.items.map(\.id) ?? []).count, 3)
        editor.deleteBackward(nil)
        XCTAssertEqual(editor.string, "\u{2610} on\ne\n\u{2610} two")
        // Whole lines can go without touching the next box.
        editor.insertText("", replacementRange: NSRange(location: 0, length: 5))
        XCTAssertEqual(editor.string, "e\n\u{2610} two")
    }

    @MainActor func testMenuCommandsCoverEveryLineOnce() throws {
        let editor = try open().editor
        type("a\nb\nc", in: editor)
        editor.selectAll(nil)
        editor.toggleBullets()
        XCTAssertEqual(editor.string, "\u{2022} a\n\u{2022} b\n\u{2022} c")
        editor.selectAll(nil)
        editor.toggleChecklist()
        XCTAssertEqual(editor.string, "\u{2610} a\n\u{2610} b\n\u{2610} c")
        editor.selectAll(nil)
        editor.toggleChecked()
        XCTAssertEqual(editor.string, "\u{2611} a\n\u{2611} b\n\u{2611} c")
        editor.selectAll(nil)
        editor.toggleHeading()
        XCTAssertEqual(editor.string, "a\nb\nc")
        XCTAssertEqual(editor.format?.headings, [0, 2, 4])
        editor.selectAll(nil)
        editor.toggleHeading()
        XCTAssertNil(editor.format)
        // Text typed after a heading is not one.
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.toggleHeading()
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        type("\nplain", in: editor)
        XCTAssertEqual(editor.string, "a\nplain\nb\nc")
        XCTAssertEqual(editor.format?.headings, [0])
    }

    @MainActor func testTypingInTheMiddleOfALineStaysThere() throws {
        let editor = try open().editor
        for start in ["# one two", "[] one two", "one two"] {
            type(start, in: editor)
            editor.setSelectedRange(NSRange(location: editor.selectedRange().location - 4, length: 0))
            type("xyz", in: editor)
            XCTAssertTrue(editor.string.hasSuffix("onexyz two"), editor.string)
            editor.selectAll(nil)
            editor.deleteBackward(nil)
            editor.deleteBackward(nil)
        }
    }

    @MainActor func testJoiningTextToAHeadingMakesOneHeading() throws {
        let editor = try open().editor
        type("# one\ntwo", in: editor)
        editor.setSelectedRange(NSRange(location: 3, length: 0))
        editor.deleteForward(nil)
        XCTAssertEqual(editor.string, "onetwo")
        XCTAssertEqual(editor.format?.headings, [0])
        XCTAssertEqual(font(editor, 5)?.pointSize, 18)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.deleteBackward(nil)
        XCTAssertNil(editor.format)
        XCTAssertEqual(font(editor, 5)?.pointSize, 15)
    }

    @MainActor func testChangesStartingInsideAMarkTakeAllOfIt() throws {
        for (key, expected) in [("", "one"), ("X", "Xone")] {
            let editor = try open().editor
            type("[] one", in: editor)
            editor.setSelectedRange(NSRange(location: 1, length: 1))
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 2))
            if key.isEmpty { editor.deleteBackward(nil) } else { type(key, in: editor) }
            XCTAssertEqual(editor.string, expected)
            XCTAssertNil(editor.format)
        }
    }

    @MainActor func testShrinkingASelectionPastAMark() throws {
        let panel = try open()
        let editor = panel.editor
        type("a\n[] one", in: editor)
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        for _ in 0..<3 { editor.moveLeftAndModifySelection(nil) }
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 4))
        for _ in 0..<3 { editor.moveRightAndModifySelection(nil) }
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 4, length: 0))
        // Up from the first letter of a first line that is an item goes to the title.
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        type("[] one", in: editor)
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        editor.doCommand(by: #selector(NSResponder.moveUp))
        XCTAssertNotNil(panel.titleField.currentEditor())
    }

    @MainActor func testInputMethodOverASelectionStartingInAMark() throws {
        let editor = try open().editor
        type("[] one", in: editor)
        editor.setSelectedRange(NSRange(location: 1, length: 1))
        editor.setMarkedText("k", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.setMarkedText("\u{304B}", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.insertText("\u{304B}", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(editor.string, "\u{304B}one")
    }

    @MainActor func testReturnBeforeTheWordsKeepsTheItem() throws {
        let editor = try open().editor
        type("[] one", in: editor)
        let id = editor.format?.items.first?.id
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        type("\n", in: editor)
        XCTAssertEqual(editor.string, "\u{2610} \n\u{2610} one")
        XCTAssertEqual(editor.format?.items.last?.id, id)
        XCTAssertNotEqual(editor.format?.items.first?.id, id)
        XCTAssertEqual(editor.selectedRange().location, 5)
    }

    @MainActor func testPasteBringsNoStyles() throws {
        let editor = try open().editor
        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([NSAttributedString(string: "Huge", attributes: [.font: NSFont.systemFont(ofSize: 60)])])
        XCTAssertTrue(editor.readSelection(from: board))
        XCTAssertEqual(editor.string, "Huge")
        XCTAssertEqual(font(editor, 0), .systemFont(ofSize: 15))
        XCTAssertNil(editor.format)
    }

    @MainActor func testCheatSheetOpensBesideTheNoteAndLeavesItTheKeyboard() throws {
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        app.store = try Store(url: url)
        defer {
            app.cheatSheet.dismiss()
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        app.toggle()
        let panel = try XCTUnwrap(app.panels.first)
        let slash = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                     windowNumber: panel.windowNumber, context: nil, characters: "/",
                                     charactersIgnoringModifiers: "/", isARepeat: false, keyCode: 44)!
        XCTAssertTrue(panel.performKeyEquivalent(with: slash))
        XCTAssertTrue(app.cheatSheet.isVisible)
        XCTAssertFalse(app.cheatSheet.isKeyWindow)
        XCTAssertFalse(app.cheatSheet.frame.intersects(panel.frame))
        // On a short screen the sheet scrolls, starting at the top.
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let scroll = try XCTUnwrap(all(app.cheatSheet.contentView!).first { $0 is NSScrollView } as? NSScrollView)
        app.cheatSheet.show(.off, .off, at: CGRect(x: 100, y: 100, width: 400, height: 300))
        let list = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(list.frame.height, 600)
        XCTAssertLessThanOrEqual(scroll.frame.height, 300)
        XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1)
        XCTAssertTrue(panel.firstResponder === panel.editor)
        XCTAssertTrue(panel.performKeyEquivalent(with: slash))
        XCTAssertFalse(app.cheatSheet.isVisible)
    }

    @MainActor func testCommandFSearchesTheOpenCheatSheet() throws {
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        app.store = try Store(url: url)
        defer {
            app.cheatSheet.dismiss()
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        app.toggle()
        let panel = try XCTUnwrap(app.panels.first), sheet = app.cheatSheet
        let find = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                    windowNumber: panel.windowNumber, context: nil, characters: "f",
                                    charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3)!
        app.toggleCheatSheet()
        let all = sheet.shown.count
        XCTAssertTrue(panel.performKeyEquivalent(with: find))
        XCTAssertTrue(sheet.isKeyWindow)
        let field = try XCTUnwrap(sheet.filter.currentEditor() as? NSTextView)
        field.insertText("remind", replacementRange: field.selectedRange())
        XCTAssertEqual(sheet.shown, ["Remind me, or about this item"])
        field.insertText("zzz", replacementRange: field.selectedRange())
        XCTAssertEqual(sheet.shown, [])
        // Escape shows everything again and gives the note the keyboard.
        XCTAssertTrue(sheet.control(sheet.filter, textView: field, doCommandBy: #selector(NSResponder.cancelOperation)))
        XCTAssertEqual(sheet.shown.count, all)
        XCTAssertTrue(sheet.isVisible && panel.isKeyWindow)
        XCTAssertTrue(panel.performKeyEquivalent(with: find))
        sheet.dismiss()
        XCTAssertTrue(panel.isKeyWindow)
        // Without the sheet, the note's own find bar opens.
        XCTAssertTrue(panel.performKeyEquivalent(with: find))
        XCTAssertFalse(sheet.isVisible)
        XCTAssertEqual(panel.editor.enclosingScrollView?.isFindBarVisible, true)
    }

    @MainActor func testLeavingTheCheatSheetSearchLetsGoOfTheKeyboard() throws {
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        app.store = try Store(url: url)
        defer {
            app.list.orderOut(nil)
            app.cheatSheet.dismiss()
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        app.toggle()
        app.newNote()
        let first = try XCTUnwrap(app.panels.first), second = try XCTUnwrap(app.panels.last), sheet = app.cheatSheet
        XCTAssertFalse(first === second)
        func escape() throws {
            let field = try XCTUnwrap(sheet.filter.currentEditor() as? NSTextView)
            XCTAssertTrue(sheet.control(sheet.filter, textView: field, doCommandBy: #selector(NSResponder.cancelOperation)))
            XCTAssertTrue(sheet.isVisible)
        }
        app.toggleCheatSheet()
        // The list opened during a search goes back to the note.
        sheet.find()
        app.showList()
        XCTAssertTrue(app.list.isVisible)
        app.list.cancel?()
        XCTAssertTrue(second.isKeyWindow)
        // Without the last note used, another visible one gets the keyboard.
        second.close()
        XCTAssertNil(app.lastFocused)
        sheet.find()
        try escape()
        XCTAssertTrue(first.isKeyWindow)
        // Without any note, nothing in the app keeps it.
        first.orderOut(nil)
        sheet.find()
        try escape()
        XCTAssertFalse(sheet.isKeyWindow)
    }

    @MainActor func testCheatSheetWords() {
        func found(_ query: String) -> [String] {
            CheatSheet.groups.flatMap { group in
                group.1.filter { CheatSheet.matches(query, "\($0.0) \($0.1) \(group.0)") }.map(\.1)
            }
        }
        XCTAssertTrue(found("command b").contains("Bold"))
        XCTAssertEqual(found("cmd-shift-r"), ["Undo, redo", "Remind me, or about this item"])
        XCTAssertEqual(found("\u{21E7}\u{2318}R"), found("cmd-shift-r"))
        XCTAssertEqual(found("option command return"), ["Open original source"])
        XCTAssertEqual(found("capture area"), ["Save a screen area"])
        XCTAssertEqual(found("capture escape"), ["Cancel capture"])
        XCTAssertTrue(CheatSheet.matches("ctrl shift c", Binding.captureC.rawValue))
        XCTAssertTrue(found("escape").contains("Stop drawing"))
        XCTAssertTrue(found("esc").contains("Stop drawing"))
        XCTAssertTrue(found("[x]").contains("Checked item"))
        XCTAssertTrue(found("#").contains("Heading"))
        XCTAssertEqual(found("drawing").count, 6)
        XCTAssertEqual(found("copy image"), ["Copy the image"])
        XCTAssertEqual(found("  ").count, CheatSheet.groups.map(\.1.count).reduce(0, +))
    }
}
