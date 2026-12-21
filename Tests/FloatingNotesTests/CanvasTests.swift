import AppKit
import XCTest
@testable import FloatingNotes

final class CanvasTests: XCTestCase {
    private let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
        super.tearDown()
    }

    @MainActor private func open(_ note: Note = Note(), store: Store? = nil) throws -> Panel {
        _ = NSApplication.shared
        let panel = Panel(note, store: try store ?? Store(url: url), frame: CGRect(x: 100, y: 100, width: 400, height: 440))
        panel.makeKeyAndOrderFront(nil)
        addTeardownBlock { @MainActor in panel.orderOut(nil) }
        return panel
    }

    /// Each click or key is its own undo step, as in the running app.
    @MainActor private func step() {
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
        while let event = NSApp.nextEvent(matching: .applicationDefined, until: nil, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
    }

    private var png: Data {
        let image = NSImage(size: CGSize(width: 200, height: 100), flipped: false) { area in
            NSColor.systemRed.setFill()
            area.fill()
            return true
        }
        return NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    }

    @MainActor func testImagesAndDrawingSurviveUndoAndRestart() throws {
        let store = try Store(url: url)
        let panel = try open(store: store)
        let editor = panel.editor
        editor.insertText("Above", replacementRange: NSRange(location: 0, length: 0))
        panel.addImage(png, at: CGPoint(x: 30, y: 300))
        step()
        let picture = try XCTUnwrap(editor.pictures.first)
        XCTAssertEqual(picture.frame, CGRect(x: 30, y: 300, width: 200, height: 100))
        XCTAssertNotNil(try store.image(picture.id))
        // The page grows to hold it.
        XCTAssertGreaterThanOrEqual(editor.frame.height, 400)
        editor.setInk([Stroke(color: "Coral", width: 4, points: [CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 60)])])
        step()
        XCTAssertEqual(panel.current.images.map(\.id), [picture.id])
        XCTAssertEqual(panel.current.ink.count, 1)

        editor.undoManager?.undo()
        XCTAssertTrue(editor.ink.strokes.isEmpty)
        editor.undoManager?.undo()
        XCTAssertTrue(editor.pictures.isEmpty)
        editor.undoManager?.redo()
        editor.undoManager?.redo()
        XCTAssertEqual(editor.placed, [Placed(id: picture.id, frame: picture.frame)])
        XCTAssertEqual(editor.ink.strokes.count, 1)

        // Text edits above do not move it.
        editor.insertText("\n\n\nMore lines", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(editor.placed.first?.frame.origin, CGPoint(x: 30, y: 300))

        XCTAssertTrue(panel.flush(save: true))
        let stored = try XCTUnwrap(Store(url: url).load().first)
        let again = try open(stored)
        XCTAssertEqual(again.editor.placed, editor.placed)
        XCTAssertEqual(again.editor.ink.strokes, editor.ink.strokes)
        XCTAssertEqual(again.editor.pictures.first?.image?.size, CGSize(width: 200, height: 100))
        // Opening is not an edit, so undo has nothing to take away.
        XCTAssertFalse(again.editor.undoManager?.canUndo ?? false)
        XCTAssertEqual(again.current, stored)
    }

    /// The text alone is shorter than the page with pictures. Opening must not leave the page scrolled above its top.
    @MainActor func testTallPageOpensAtTheTop() throws {
        let panel = try open()
        panel.addImage(png, at: CGPoint(x: 0, y: 600))
        let clip = try XCTUnwrap(panel.editor.enclosingScrollView?.contentView)
        clip.setBoundsOrigin(CGPoint(x: 0, y: -119))
        panel.editor.setFrameSize(panel.editor.frame.size)
        XCTAssertEqual(clip.bounds.minY, 0)
    }

    @MainActor func testMovingResizingAndDeleting() throws {
        let panel = try open()
        let editor = panel.editor
        panel.addImage(png, at: CGPoint(x: 0, y: 0))
        step()
        let picture = try XCTUnwrap(editor.pictures.first)
        func mouse(_ type: NSEvent.EventType, _ at: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: editor.convert(at, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        picture.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 50, y: 50)))
        picture.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 90, y: 70)))
        picture.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 90, y: 70)))
        step()
        XCTAssertEqual(picture.frame, CGRect(x: 40, y: 20, width: 200, height: 100))
        // From the corner it resizes and keeps its shape.
        picture.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 236, y: 116)))
        picture.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 136, y: 116)))
        picture.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 136, y: 116)))
        step()
        XCTAssertEqual(picture.frame, CGRect(x: 40, y: 20, width: 100, height: 50))
        editor.undoManager?.undo()
        XCTAssertEqual(picture.frame.size, CGSize(width: 200, height: 100))
        XCTAssertTrue(panel.firstResponder === picture)
        picture.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}",
            isARepeat: false, keyCode: 51)!)
        step()
        XCTAssertTrue(editor.pictures.isEmpty)
        XCTAssertTrue(panel.firstResponder === editor)
        editor.undoManager?.undo()
        XCTAssertEqual(editor.placed.first?.frame, CGRect(x: 40, y: 20, width: 200, height: 100))
        // Back through the move and the add, then forward again.
        editor.undoManager?.undo()
        XCTAssertEqual(editor.placed.first?.frame, CGRect(x: 0, y: 0, width: 200, height: 100))
        editor.undoManager?.undo()
        XCTAssertTrue(editor.pictures.isEmpty)
        editor.undoManager?.redo()
        editor.undoManager?.redo()
        XCTAssertEqual(editor.placed.first?.frame, CGRect(x: 40, y: 20, width: 200, height: 100))
        // A drag that outlives its picture does nothing.
        picture.removeFromSuperview()
        picture.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 10, y: 10)))
    }

    @MainActor func testDrawingAndErasing() throws {
        let panel = try open()
        let ink = panel.editor.ink
        XCTAssertNil(ink.hitTest(CGPoint(x: 20, y: 20)))
        panel.toggleDrawing()
        XCTAssertTrue(panel.firstResponder === ink)
        XCTAssertNotNil(ink.hitTest(ink.convert(CGPoint(x: 20, y: 20), to: ink.superview)))
        func mouse(_ type: NSEvent.EventType, _ at: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: ink.convert(at, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        ink.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 20, y: 20)))
        ink.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 80, y: 20)))
        ink.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 80, y: 20)))
        step()
        ink.pen = (Stroke.colors[3], Stroke.widths[2])
        ink.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 20, y: 100)))
        ink.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 20, y: 100)))
        step()
        XCTAssertEqual(ink.strokes.map(\.points.count), [2, 1])
        XCTAssertEqual(ink.strokes.last?.color, "Sky")
        XCTAssertFalse(panel.current.isBlank)
        ink.erasing = true
        ink.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 50, y: 22)))
        step()
        XCTAssertEqual(ink.strokes.map(\.points.count), [1])
        panel.editor.undoManager?.undo()
        XCTAssertEqual(ink.strokes.count, 2)
        ink.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!)
        XCTAssertFalse(ink.drawing)
        XCTAssertTrue(panel.firstResponder === panel.editor)
    }

    @MainActor func testCommandCCopiesTheFocusedTextOrPicture() throws {
        let panel = try open(Note(text: "Before café after"))
        let editor = panel.editor
        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        editor.clipboard = board
        let copy = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "c",
            charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))

        XCTAssertTrue(panel.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: 7, length: 4))
        XCTAssertTrue(panel.performKeyEquivalent(with: copy))
        XCTAssertEqual(board.string(forType: .string), "café")

        panel.addImage(png, at: CGPoint(x: 30, y: 100))
        let picture = try XCTUnwrap(editor.pictures.first)
        XCTAssertTrue(panel.makeFirstResponder(picture))
        XCTAssertTrue(panel.performKeyEquivalent(with: copy))
        XCTAssertNil(board.string(forType: .string))
        let bytes = try XCTUnwrap(Editor.imageBytes(on: board))
        let copied = try XCTUnwrap(NSImage(data: bytes))
        XCTAssertEqual(copied.size, picture.image?.size)
        XCTAssertEqual(editor.pictures.map(\.id), [picture.id])

        XCTAssertTrue(panel.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: 12, length: 5))
        XCTAssertTrue(panel.performKeyEquivalent(with: copy))
        XCTAssertEqual(board.string(forType: .string), "after")
        XCTAssertNil(Editor.imageBytes(on: board))
        XCTAssertEqual(editor.string, "Before café after")
    }

    @MainActor func testPasteAndFailedWrites() throws {
        let panel = try open()
        var errors = 0
        panel.report = { _ in errors += 1 }
        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        panel.editor.clipboard = board
        board.clearContents()
        board.setData(png, forType: .png)
        panel.editor.paste(nil)
        XCTAssertEqual(panel.editor.pictures.count, 1)
        // A copied table carries a picture of itself too. It pastes as text.
        board.clearContents()
        board.setData(png, forType: .png)
        board.setString("cell", forType: .string)
        panel.editor.paste(nil)
        XCTAssertEqual(panel.editor.string, "cell")
        XCTAssertEqual(panel.editor.pictures.count, 1)
        // Something that is not a picture is ignored.
        panel.addImage(Data("nope".utf8), at: .zero)
        XCTAssertEqual(panel.editor.pictures.count, 1)
        XCTAssertEqual(errors, 0)
    }

    @MainActor func testImageOnlyDraftsAreKeptAndUnusedImagesGo() throws {
        let store = try Store(url: url)
        let panel = try open(store: store)
        panel.addImage(png, at: .zero)
        let kept = try XCTUnwrap(panel.editor.pictures.first?.id)
        XCTAssertFalse(panel.current.isBlank)
        XCTAssertTrue(panel.flush())
        XCTAssertEqual(try store.load().first?.images.map(\.id), [kept])
        // Discarding the draft leaves its picture behind until the next launch tidies up.
        let other = UUID()
        try store.saveImage(png, as: other)
        try store.dropUnusedImages()
        XCTAssertNotNil(try store.image(kept))
        XCTAssertNil(try store.image(other))
        XCTAssertTrue(panel.flush(discard: true))
        XCTAssertTrue(try store.load().isEmpty)
        try store.dropUnusedImages()
        XCTAssertNil(try store.image(kept))
    }
}
