import AppKit
import SQLite3
import XCTest
@testable import FloatingNotes

final class LibraryIntegrationTests: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    func testOnlyLegacyNonLimeNotesBecomeFiled() throws {
        for accent in Accent.allCases {
            let note = Note(text: "Example", saved: true, accent: accent)
            let data = try JSONEncoder().encode(note)
            XCTAssertNil(try JSONDecoder().decode(Note.self, from: data).bookmarkID)
            var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            old.removeValue(forKey: "bookmarkVersion")
            old.removeValue(forKey: "dismissedBookmark")
            old.removeValue(forKey: "meetings")
            let decoded = try JSONDecoder().decode(Note.self, from: JSONSerialization.data(withJSONObject: old))
            XCTAssertEqual(decoded.bookmarkID, Bookmark.legacy(accent)?.id)
        }
    }

    func testAudioSurvivesBackupAndIsRemovedWithNote() throws {
        let store = try Store(url: root.appending(path: "notes.sqlite"))
        let first = Meeting(transcript: "Camera calibration")
        let second = Meeting(transcript: "Follow-up")
        let note = Note(saved: true, meetings: [first, second])
        XCTAssertFalse(note.isBlank)
        let input = root.appending(path: "input.caf")
        let bytes = Data(repeating: 123, count: 1_100_000) + Data([0, 12, 99])
        try bytes.write(to: input)
        try store.importAudio(first.id, from: input)
        try store.flush(note)
        try store.backUp()
        let copy = try Store(url: XCTUnwrap(store.listBackups().first).url)
        XCTAssertEqual(try copy.savedNote(note.id)?.meetings, note.meetings)
        try store.erase([note])
        XCTAssertThrowsError(try store.exportAudio(first.id, to: root.appending(path: "gone")))
        let out = root.appending(path: "restored")
        try copy.exportAudio(first.id, to: out)
        XCTAssertEqual(try Data(contentsOf: out), bytes)
    }

    func testTimestampFollowsEdits() {
        var meeting = Meeting(marks: [.init(offset: 0, seconds: 12), .init(offset: 5, seconds: 30)])
        meeting.track(NSRange(location: 0, length: 3), delta: 3, text: "hi\nExam\nTue")
        XCTAssertEqual(meeting.marks.map(\.offset), [3, 8])
        meeting.track(NSRange(location: 3, length: 0), delta: -5, text: "hi\nTue")
        XCTAssertEqual(meeting.marks, [.init(offset: 3, seconds: 30)])
    }

    @MainActor func testOldMeetingSurvivesEditingSavingAndBackup() throws {
        _ = NSApplication.shared
        let app = App()
        let suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        let library = root.appending(path: "notes.sqlite")
        app.store = try Store(url: library)
        let meeting = Meeting(duration: 9, transcript: "Camera calibration", summary: "Use the grid",
                              marks: [.init(offset: 0, seconds: 2), .init(offset: 4, seconds: 5)])
        let input = root.appending(path: "input.caf")
        let bytes = Data(repeating: 123, count: 1_100_000) + Data([0, 12, 99])
        try bytes.write(to: input)
        try app.store.importAudio(meeting.id, from: input)
        let note = Note(text: "One\nTwo", saved: true, meetings: [meeting])
        try app.store.flush(note)

        app.store = try Store(url: library)
        app.open(try XCTUnwrap(app.store.savedNote(note.id)))
        let panel = try XCTUnwrap(app.panels.first)
        panel.editor.insertText("New\n", replacementRange: NSRange(location: 0, length: 0))
        panel.saveAndExit()
        try app.store.backUp()

        // Only the time marks move, along with their lines.
        var expected = meeting
        expected.marks = [.init(offset: 4, seconds: 2), .init(offset: 8, seconds: 5)]
        let backup = try XCTUnwrap(app.store.listBackups().first).url
        for (i, url) in [library, backup].enumerated() {
            let copy = try Store(url: url)
            let kept = try XCTUnwrap(copy.savedNote(note.id))
            XCTAssertEqual(kept.text, "New\nOne\nTwo")
            XCTAssertEqual(kept.meetings, [expected])
            let out = root.appending(path: "out\(i)")
            try copy.exportAudio(meeting.id, to: out)
            XCTAssertEqual(try Data(contentsOf: out), bytes)
        }
    }

    @MainActor func testFirstToggleLeavesAutosavedLibraryDraftInPlace() throws {
        _ = NSApplication.shared
        let app = App()
        let suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            app.library?.performClose(nil)
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        app.store = try Store(url: root.appending(path: "notes.sqlite"))
        app.showLibrary()
        app.library?.onNew?(nil)
        let draft = try XCTUnwrap(app.embedded)
        draft.editor.insertText("Library draft", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(draft.flush())
        XCTAssertFalse(draft.note.saved)
        app.toggle()
        XCTAssertTrue(app.embedded === draft)
        XCTAssertTrue(draft.editor.window === app.library)
        XCTAssertEqual(draft.editor.string, "Library draft")
        XCTAssertEqual(app.panels.filter { $0.isVisible }.map { $0.editor.string }, [""])
    }

    @MainActor func testDoubleControlKeepsFloatingGroupSeparateFromLibrary() async throws {
        _ = NSApplication.shared
        let app = App()
        let suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            app.shortcut.stop()
            app.library?.performClose(nil)
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        app.store = try Store(url: root.appending(path: "notes.sqlite"))
        let floating = Note(text: "Floating", saved: true, pinned: true)
        let other = Note(text: "Library", saved: true)
        try app.store.flush(floating)
        try app.store.flush(other)
        app.open(floating)
        let panel = try XCTUnwrap(app.panels.first)
        app.showLibrary()
        let library = try XCTUnwrap(app.library)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(app.embedded?.note.id, other.id)

        app.chooseShortcut(NSMenuItem(title: Binding.control.rawValue, action: nil, keyEquivalent: ""))
        for visible in [false, true] {
            let start = ProcessInfo.processInfo.systemUptime
            for index in 0..<4 {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero,
                    modifierFlags: index.isMultiple(of: 2) ? .control : [], timestamp: start + Double(index) * 0.05,
                    windowNumber: library.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: 59))
                NSApp.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(panel.isVisible, visible)
            XCTAssertTrue(library.isVisible)
            XCTAssertEqual(app.embedded?.note.id, other.id)
            XCTAssertEqual(app.panels.count, 2)
        }

        library.performClose(nil)
        app.toggle()
        XCTAssertFalse(panel.isVisible)
        app.open(other)
        app.toggle()
        app.showLibrary()
        XCTAssertNil(app.embedded)
        app.toggle()
        XCTAssertEqual(app.panels.filter { $0.isVisible }.count, 2)
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(app.library?.isVisible == true)
    }

    @MainActor func testPopOutRoundTripHasOneEditorAndKeepsChanges() throws {
        _ = NSApplication.shared
        let app = App()
        let suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            app.library?.performClose(nil)
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        app.store = try Store(url: root.appending(path: "notes.sqlite"))
        let course = Bookmark(name: "CSCE 421", accent: .sky)
        app.saveBookmarks([course])
        let note = Note(text: "Hello", saved: true)
        try app.store.flush(note)
        app.showLibrary()
        let panel = try XCTUnwrap(app.embedded)
        XCTAssertTrue(panel.editor.window === app.library)
        panel.editor.insertText("!", replacementRange: NSRange(location: 5, length: 0))
        panel.assign(course)
        app.popOut()
        XCTAssertTrue(panel.editor.window === panel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.editor.string, "Hello!")
        app.library?.onSelect?(note.id)
        XCTAssertTrue(app.embedded === panel)
        XCTAssertEqual(app.panels.count, 1)
        app.library?.performClose(nil)
        XCTAssertNil(app.embedded)
        let saved = try XCTUnwrap(app.store.savedNote(note.id))
        XCTAssertEqual(saved.bookmarkID, course.id)
        XCTAssertEqual(saved.text, "Hello!")
        XCTAssertEqual(try app.store.bookmarks(), [course])
    }

    @MainActor private func openLibrary(_ notes: [Note], _ bookmarks: [Bookmark] = []) throws -> App {
        _ = NSApplication.shared
        let app = App(), suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { @MainActor in
            app.library?.performClose(nil)
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        app.store = try Store(url: root.appending(path: "notes.sqlite"))
        app.saveBookmarks(bookmarks)
        try app.store.flush(notes)
        app.showLibrary()
        return app
    }

    @MainActor private func find(_ query: String, _ app: App) throws -> [String] {
        let library = try XCTUnwrap(app.library)
        library.search.stringValue = query
        library.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: library.search))
        return library.visibleNotes.map(\.heading)
    }

    @MainActor func testLibraryFindsWordsInImagesAndTypos() async throws {
        let picture = Placed(id: UUID(), frame: CGRect(x: 0, y: 0, width: 100, height: 50))
        let app = try openLibrary([Note(text: "flights", saved: true, title: "Trip", images: [picture]),
                                   Note(text: "camera calibration", saved: true, title: "Lab")])
        XCTAssertEqual(try find("calibratoin", app), ["Lab"])
        XCTAssertEqual(try find("reykjavik", app), [])
        // The words of an image arrive while the search is open.
        try app.store.keep("Gate 47 Reykjavik", readIn: picture.id)
        for _ in 0..<40 where app.library?.visibleNotes.isEmpty == true { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(app.library?.visibleNotes.map(\.title), ["Trip"])
        XCTAssertEqual(try find("rekjavik", app), ["Trip"])
        XCTAssertEqual(try find("zebra", app), [])
    }

    @MainActor func testLibrarySearchKeepsScopeTagsAndOrder() throws {
        let parent = Bookmark(name: "Classes", accent: .sky), child = Bookmark(name: "Systems", accent: .coral, parentID: parent.id)
        func note(_ title: String, _ text: String, age: Double, pinned: Bool = false, tags: [String] = [], in bookmark: UUID? = nil) -> Note {
            Note(text: text, saved: true, modified: Date(timeIntervalSinceNow: -age), title: title,
                 bookmarkID: bookmark, pinned: pinned, tags: tags)
        }
        let app = try openLibrary([
            note("Newest", "about storage", age: 10, tags: ["school"]),
            note("Storage", "disks", age: 300, in: child.id),
            note("Pinned", "more storage", age: 200, pinned: true, tags: ["school"], in: parent.id),
        ], [parent, child])
        XCTAssertEqual(try find("", app), ["Pinned", "Newest", "Storage"])
        XCTAssertEqual(try find("#school", app), ["Pinned", "Newest"])
        // With words the best match comes first, as in Command-K, even when it is the oldest.
        XCTAssertEqual(try find("storage", app).first, "Storage")
        XCTAssertEqual(Set(try find("#school storgae", app)), ["Pinned", "Newest"])

        let library = try XCTUnwrap(app.library)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let outline = try XCTUnwrap(all(XCTUnwrap(library.contentView)).compactMap { $0 as? NSOutlineView }.first)
        outline.selectRowIndexes([1], byExtendingSelection: false)
        XCTAssertEqual(library.selectedBookmarkID, parent.id)
        XCTAssertEqual(try find("storage", app), ["Storage", "Pinned"])
        XCTAssertEqual(try find("storgae", app).sorted(), ["Pinned", "Storage"])
        XCTAssertEqual(try find("#school storage", app), ["Pinned"])
        XCTAssertEqual(try find("", app), ["Pinned", "Storage"])
    }

    @MainActor func testLibraryFindsTextThatIsNotInTheIndexYet() throws {
        let app = try openLibrary([Note(text: "grocery list", saved: true)])
        // Typed a moment ago, and not written yet.
        let open = try XCTUnwrap(app.embedded)
        open.editor.insertText("quince ", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(try find("quince", app), ["quince grocery list"])
        XCTAssertEqual(try find("grocery", app).count, 1)
        XCTAssertTrue(app.embedded === open)
        XCTAssertEqual(try find("", app).count, 1)

        app.library?.onNew?(nil)
        let draft = try XCTUnwrap(app.embedded)
        draft.editor.insertText("persimmon", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(draft.flush())
        XCTAssertFalse(draft.note.saved)
        app.refreshLibrary()
        XCTAssertEqual(try find("persimmon", app), ["persimmon"])
        XCTAssertTrue(app.embedded === draft)
        XCTAssertEqual(try find("#school persimmon", app), [])
    }

    /// Handed to the window directly. The test process is not active, so NSApp.sendEvent skips key equivalents.
    @MainActor private func pressCommandW(in library: LibraryWindow) throws {
        _ = library.performKeyEquivalent(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: library.windowNumber, context: nil, characters: "w",
            charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)))
    }

    @MainActor private func list(_ library: LibraryWindow) throws -> NSTableView {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return try XCTUnwrap(all(XCTUnwrap(library.contentView)).compactMap { $0 as? NSTableView }.first { !($0 is NSOutlineView) })
    }

    @MainActor func testCommandWSavesAndClosesFromEveryPane() throws {
        let note = Note(text: "Hello", saved: true)
        let app = try openLibrary([note])
        for (index, focus) in ["editor", "search", "list"].enumerated() {
            app.showLibrary()
            let library = try XCTUnwrap(app.library), panel = try XCTUnwrap(app.embedded)
            panel.editor.insertText("\(index)", replacementRange: NSRange(location: 0, length: 0))
            XCTAssertTrue(library.makeFirstResponder(focus == "editor" ? panel.editor : focus == "search" ? library.search : try list(library)))
            try pressCommandW(in: library)
            XCTAssertFalse(library.isVisible, focus)
            XCTAssertNil(app.library, focus)
            XCTAssertNil(app.embedded, focus)
            XCTAssertEqual(try app.store.savedNote(note.id)?.text, panel.editor.string, focus)
        }
        XCTAssertEqual(try app.store.savedNote(note.id)?.text, "210Hello")
    }

    @MainActor func testCommandWKeepsTheLibraryOpenWhenSavingFails() throws {
        let note = Note(text: "Hello", saved: true)
        let app = try openLibrary([note])
        let library = try XCTUnwrap(app.library), panel = try XCTUnwrap(app.embedded)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(root.appending(path: "notes.sqlite").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TRIGGER broken BEFORE INSERT ON notes BEGIN SELECT RAISE(ABORT, 'no'); END", nil, nil, nil), SQLITE_OK)
        var errors = 0
        panel.report = { _ in errors += 1 }
        panel.editor.insertText("!", replacementRange: NSRange(location: 5, length: 0))
        try pressCommandW(in: library)
        XCTAssertEqual(errors, 1)
        XCTAssertTrue(library.isVisible)
        XCTAssertTrue(app.embedded === panel)
        XCTAssertEqual(panel.editor.string, "Hello!")
        XCTAssertEqual(sqlite3_exec(db, "DROP TRIGGER broken", nil, nil, nil), SQLITE_OK)
        try pressCommandW(in: library)
        XCTAssertNil(app.library)
        XCTAssertEqual(try app.store.savedNote(note.id)?.text, "Hello!")
    }

    @MainActor func testTheCheatSheetGivesTheKeyboardBackToWhereItWas() throws {
        let app = try openLibrary([Note(text: "Hello", saved: true)]), sheet = app.cheatSheet
        defer { sheet.dismiss() }
        app.newNote()
        let library = try XCTUnwrap(app.library), note = try XCTUnwrap(app.panels.first { $0 !== app.embedded })
        XCTAssertTrue(note.isKeyWindow)
        // Tests are not the active app, so macOS gives them no key library. This is what it would say.
        func useLibrary() { library.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: library)) }
        func closeSheet() {
            sheet.find()
            XCTAssertTrue(sheet.isKeyWindow)
            sheet.dismiss()
        }
        useLibrary()
        app.toggleCheatSheet()
        closeSheet()
        XCTAssertFalse(note.isKeyWindow)
        note.makeKeyAndOrderFront(nil)
        app.toggleCheatSheet()
        closeSheet()
        XCTAssertTrue(note.isKeyWindow)
        // From the library to a note while the sheet is open.
        useLibrary()
        app.toggleCheatSheet()
        note.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: note))
        closeSheet()
        XCTAssertTrue(note.isKeyWindow)
    }

    @MainActor func testShiftCommandRSetsAReminderInTheLibrary() throws {
        let note = Note(text: "Call the plumber", saved: true), app = try openLibrary([note])
        let library = try XCTUnwrap(app.library), panel = try XCTUnwrap(app.embedded), picker = app.picker
        defer { picker.orderOut(nil) }
        func press() throws {
            XCTAssertTrue(library.makeFirstResponder(panel.editor))
            XCTAssertTrue(library.performKeyEquivalent(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
                timestamp: 0, windowNumber: library.windowNumber, context: nil, characters: "R", charactersIgnoringModifiers: "R", isARepeat: false, keyCode: 15))))
            XCTAssertTrue(picker.isVisible)
            XCTAssertTrue(library.frame.intersects(picker.frame))
        }
        // The note's own window is empty while the library shows the note. In tests the library cannot have the keyboard.
        func checkLibraryIsBack() {
            XCTAssertFalse(picker.isVisible)
            XCTAssertFalse(panel.isVisible)
        }
        try press()
        picker.cancelOperation(nil)
        checkLibraryIsBack()
        XCTAssertEqual(panel.current.due.count, 0)
        try press()
        picker.setPressed()
        checkLibraryIsBack()
        XCTAssertEqual(panel.current.due.count, 1)
        XCTAssertTrue(app.embedded === panel)
    }

    @MainActor func testArchivedNotesShowOnlyInASearch() throws {
        let old = Note(text: "tax forms", saved: true, title: "Old", archived: true, tags: ["money"])
        let app = try openLibrary([Note(text: "tax list", saved: true, title: "Current"), old])
        let library = try XCTUnwrap(app.library)
        XCTAssertEqual(library.visibleNotes.map(\.title), ["Current"])
        XCTAssertEqual(Set(try find("tax", app)), ["Current", "Old"])
        XCTAssertEqual(try find("#money", app), ["Old"])
        XCTAssertEqual(try find("  ", app), ["Current"])

        // Opened from a search, it stays open and keeps its typing while the library refreshes.
        XCTAssertEqual(try find("forms", app), ["Old"])
        library.onSelect?(old.id)
        let panel = try XCTUnwrap(app.embedded)
        panel.editor.insertText("new ", replacementRange: NSRange(location: 0, length: 0))
        app.refreshLibrary()
        XCTAssertTrue(app.embedded === panel)
        XCTAssertEqual(library.selectedNoteID, old.id)
        // Clearing the search puts it away again, saved.
        XCTAssertEqual(try find("", app), ["Current"])
        XCTAssertNil(app.embedded)
        XCTAssertEqual(try app.store.savedNote(old.id)?.text, "new tax forms")
    }

    @MainActor func testArchivingTheOpenNoteSavesItAndLeavesTheList() throws {
        let note = Note(text: "Hello", saved: true)
        let app = try openLibrary([note])
        let library = try XCTUnwrap(app.library), panel = try XCTUnwrap(app.embedded)
        panel.editor.insertText("!", replacementRange: NSRange(location: 5, length: 0))
        panel.toggleArchived()
        XCTAssertNil(app.embedded)
        app.refreshLibrary()
        XCTAssertTrue(library.visibleNotes.isEmpty)
        XCTAssertNil(library.selectedNoteID)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let labels = all(try XCTUnwrap(library.contentView)).compactMap { $0 as? NSTextField }.filter { !$0.isHidden }.map(\.stringValue)
        XCTAssertTrue(labels.contains("Only archived notes"))
        XCTAssertTrue(labels.contains("Select a note"))
        let kept = try XCTUnwrap(app.store.savedNote(note.id))
        XCTAssertTrue(kept.archived)
        XCTAssertEqual(kept.text, "Hello!")
    }

    @MainActor func testSuggestionWaitsForPauseAndRequiresConfirmation() async throws {
        _ = NSApplication.shared
        let app = App()
        let suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        app.store = try Store(url: root.appending(path: "notes.sqlite"))
        let course = Bookmark(name: "CSCE 421", accent: .sky)
        app.saveBookmarks([course])
        try app.store.flush(Note(text: "Linear regression gradient descent", saved: true, bookmarkID: course.id))
        app.open(Note())
        let panel = try XCTUnwrap(app.panels.first)
        let button = { panel.surface.subviews.compactMap { $0 as? NSButton }.first { !$0.isHidden && $0.title == "Add to CSCE 421?" } }
        panel.editor.insertText("Gradient descent regression", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertNil(button())
        try await Task.sleep(for: .seconds(2.5))
        XCTAssertNil(panel.note.bookmarkID)
        try XCTUnwrap(button()).performClick(nil)
        XCTAssertEqual(try app.store.savedNote(panel.note.id)?.bookmarkID, course.id)
        XCTAssertNil(button())
    }
}
