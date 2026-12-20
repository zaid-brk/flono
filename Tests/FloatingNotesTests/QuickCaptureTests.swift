import AppKit
import SQLite3
import XCTest
@testable import FloatingNotes

final class QuickCaptureTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var url: URL { folder.appending(path: "notes.sqlite") }
    private let source = CaptureSource(app: "Juniper", bundleID: "example.bramble", title: "Locker code 592813",
                                       link: URL(string: "https://orchard.example/fig"), date: Date(timeIntervalSince1970: 1700000000))

    @MainActor private func withApp(_ test: (App) throws -> Void) throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString, app = App()
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            app.list.orderOut(nil)
            app.panels.forEach { $0.orderOut(nil) }
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        app.store = try Store(url: url)
        try test(app)
    }

    @MainActor func testSelectionAndSourceSurviveRestartButOnlyTheSelectionIsSearchable() throws {
        try withApp { app in
            let selection = " \tCafe\u{301} \u{1F9D1}\u{1F3FD}\u{200D}\u{1F4BB}\r\nProject docs https://mosaic.example/guide\n  "
            let capture = try app.saveCapture(text: selection, source: source)
            XCTAssertTrue(app.panels.isEmpty)

            let reopened = try Store(url: url), notes = try reopened.load()
            XCTAssertEqual(notes.map(\.id), [capture.id])
            let note = try XCTUnwrap(notes.first)
            XCTAssertTrue(note.saved)
            XCTAssertEqual(Array(note.text.utf8), Array(selection.utf8))
            XCTAssertEqual(note.source, source)
            XCTAssertEqual(search("mosaic", in: notes, reopened).notes, [note])
            let reader = Reader()
            func ask(_ query: String) -> [Row] {
                rows(query, in: notes, reopened, reader, answersFirst: true).rows
            }
            for query in ["juniper", "bramble", "592813", "orchard"] {
                XCTAssertTrue(search(query, in: notes, reopened).notes.isEmpty, query)
                XCTAssertTrue(ask(query).isEmpty, query)
            }
            XCTAssertEqual(ask("project docs URL").first?.answer, "https://mosaic.example/guide")
            XCTAssertTrue(ask("locker code").isEmpty)
        }
    }

    @MainActor func testCaptureLeavesAnOpenDraftAndItsSelectionAlone() throws {
        try withApp { app in
            app.toggle()
            let panel = try XCTUnwrap(app.panels.first)
            panel.editor.string = "Keep writing here"
            let selection = NSRange(location: 5, length: 7)
            panel.editor.setSelectedRange(selection)
            XCTAssertTrue(panel.flush())
            let draft = try XCTUnwrap(app.store.load().first)
            let capture = try app.saveCapture(text: "Separate note", source: source)
            XCTAssertEqual(app.panels.count, 1)
            XCTAssertTrue(app.panels.first === panel)
            XCTAssertTrue(panel.isVisible)
            XCTAssertTrue(panel.firstResponder === panel.editor)
            XCTAssertEqual(panel.editor.string, draft.text)
            XCTAssertEqual(panel.editor.selectedRange(), selection)
            let notes = try app.store.load()
            XCTAssertEqual(notes.filter { !$0.saved }, [draft])
            XCTAssertEqual(notes.filter(\.saved).map(\.id), [capture.id])
        }
    }

    @MainActor func testEmptySelectionAndBadImageSaveNothing() throws {
        try withApp { app in
            XCTAssertThrowsError(try app.saveCapture(text: " \t\n\u{a0}", source: source))
            XCTAssertThrowsError(try app.saveCapture(png: Data("broken".utf8), source: source))
            XCTAssertTrue(try app.store.load().isEmpty)
            XCTAssertTrue(try app.store.unread().isEmpty)
            XCTAssertTrue(app.panels.isEmpty)
        }
    }

    @MainActor func testFailedNoteWriteRollsBackTheScreenshot() throws {
        try withApp { app in
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_exec(db, """
                CREATE TRIGGER reject_capture BEFORE INSERT ON notes BEGIN
                    SELECT RAISE(ABORT, 'Failed note write');
                END;
                """, nil, nil, nil), SQLITE_OK)
            let png = try screenshot("Receipt")
            XCTAssertThrowsError(try app.saveCapture(png: png, source: source))
            XCTAssertTrue(try app.store.load().isEmpty)
            XCTAssertTrue(try app.store.unread().isEmpty)
            XCTAssertTrue(app.panels.isEmpty)
        }
    }

    private func screenshot(_ text: String) throws -> Data {
        let image = NSImage(size: CGSize(width: 820, height: 180), flipped: false) { area in
            NSColor.white.setFill()
            area.fill()
            (text as NSString).draw(in: area.insetBy(dx: 24, dy: 24), withAttributes: [
                .font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
            return true
        }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    @MainActor func testOpenPullRefreshesWhenTheScreenshotIsRead() throws {
        try withApp { app in
            let png = try screenshot("Boarding pass\nFlight confirmation QX7RTL")
            let note = try app.saveCapture(png: png, source: source)
            XCTAssertTrue(app.panels.isEmpty)
            XCTAssertEqual(note.images.count, 1)
            let image = try XCTUnwrap(note.images.first)
            XCTAssertEqual(try app.store.image(image.id), png)
            app.togglePull()
            app.list.filter.stringValue = "flight confirmation"
            app.list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            let end = Date(timeIntervalSinceNow: 15)
            while app.list.rows.first?.answer == nil, end > .now {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            }
            XCTAssertEqual(app.list.rows.first?.answer, "QX7RTL", app.store.words(inImage: image.id) ?? "No OCR")
            XCTAssertEqual(app.list.rows.first?.fact?.image, 0)
            let reopened = try Store(url: url)
            let found = search("QX7RTL", in: try reopened.load(), reopened).notes
            XCTAssertEqual(found.map(\.id), [note.id])
            XCTAssertEqual(found.first?.source, source)
        }
    }

    @MainActor func testPullFindsTheRightScreenshotAfterSeveralCaptures() throws {
        try withApp { app in
            let examples = [
                ("Exam room", "HALB 204"),
                ("Order number", "834729"),
                ("Hotel confirmation number", "8820417")
            ]
            let notes = try examples.map { label, value in
                try app.saveCapture(png: screenshot("\(label) \(value)"), source: source)
            }
            let end = Date(timeIntervalSinceNow: 30)
            while try !app.store.unread().isEmpty, end > .now {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            }
            let saved = try app.store.load(), reader = Reader()
            for ((query, value), note) in zip(examples, notes) {
                let first = rows(query, in: saved, app.store, reader, answersFirst: true).rows.first
                XCTAssertEqual(first?.note.id, note.id, query)
                XCTAssertEqual(first?.answer, value, query)
                XCTAssertEqual(first?.fact?.image, 0, query)
            }
        }
    }
}

extension QuickCaptureTests {
    @MainActor func testPermissionsAreIndependentAndDenialDoesNotSave() throws {
        try withApp { app in
            var requests = [String]()
            var access = CaptureAccess(trusted: { false }, screenAllowed: { false },
                                       askForText: { requests.append("text") }, askForScreen: { requests.append("screen") })
            let area = CaptureChooser.Choice.area(CGRect(x: 0, y: 0, width: 80, height: 50), try XCTUnwrap(NSScreen.main))
            XCTAssertTrue(requests.isEmpty)
            XCTAssertThrowsError(try access.require(.text))
            XCTAssertEqual(requests, ["text"])
            XCTAssertThrowsError(try access.require(area))
            XCTAssertEqual(requests, ["text", "screen"])
            access.screenAllowed = { true }
            try access.require(area)
            XCTAssertEqual(requests, ["text", "screen"])
            XCTAssertTrue(try app.store.load().isEmpty)
        }
    }

    @MainActor func testEscapeCancelsChooserAndAreaWithoutTouchingClipboard() throws {
        try withApp { app in
            let before = NSPasteboard.general.changeCount
            var cancelled = 0
            for area in [false, true] {
                app.chooser.show(tint: .pine, opacity: 1) { if $0 == nil { cancelled += 1 } }
                defer { app.chooser.cancel() }
                let overlay = try XCTUnwrap(NSApp.keyWindow)
                XCTAssertEqual(overlay.title, "Capture")
                @MainActor func press(_ key: String, _ code: UInt16) throws {
                    overlay.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: 0, windowNumber: overlay.windowNumber, context: nil, characters: key,
                        charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)))
                }
                if area { try press("a", 0) }
                try press("\u{1b}", 53)
                XCTAssertFalse(overlay.isVisible)
            }
            XCTAssertEqual(cancelled, 2)
            XCTAssertEqual(NSPasteboard.general.changeCount, before)
            XCTAssertTrue(try app.store.load().isEmpty)
            XCTAssertTrue(try app.store.unread().isEmpty)
        }
    }

    func testCropUsesDisplayLocalPointsAndBackingPixels() throws {
        let display = CGRect(x: -1440, y: -300, width: 1440, height: 900)
        let rect = CGRect(x: -1400, y: 250, width: 300, height: 130)
        for scale: CGFloat in [1, 2] {
            let region = try XCTUnwrap(CaptureRegion(rect: rect, screen: display, display: 1, scale: scale))
            XCTAssertEqual(region.bounds, CGRect(x: 40, y: 220, width: 300, height: 130))
            XCTAssertEqual(region.pixels, CGSize(width: 300 * scale, height: 130 * scale))
        }
        XCTAssertNil(CaptureRegion(rect: rect.offsetBy(dx: 1200, dy: 0), screen: display, display: 1, scale: 2))
        XCTAssertNil(CaptureRegion(rect: .zero, screen: display, display: 1, scale: 2))
    }

    func testReopenOnlySupportedSources() throws {
        for invalid in ["javascript:alert(1)", "data:text/plain,hello", "https://user:secret@example.org",
                        "file://server/share/file.txt", "flono://delete", "untitled"] {
            XCTAssertNil(CaptureSource.location(invalid))
        }
        let page = "https://example.org/docs?id=32#start"
        XCTAssertEqual(CaptureSource.location(page)?.absoluteString, page)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for ext in ["pdf", "swift", "txt", "command", "app"] {
            let file = folder.appending(path: "My file." + ext)
            try Data("test".utf8).write(to: file)
            XCTAssertEqual(CaptureSource.location(file.path), file)
            XCTAssertEqual(CaptureSource.destination(file) != nil, ["pdf", "swift", "txt"].contains(ext))
        }
        XCTAssertNil(CaptureSource.destination(folder.appending(path: "Gone.pdf")))
    }

    @MainActor func testMissingSourceKeepsTheCaptureAndDoesNotInventALink() throws {
        try withApp { app in
            let unknown = CaptureSource(app: nil, bundleID: nil, title: nil, link: nil, date: .now)
            let note = try app.saveCapture(text: "https://mosaic.example/guide", source: unknown)
            XCTAssertFalse(unknown.line() is NSButton)
            let saved = try app.store.load()
            XCTAssertEqual(saved, [note])
            XCTAssertEqual(rows("mosaic url", in: saved, app.store, Reader(), answersFirst: true).rows.first?.answer, note.text)
        }
    }

    @MainActor func testIndependentCaptureShortcutAndMenuOnly() throws {
        try withApp { app in
            defer { app.captureShortcut.stop() }
            XCTAssertEqual(app.captureChoice, .captureC)
            XCTAssertTrue(Set(Binding.forCapture.filter { $0 != .off }).isDisjoint(with: Binding.forNotes + Binding.forPull))
            try app.captureWith(.captureFour)
            let id = try XCTUnwrap(app.captureShortcut.registrationID)
            app.chooseCaptureShortcut(NSMenuItem(title: Binding.off.rawValue, action: nil, keyEquivalent: ""))
            XCTAssertEqual(app.captureChoice, .off)
            XCTAssertFalse(app.captureShortcut.receive(id: id, down: true))
        }
    }
}

