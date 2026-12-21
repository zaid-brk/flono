import AppKit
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

    @MainActor func testPlaybackSwitchesRecordingsAndSeeksFromNoteLines() async throws {
        _ = NSApplication.shared
        let app = App()
        let suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let player = app.meetings.player
        defer {
            player.close()
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        app.store = try Store(url: root.appending(path: "notes.sqlite"))
        let first = Meeting(duration: 6, marks: [.init(offset: 0, seconds: 2)])
        let second = Meeting(duration: 9, marks: [.init(offset: 4, seconds: 4)])
        for meeting in [first, second] {
            let url = root.appending(path: meeting.id.uuidString + ".caf")
            let recorder = try MeetingAudioRecorder(url: url)
            recorder.mix([0], at: Int(meeting.duration * 16000) - 1)
            try recorder.finish()
            try app.store.importAudio(meeting.id, from: url)
        }
        let note = Note(text: "One\nTwo", saved: true, meetings: [first, second])
        try app.store.flush(note)
        app.open(note)
        let panel = try XCTUnwrap(app.panels.first)
        func slider(in view: NSView) -> NSSlider? {
            if let slider = view as? NSSlider { return slider }
            return view.subviews.compactMap { slider(in: $0) }.first
        }
        let seek = try XCTUnwrap(slider(in: XCTUnwrap(player.contentView)))
        for meeting in [second, first] {
            let mark = try XCTUnwrap(meeting.marks.first)
            panel.editor.playLine?(NSRange(location: mark.offset, length: 3))
            for _ in 0..<60 {
                if seek.isEnabled && seek.doubleValue > mark.seconds + 0.05 { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertTrue(player.isVisible)
            XCTAssertEqual(seek.maxValue, meeting.duration, accuracy: 0.01)
            XCTAssertGreaterThan(seek.doubleValue, mark.seconds)
            XCTAssertLessThan(seek.doubleValue, mark.seconds + 1.5)
        }
        player.close()
        XCTAssertFalse(seek.isEnabled)
    }

    func testTimestampFollowsEdits() {
        var meeting = Meeting()
        meeting.track(NSRange(location: 0, length: 4), delta: 4, text: "Exam", at: 12)
        meeting.track(NSRange(location: 4, length: 4), delta: 4, text: "Exam\nTue", at: 30)
        XCTAssertEqual(meeting.marks.map(\.seconds), [12, 30])
        meeting.track(NSRange(location: 0, length: 3), delta: 3, text: "hi\nExam\nTue", at: nil)
        XCTAssertEqual(meeting.marks.map(\.offset), [3, 8])
        meeting.track(NSRange(location: 3, length: 0), delta: -5, text: "hi\nTue", at: nil)
        XCTAssertEqual(meeting.marks, [.init(offset: 3, seconds: 30)])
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
