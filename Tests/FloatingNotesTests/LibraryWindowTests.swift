import AppKit
import XCTest
@testable import FloatingNotes

final class LibraryWindowTests: XCTestCase {
    @MainActor private func descendants(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants(of: $0) }
    }

    @MainActor func testBookmarkScopeAndSearch() throws {
        _ = NSApplication.shared
        let window = LibraryWindow()
        defer { window.close() }
        let parent = Bookmark(name: "Classes", accent: .sky)
        let child = Bookmark(name: "Systems", accent: .coral, parentID: parent.id)
        let other = Bookmark(name: "Work", accent: .mint)
        var note = Note()
        note.bookmarkID = child.id
        note.text = "Discussed distributed storage"
        var unrelated = Note()
        unrelated.bookmarkID = other.id
        unrelated.text = "Distributed storage"
        let root = try XCTUnwrap(window.contentView)
        let outline = try XCTUnwrap(descendants(of: root).compactMap { $0 as? NSOutlineView }.first)
        window.refresh(notes: [note, unrelated], bookmarks: [parent, child, other], selected: note.id)
        XCTAssertEqual(window.selectedNoteID, note.id)
        XCTAssertEqual(Set(window.visibleNotes.map(\.id)), [note.id, unrelated.id])
        XCTAssertEqual(outline.numberOfRows, 4)
        outline.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        XCTAssertEqual(window.selectedBookmarkID, parent.id)
        XCTAssertEqual(window.visibleNotes.map(\.id), [note.id])

        window.search.stringValue = "distributed"
        window.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: window.search))
        XCTAssertEqual(window.visibleNotes.map(\.id), [note.id])
        XCTAssertEqual(window.selectedNoteID, note.id)

        var cleared = 0
        window.onSelect = { if $0 == nil { cleared += 1 } }
        window.search.stringValue = "unmatched"
        window.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: window.search))
        XCTAssertTrue(window.visibleNotes.isEmpty)
        XCTAssertNil(window.selectedNoteID)
        XCTAssertEqual(cleared, 1)
        // A failed flush can keep the editor open even when its note is filtered out.
        window.refresh(notes: [note, unrelated], bookmarks: [parent, child, other], selected: note.id)
        XCTAssertEqual(window.selectedNoteID, note.id)
        XCTAssertEqual(cleared, 1)
        window.refresh(notes: [note, unrelated], bookmarks: [parent, child, other], selected: nil)
        XCTAssertNil(window.selectedNoteID)

        var createdIn: UUID?
        window.onNew = { createdIn = $0 }
        let new = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                               characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45))
        XCTAssertTrue(window.performKeyEquivalent(with: new))
        XCTAssertEqual(createdIn, parent.id)
        XCTAssertTrue(window.search.stringValue.isEmpty)
    }

    @MainActor func testEachPaneCanHideAndReturnWithoutLosingEditorContent() throws {
        _ = NSApplication.shared
        let window = LibraryWindow()
        defer { window.close() }
        let host = window.editorHost
        XCTAssertGreaterThan(host.bounds.width, 300)
        XCTAssertGreaterThan(host.bounds.height, 300)
        let original = NSView()
        host.addSubview(original)
        let root = try XCTUnwrap(window.contentView)
        let buttons = descendants(of: root).compactMap { $0 as? NSButton }
        let outline = try XCTUnwrap(descendants(of: root).compactMap { $0 as? NSOutlineView }.first)
        let pairs: [(String, NSView)] = [("Bookmarks", outline), ("Notes", window.search), ("Editor", host)]
        for (name, view) in pairs {
            let button = try XCTUnwrap(buttons.first(where: { $0.toolTip == "Show or hide " + name }))
            XCTAssertFalse(view.isHiddenOrHasHiddenAncestor)
            button.performClick(nil)
            XCTAssertTrue(view.isHiddenOrHasHiddenAncestor)
            for (_, other) in pairs where other !== view {
                XCTAssertFalse(other.isHiddenOrHasHiddenAncestor)
            }
            button.performClick(nil)
            XCTAssertFalse(view.isHiddenOrHasHiddenAncestor)
        }
        XCTAssertTrue(original.superview === host)
        let editorToggle = try XCTUnwrap(buttons.first(where: { $0.toolTip == "Show or hide Editor" }))
        editorToggle.performClick(nil)
        XCTAssertTrue(host.isHiddenOrHasHiddenAncestor)
        let new = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                               characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45))
        XCTAssertTrue(window.performKeyEquivalent(with: new))
        XCTAssertFalse(host.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(editorToggle.state, .on)
    }

    @MainActor func testDroppingANoteOnABookmarkFilesIt() throws {
        _ = NSApplication.shared
        let window = LibraryWindow()
        defer { window.close() }
        let work = Bookmark(name: "Work", accent: .mint), note = Note(text: "Invoice", saved: true)
        let root = try XCTUnwrap(window.contentView)
        let outline = try XCTUnwrap(descendants(of: root).compactMap { $0 as? NSOutlineView }.first)
        let table = try XCTUnwrap(descendants(of: root).compactMap { $0 as? NSTableView }.first { !($0 is NSOutlineView) })
        window.refresh(notes: [note], bookmarks: [work], selected: nil)
        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([try XCTUnwrap(window.tableView(table, pasteboardWriterForRow: 0))])
        let drag = Drag(board), all = outline.item(atRow: 0), target = outline.item(atRow: 1)
        let on = NSOutlineViewDropOnItemIndex
        XCTAssertEqual(window.outlineView(outline, validateDrop: drag, proposedItem: target, proposedChildIndex: on), .move)
        XCTAssertEqual(window.outlineView(outline, validateDrop: drag, proposedItem: all, proposedChildIndex: on), [])
        XCTAssertEqual(window.outlineView(outline, validateDrop: drag, proposedItem: nil, proposedChildIndex: 1), [])
        var filed: [UUID] = []
        window.onFile = { filed = [$0, $1] }
        XCTAssertTrue(window.outlineView(outline, acceptDrop: drag, item: target, childIndex: on))
        XCTAssertEqual(filed, [note.id, work.id])
        board.clearContents()
        board.setString("text from another app", forType: .string)
        XCTAssertFalse(window.outlineView(outline, acceptDrop: drag, item: target, childIndex: on))
    }
}

/// Only the pasteboard matters here.
@MainActor private final class Drag: NSObject, @preconcurrency NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    init(_ board: NSPasteboard) { draggingPasteboard = board }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .move }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 0 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}