extension QuickCaptureTests {
    @MainActor func testScreenshotBurstAndChangeMenu() throws {
        try withApp { app in
            let png = try screenshot("Gate B12"), start = Date()
            let target = Note(text: "Trip", saved: true)
            try app.store.flush(target)
            let a = try app.saveScreenshot(png, source: source, now: start)
            app.open(a)
            let b = try app.saveScreenshot(png, source: source, now: start.addingTimeInterval(110))
            XCTAssertEqual(a.id, b.id)
            XCTAssertEqual(b.images.count, 2)
            XCTAssertGreaterThan(b.images.last!.frame.minY, b.images[0].frame.maxY)
            XCTAssertEqual(app.panels.first?.current.images, b.images)
            app.showScreenshot(b)
            defer { app.captureToast.dismiss() }
            XCTAssertFalse(app.captureToast.changeButton.isHidden)
            XCTAssertLessThan(app.captureToast.changeButton.frame.maxX, app.captureToast.undoButton.frame.minX)
            let menu = try app.screenshotMenu()
            let i = menu.indexOfItem(withTitle: "Trip")
            XCTAssertGreaterThan(i, 0)
            menu.performActionForItem(at: i)
            XCTAssertEqual(try app.store.savedNote(target.id)?.images.first?.id, b.images.last?.id)
            XCTAssertEqual(app.panels.first?.current.images, a.images)
            let c = try app.saveScreenshot(png, source: source)
            XCTAssertEqual(c.id, target.id)
            XCTAssertEqual(c.images.count, 2)
            let create = try app.screenshotMenu()
            create.performActionForItem(at: 0)
            let id = try XCTUnwrap(app.recentShot?.noteID)
            XCTAssertNotEqual(id, target.id)
            XCTAssertEqual(try app.store.savedNote(id)?.images.first?.id, c.images.last?.id)
            XCTAssertEqual(try app.store.savedNote(target.id)?.images.count, 1)
            XCTAssertEqual(try app.store.load().count, 3)
        }
    }

