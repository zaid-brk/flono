import AppKit
import XCTest
@testable import FloatingNotes

/// Lists inside lists. The windows here are never shown, so these can run while the Mac is in use.
@MainActor
final class IndentTests: XCTestCase {
    private let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let tab = #selector(NSResponder.insertTab), backtab = #selector(NSResponder.insertBacktab)

    override func tearDown() async throws { try? FileManager.default.removeItem(at: url) }

    private func open(_ note: Note = Note()) throws -> Panel {
        _ = NSApplication.shared
        let panel = Panel(note, store: try Store(url: url), frame: CGRect(x: 100, y: 100, width: 400, height: 440))
        panel.makeFirstResponder(panel.editor)
        return panel
    }

    private func type(_ text: String, in editor: Editor) {
        for letter in text {
            switch letter {
            case "\n": press(#selector(NSResponder.insertNewline), in: editor)
            case "\t": press(tab, in: editor)
            default:
                editor.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0))
                pass()
            }
        }
    }

    private func press(_ key: Selector, in editor: Editor) {
        editor.doCommand(by: key)
        pass()
    }

    /// Undo steps end with the event that made them.
    private func pass() {
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
        while let event = NSApp.nextEvent(matching: .applicationDefined, until: nil, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.001))
    }

    /// Bullets as "-" and boxes as "o" and "x", with a dot for each level.
    private func outline(_ editor: Editor) -> [String] {
        editor.string.replacingOccurrences(of: "\t", with: ".").replacingOccurrences(of: "\u{2022} ", with: "-")
            .replacingOccurrences(of: "\u{2610} ", with: "o").replacingOccurrences(of: "\u{2611} ", with: "x")
            .components(separatedBy: "\n")
    }

    private func put(_ words: String, in editor: Editor) {
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).range(of: words).location, length: 0))
    }

    func testTabAndShiftTabMoveAnItem() throws {
        let panel = try open(), editor = panel.editor
        type("- one\n\ttwo", in: editor)
        XCTAssertEqual(outline(editor), ["-one", ".-two"])
        XCTAssertEqual(editor.selectedRange().location, editor.string.utf16.count)
        // From the middle of the words too, and the cursor stays where it was in them.
        editor.moveLeft(nil)
        press(backtab, in: editor)
        XCTAssertEqual(outline(editor), ["-one", "-two"])
        type("X", in: editor)
        XCTAssertEqual(outline(editor), ["-one", "-twXo"])
        XCTAssertNil(panel.titleField.currentEditor())
        // An item that is not nested has nowhere to go, so this is the way to the title as before.
        press(backtab, in: editor)
        XCTAssertEqual(outline(editor), ["-one", "-twXo"])
        XCTAssertNotNil(panel.titleField.currentEditor())
    }

    func testOneLevelBelowTheItemAboveAndFiveInAll() throws {
        let editor = try open().editor
        type("- a\t\t", in: editor)
        XCTAssertEqual(outline(editor), ["-a"])
        type("\nb\t\t", in: editor)
        XCTAssertEqual(outline(editor), ["-a", ".-b"])
        for letter in "cdefgh" { type("\n\(letter)\t", in: editor) }
        XCTAssertEqual(outline(editor), ["-a", ".-b", "..-c", "...-d", "....-e", ".....-f", ".....-g", ".....-h"])
        // A line that is not in the list starts over.
        let other = try open().editor
        type("- a\n\nplain\n- b\t", in: other)
        XCTAssertEqual(outline(other), ["-a", "plain", "-b"])
    }

    func testTabOutsideAListIsUnchanged() throws {
        let editor = try open().editor
        type("one\ttwo\n\tthree", in: editor)
        XCTAssertEqual(editor.string, "one\ttwo\n\tthree")
        XCTAssertNil(editor.format)
    }

    func testItemsUnderAnItemMoveWithIt() throws {
        let editor = try open().editor
        type("- a\nb\n\tc\n\td\n", in: editor)
        press(backtab, in: editor)
        type("e", in: editor)
        XCTAssertEqual(outline(editor), ["-a", "-b", ".-c", "..-d", ".-e"])
        put("b", in: editor)
        type("\t", in: editor)
        XCTAssertEqual(outline(editor), ["-a", ".-b", "..-c", "...-d", "..-e"])
        press(backtab, in: editor)
        XCTAssertEqual(outline(editor), ["-a", "-b", ".-c", "..-d", ".-e"])
    }

    func testSeveralSelectedLinesMoveTogether() throws {
        let editor = try open().editor
        type("- a\nb\nc\nd", in: editor)
        let text = editor.string as NSString
        let from = text.range(of: "b").location, to = text.range(of: "c").upperBound
        editor.setSelectedRange(NSRange(location: from, length: to - from))
        press(tab, in: editor)
        XCTAssertEqual(outline(editor), ["-a", ".-b", ".-c", "-d"])
        XCTAssertEqual((editor.string as NSString).substring(with: editor.selectedRange()), "b\n\t\u{2022} c")
        // Everything: the first item cannot move, the others can.
        editor.selectAll(nil)
        press(backtab, in: editor)
        XCTAssertEqual(outline(editor), ["-a", "-b", "-c", "-d"])
        editor.undoManager?.undo()
        XCTAssertEqual(outline(editor), ["-a", ".-b", ".-c", "-d"])
        editor.undoManager?.undo()
        XCTAssertEqual(outline(editor), ["-a", "-b", "-c", "-d"])
        editor.undoManager?.redo()
        XCTAssertEqual(outline(editor), ["-a", ".-b", ".-c", "-d"])
        // Ordinary lines in the selection stay.
        let mixed = try open().editor
        type("- a\nb\n\nplain", in: mixed)
        mixed.selectAll(nil)
        press(tab, in: mixed)
        XCTAssertEqual(outline(mixed), ["-a", ".-b", "plain"])
    }

    func testReturnAndBackspace() throws {
        let editor = try open().editor
        type("- a\n\tb\nc\n", in: editor)
        XCTAssertEqual(outline(editor), ["-a", ".-b", ".-c", ".-"])
        type("\n", in: editor)
        XCTAssertEqual(outline(editor), ["-a", ".-b", ".-c", "-"])
        type("\n", in: editor)
        XCTAssertEqual(outline(editor), ["-a", ".-b", ".-c", ""])
        put("c", in: editor)
        press(#selector(NSResponder.deleteBackward), in: editor)
        XCTAssertEqual(outline(editor), ["-a", ".-b", "-c", ""])
        press(#selector(NSResponder.deleteBackward), in: editor)
        XCTAssertEqual(outline(editor), ["-a", ".-b", "c", ""])
        // In the middle and before the words.
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).range(of: "b").upperBound, length: 0))
        type("ee", in: editor)
        editor.moveLeft(nil)
        type("\n", in: editor)
        XCTAssertEqual(outline(editor), ["-a", ".-be", ".-e", "c", ""])
        put("be", in: editor)
        type("\n", in: editor)
        XCTAssertEqual(outline(editor), ["-a", ".-", ".-be", ".-e", "c", ""])
    }

    func testReturnBeforeTheWordsOfANestedBoxKeepsTheItem() throws {
        let editor = try open().editor
        type("[] a\n\tb", in: editor)
        let before = try XCTUnwrap(editor.format?.items)
        put("b", in: editor)
        type("\n", in: editor)
        XCTAssertEqual(outline(editor), ["oa", ".o", ".ob"])
        let after = try XCTUnwrap(editor.format?.items)
        XCTAssertEqual(after.count, 3)
        XCTAssertEqual(Set(after.map(\.id)).count, 3)
        XCTAssertEqual(after.last?.id, before.last?.id)
    }

    func testMovingKeepsItemsThroughUndoCheckingAndRestart() throws {
        let panel = try open(), editor = panel.editor
        type("[] a\nb", in: editor)
        let ids = try XCTUnwrap(editor.format?.items.map(\.id))
        type("\t", in: editor)
        let nested = editor.format
        XCTAssertEqual(nested?.items.map(\.id), ids)
        XCTAssertEqual(nested?.items.map(\.at), [0, 5])
        editor.undoManager?.undo()
        XCTAssertEqual(outline(editor), ["oa", "ob"])
        XCTAssertEqual(editor.format?.items.map(\.id), ids)
        editor.undoManager?.redo()
        XCTAssertEqual(outline(editor), ["oa", ".ob"])
        XCTAssertEqual(editor.format, nested)

        editor.toggleChecked()
        pass()
        XCTAssertEqual(outline(editor), ["oa", ".xb"])
        XCTAssertEqual(editor.format, nested)
        XCTAssertNotNil(editor.textStorage?.attribute(.strikethroughStyle, at: 7, effectiveRange: nil))
        XCTAssertNil(editor.textStorage?.attribute(.strikethroughStyle, at: 5, effectiveRange: nil))

        XCTAssertTrue(panel.flush())
        let stored = try XCTUnwrap(Store(url: url).load().first), again = try open(stored).editor
        XCTAssertEqual(again.string, editor.string)
        XCTAssertEqual(again.format, nested)
        put("b", in: again)
        press(backtab, in: again)
        XCTAssertEqual(outline(again), ["oa", "xb"])
        XCTAssertEqual(again.format?.items.map(\.id), ids)
    }

    func testMarksChangeWithoutChangingTheLevel() throws {
        let editor = try open().editor
        type("- a\n\t[] b", in: editor)
        XCTAssertEqual(outline(editor), ["-a", ".ob"])
        editor.toggleBullets()
        XCTAssertEqual(outline(editor), ["-a", ".-b"])
        XCTAssertEqual(editor.selectedRange().location, editor.string.utf16.count)
        editor.toggleBullets()
        XCTAssertEqual(outline(editor), ["-a", "b"])
        XCTAssertEqual(editor.selectedRange().location, editor.string.utf16.count)
    }

    func testEditingAroundANestedMark() throws {
        let editor = try open().editor
        type("- a\n\tb\n\tc", in: editor)
        // The cursor never sits in the tabs or the mark.
        for at in 9...11 {
            editor.setSelectedRange(NSRange(location: at, length: 0))
            XCTAssertEqual(editor.selectedRange().location, 13, "\(at)")
        }
        editor.moveLeft(nil)
        XCTAssertEqual(editor.selectedRange().location, 8)
        // Joining lines leaves no stray tabs or mark.
        editor.deleteForward(nil)
        pass()
        XCTAssertEqual(outline(editor), ["-a", ".-bc"])
        editor.undoManager?.undo()
        XCTAssertEqual(outline(editor), ["-a", ".-b", "..-c"])
        // Shift and the arrows take the tabs and the mark at once, both ways.
        put("c", in: editor)
        editor.moveLeftAndModifySelection(nil)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 9, length: 4))
        editor.moveRightAndModifySelection(nil)
        XCTAssertEqual(editor.selectedRange().length, 0)
        XCTAssertEqual(editor.selectedRange().location, 13)
    }

    func testCopyAndPasteKeepLevels() throws {
        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        let editor = try open().editor, other = try open().editor
        type("- a\n\tb\n\tc", in: editor)
        (editor.clipboard, other.clipboard) = (board, board)
        editor.selectAll(nil)
        editor.copy(nil)
        other.paste(nil)
        XCTAssertEqual(other.string, editor.string)
        put("c", in: other)
        press(backtab, in: other)
        XCTAssertEqual(outline(other), ["-a", ".-b", ".-c"])
    }

    /// Where a character is drawn, and the row it is on.
    private func spot(_ editor: Editor, _ at: Int) throws -> CGPoint {
        let layout = try XCTUnwrap(editor.layoutManager), glyph = layout.glyphIndexForCharacter(at: at)
        let row = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return CGPoint(x: row.minX + layout.location(forGlyphAt: glyph).x, y: row.minY)
    }

    func testNestedItemsAreIndentedAndWrappedLinesAlign() throws {
        let editor = try open().editor
        let long = String(repeating: "word ", count: 40)
        type("- a\n\tb\n\t", in: editor)
        editor.insertText(long, replacementRange: editor.selectedRange())
        let text = editor.string as NSString, words = text.range(of: "word").location
        let first = try spot(editor, 2), second = try spot(editor, text.range(of: "b").location), third = try spot(editor, words)
        XCTAssertEqual(second.x - first.x, 22, accuracy: 0.5)
        XCTAssertEqual(third.x - first.x, 44, accuracy: 0.5)
        let wrapped = try XCTUnwrap((words..<text.length).first { try! spot(editor, $0).y > third.y })
        XCTAssertEqual(try spot(editor, wrapped).x, third.x, accuracy: 0.5)
    }

    func testClickingANestedBoxChecksIt() throws {
        let panel = try open(), editor = panel.editor
        type("[] a\n\tb", in: editor)
        let box = try spot(editor, 5), origin = editor.textContainerOrigin
        func click(_ x: CGFloat) throws {
            let point = editor.convert(CGPoint(x: origin.x + x, y: origin.y + box.y + 9), to: nil)
            editor.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        try click(box.x + 7)
        XCTAssertEqual(outline(editor), ["oa", ".xb"])
    }

    func testAReminderFollowsANestedItem() throws {
        let panel = try open(Note(saved: true)), editor = panel.editor
        type("[] a\nmilk", in: editor)
        let milk = try XCTUnwrap(editor.format?.items.last?.id)
        type("\t", in: editor)
        XCTAssertEqual(editor.openItem(at: 7), milk)
        XCTAssertEqual(editor.words(of: milk), NSRange(location: 7, length: 4))
        var note = panel.current
        note.reminders = [Reminder(item: milk, due: .now)]
        XCTAssertEqual(note.due.map(\.words), ["milk"])
        editor.toggleChecked()
        note.text = editor.string
        XCTAssertEqual(note.due, [])
        XCTAssertTrue(note.isDone(milk))
        // A new round opens it again.
        editor.open([milk])
        XCTAssertEqual(outline(editor), ["oa", ".omilk"])
        XCTAssertEqual(editor.format?.items.last?.id, milk)
    }

    func testPullAndSearchReadNestedLines() throws {
        let text = "\u{2022} House\n\t\u{2022} garage code 5580\n\t\t\u{2610} lamp: Hollow Street"
        for (query, value, line) in [("garage code", "5580", "garage code 5580"), ("lamp", "Hollow Street", "lamp: Hollow Street")] {
            let fact = try XCTUnwrap(Reader().pull(query, from: [(UUID(), Page(title: "", text: text, images: []))]).first)
            XCTAssertEqual(fact.value, value)
            XCTAssertEqual(excerpt(of: fact).line, line)
            XCTAssertEqual(place(of: fact, [], in: text), (text as NSString).range(of: value))
        }
        XCTAssertEqual(excerpt(of: Note(text: text, title: "Home"), ["lamp"]), "lamp: Hollow Street")
    }

    func testARememberedAnswerSurvivesMovingItsLine() throws {
        let store = try Store(url: url)
        var note = Note(text: "\u{2022} House\n\u{2022} gate: 5580 left", saved: true)
        let line = "\u{2022} gate: 5580 left"
        let fact = Fact(value: "5580", line: line, range: NSRange(location: 8, length: 4), start: 8, note: 0, image: nil, isAnswer: true)
        let link = try AnswerLink("gate", row: Row(note: note, fact: fact))
        for tabs in ["", "\t", "\t\t"] {
            note.text = "\u{2022} House\n" + tabs + line
            try store.flush(note)
            let found = try XCTUnwrap(link.resolve(store, files: [])?.fact)
            XCTAssertEqual(found.value, "5580")
            XCTAssertEqual(place(of: found, [], in: note.text), (note.text as NSString).range(of: "5580"))
        }
    }
}