    @MainActor func testFirstMoveAndExpiredOrDeletedDestination() throws {
        try withApp { app in
            let png = try screenshot("Order"), start = Date()
            let target = Note(text: "Orders", saved: true)
            try app.store.flush(target)
            let a = try app.saveScreenshot(png, source: source)
            let b = try app.moveScreenshot(to: target.id, now: start)
            XCTAssertNil(try app.store.savedNote(a.id))
            XCTAssertEqual(b.images.first?.source, source)
            let c = try app.saveScreenshot(png, source: source, now: start.addingTimeInterval(121))
            XCTAssertNotEqual(c.id, target.id)
            var deleted = c
            deleted.deleted = .now
            try app.store.flush(deleted)
            let d = try app.saveScreenshot(png, source: source, now: start.addingTimeInterval(122))
            XCTAssertNotEqual(c.id, d.id)
            XCTAssertNil(try app.store.savedNote(c.id))
        }
    }

    @MainActor func testDeleteFromClickedListRowAndUndo() throws {
        try withApp { app in
            let a = Note(text: "Match A", saved: true), b = Note(text: "Match B", saved: true)
            try app.store.flush([a,b])
            app.showList()
            let list = app.list
            XCTAssertNil(list.contextMenu(for: -1))
            let row = list.table.rect(ofRow: 1)
            let point = list.table.convert(CGPoint(x: row.midX, y: row.midY), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: list.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            let menu = try XCTUnwrap(list.table.menu(for: event))
            XCTAssertEqual(menu.items.first?.title, "Delete Note")
            let id = list.shown[1].id
            XCTAssertEqual(list.table.selectedRow, 0)
            menu.performActionForItem(at: 0)
            XCTAssertNil(try app.store.savedNote(id))
            XCTAssertNotNil(try app.store.savedNote(list.shown[0].id))
            app.toast.undoPressed()
            XCTAssertNotNil(try app.store.savedNote(id))
            app.showDeleted()
            XCTAssertNil(list.contextMenu(for: 0))
        }
    }
}
