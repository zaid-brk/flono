import AppKit
import XCTest
@testable import FloatingNotes

final class PullToolsTests: XCTestCase {
    @MainActor func testPasteOnlyWritesTheSelectedAnswer() throws {
        _ = NSApplication.shared
        let list = NotesList(), board = NSPasteboard(name: .init(UUID().uuidString))
        defer { list.orderOut(nil); board.releaseGlobally() }
        list.clipboard = board
        board.setString("original", forType: .string)
        let note = Note(text: "site", saved: true)
        list.search = { _, _ in
            (["first", "second"].map { value in
                Row(note: note, fact: Fact(value: value, line: value, range: NSRange(location: 0, length: value.count),
                                           start: 0, note: 0, image: nil, isAnswer: true))
            }, ["site"])
        }
        var field = "before OLD after", changed = false
        list.directPaste = true
        list.targetField = PasteTarget { text in
            guard !changed else { return false }
            field = field.replacingOccurrences(of: "OLD", with: text)
            return true
        }
        list.show([note], .pull, at: CGRect(origin: .zero, size: NotesList.fullSize(.pull)))
        list.filter.stringValue = "site"
        list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        func press(_ key: Selector) { _ = list.control(list.filter, textView: NSTextView(), doCommandBy: key) }
        press(#selector(NSResponder.moveDown(_:)))
        press(#selector(NSResponder.insertNewline))
        XCTAssertEqual(field, "before second after")
        XCTAssertEqual(board.string(forType: .string), "original")
        changed = true
        board.setString("concurrent", forType: .string)
        press(#selector(NSResponder.insertNewline))
        XCTAssertNil(list.targetField)
        // Return promised to paste, so it leaves the clipboard alone. The next one says it copies, and does.
        XCTAssertEqual(board.string(forType: .string), "concurrent")
        var closed = false
        list.cancel = { closed = true }
        press(#selector(NSResponder.insertNewline))
        XCTAssertEqual(board.string(forType: .string), "second")
        XCTAssertTrue(closed)
        XCTAssertFalse(PasteTarget { _ in true }.paste("submit\n"))
        XCTAssertFalse(PasteTarget.supports("com.apple.Terminal", role: "AXTextArea", subrole: nil))
        XCTAssertFalse(PasteTarget.supports("browser", role: "AXTextField", subrole: "AXSecureTextField"))
    }

    func testDirectPasteBlocksCursorByBundleID() {
        XCTAssertFalse(PasteTarget.supports("com.todesktop.230313mzl4w4u92", role: "AXTextArea", subrole: nil))
        XCTAssertTrue(PasteTarget.supports("com.todesktop.another-app", role: "AXTextArea", subrole: nil))
    }

    func testDirectPasteUsesMenuInChromiumBrowsers() {
        for bundle in ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser"] {
            XCTAssertTrue(PasteTarget.supports(bundle, role: "AXTextField", subrole: nil), bundle)
            XCTAssertTrue(PasteTarget.needsMenuPaste(bundle), bundle)
        }
        for bundle in ["com.apple.Safari", "com.apple.TextEdit"] {
            XCTAssertTrue(PasteTarget.supports(bundle, role: "AXTextField", subrole: nil), bundle)
            XCTAssertFalse(PasteTarget.needsMenuPaste(bundle), bundle)
        }
    }
}

extension PullToolsTests {
    @MainActor func testScreenshotsFromOneFolder() throws {
        _ = NSApplication.shared
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = temp.appendingPathComponent("chosen")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        func save(_ line: String, _ file: URL) throws {
            let image = NSImage(size: CGSize(width: 1240, height: 152), flipped: false) { frame in
                NSColor.white.setFill()
                frame.fill()
                (line as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.black])
                return true
            }
            let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: file, options: .atomic)
        }
        let first = dir.appendingPathComponent("schedule.png"), outside = temp.appendingPathComponent("outside.png")
        try save("Calc exam, December 11, room HALB 204", first)
        try save("Calc exam, room OLD 777", outside)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("skip.png"), withDestinationURL: outside)
        let app = App()
        app.defaults = UserDefaults(suiteName: temp.lastPathComponent)!
        app.store = try Store(url: temp.appendingPathComponent("notes.sqlite"))
        defer {
            app.list.orderOut(nil)
            app.screenshots.stop()
            UserDefaults.standard.removePersistentDomain(forName: temp.lastPathComponent)
        }
        func waitFor(_ count: Int) {
            let end = Date(timeIntervalSinceNow: 14)
            while !app.screenshots.status.hasPrefix("\(count) screenshot"), Date.now < end {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            XCTAssertEqual(app.screenshots.files.count, count, app.screenshots.status)
        }
        let start = Date()
        app.screenshots.connect(dir)
        app.togglePull()
        func ask(_ query: String) -> [Row] {
            app.list.filter.stringValue = query
            app.list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            return app.list.rows
        }
        _ = ask("exam room")
        waitFor(1)
        print("Seconds to first screenshot answer", Date().timeIntervalSince(start))
        let result = try XCTUnwrap(app.list.rows.first)
        XCTAssertEqual(result.answer, "HALB 204", result.note.text)
        XCTAssertNotNil(result.screenshot?.match(result.fact))
        XCTAssertNotNil(result.screenshot?.preview(result.fact))
        XCTAssertTrue(try app.store.load().isEmpty)
        let ticket = dir.appendingPathComponent("Concert.png")
        try save("Section 114, Row F, Seat 9", ticket)
        try save("Concert Section 111, Row D, Seat 7", first)
        app.screenshots.scan()
        waitFor(2)
        XCTAssertTrue(ask("exam room").isEmpty)
        XCTAssertEqual(Set(ask("concert seats").compactMap(\.answer)), ["Section 114, Row F, Seat 9","Section 111, Row D, Seat 7"])
        app.screenshots.togglePause()
        XCTAssertTrue(ask("concert seats").isEmpty)
        app.screenshots.togglePause()
        waitFor(2)
        let old = try XCTUnwrap(app.screenshots.files.first { $0.file.lastPathComponent == "Concert.png" })
        try FileManager.default.removeItem(at: first)
        app.screenshots.stop()
        app.store = try Store(url: app.store.url)
        waitFor(1)
        XCTAssertEqual(app.screenshots.files.first?.id, old.id)
        let ticketRow = try XCTUnwrap(ask("concert seats").first)
        try app.answers.update(AnswerLink("ticket", row: ticketRow))
        XCTAssertTrue(ask("ticket").first?.remembered == true)
        app.disconnectFolder()
        XCTAssertNil(AnswerBook(directory: temp).lookup("ticket"))
        XCTAssertTrue(ask("ticket").isEmpty)
        XCTAssertNil(ScreenshotFolder(directory: temp).root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ticket.path))
    }
}

extension PullToolsTests {
    @MainActor func testPhraseResolvesLiveAndIsScopedToOneQuery() throws {
        _ = NSApplication.shared
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = App()
        app.defaults = UserDefaults(suiteName: temp.lastPathComponent)!
        app.store = try Store(url: temp.appendingPathComponent("notes.sqlite"))
        defer {
            app.list.orderOut(nil)
            UserDefaults.standard.removePersistentDomain(forName: temp.lastPathComponent)
            try? FileManager.default.removeItem(at: temp)
        }
        // The saved JSON check below looks for "6C", which can also occur in a random UUID.
        let homeID = try XCTUnwrap(UUID(uuidString: "A1023500-4210-4030-8100-123456789ABC"))
        var home = Note(id: homeID, text: "Address: Unit 6C", saved: true, title: "Home")
        let cabin = Note(text: "Cabin address: 433 Main Road", saved: true)
        let office = Note(text: "Work address: 123 Elm Street", saved: true)
        try app.store.flush([home, cabin, office])
        app.togglePull()
        app.list.filter.stringValue = "my address"
        app.list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        XCTAssertEqual(Set(app.list.rows.compactMap(\.answer)), ["Unit 6C", "433 Main Road", "123 Elm Street"])
        app.list.orderOut(nil)
        let fact = Fact(value: "Unit 6C", line: home.text, range: NSRange(location: 9, length: 7), start: 0, note: 0, image: nil, isAnswer: true)
        let link = try AnswerLink("My address", row: Row(note: home, fact: fact))
        try app.answers.update(link)
        app.store = try Store(url: app.store.url)
        app.togglePull()
        func ask(_ query: String) -> [Row] {
            app.list.filter.stringValue = query
            app.list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            return app.list.rows
        }
        XCTAssertEqual(ask(" MY   ADDRESS ").first?.answer, "Unit 6C")
        XCTAssertTrue(app.list.rows[0].remembered)
        XCTAssertEqual(ask("cabin address").first?.note.id, cabin.id)
        home.text = "Address: Unit 7B"
        try app.store.flush(home)
        XCTAssertEqual(ask("my address").first?.answer, "Unit 7B")
        home.text += "\nAddress: Unit 3A"
        try app.store.flush(home)
        XCTAssertFalse(ask("my address").contains(where: \.remembered))
        XCTAssertTrue(app.list.needsChoice)
        home.text = ""
        try app.store.flush(home)
        XCTAssertFalse(ask("my address").contains { $0.answer == "Unit 6C" || $0.answer == "Unit 7B" })
        home.deleted = .now
        try app.store.flush(home)
        XCTAssertNil(link.resolve(app.store, files: []))
        XCTAssertFalse(try String(contentsOf: temp.appendingPathComponent("PullAnswers.json"), encoding: .utf8).contains("6C"))
        XCTAssertTrue(ask("project demo").isEmpty)
        XCTAssertEqual(app.list.addAnswer.title, "Add an answer…")
        try app.addAnswer("project demo", value: "https://example.com/demo")
        app.list.orderOut(nil)
        app.store = try Store(url: app.store.url)
        app.togglePull()
        let result = try XCTUnwrap(ask("project demo").first)
        XCTAssertEqual(result.answer, "https://example.com/demo")
        XCTAssertTrue(result.remembered)
        let renamed = try AnswerLink("demo URL", row: result)
        try app.answers.update(renamed, replacing: "project demo")
        XCTAssertNil(app.answers.lookup("project demo"))
        XCTAssertEqual(ask("demo URL").first?.answer, result.answer)
        try app.answers.update(nil, replacing: "demo URL")
        XCTAssertNil(app.answers.lookup("demo URL"))
        XCTAssertNotNil(try app.store.savedNote(result.note.id))
    }
}

extension PullToolsTests {
    @MainActor func testBrowserClipboardRestorationAndConcurrentCopy() {
        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        board.setString("original", forType: .string)
        XCTAssertTrue(PasteHandoff.perform("answer", board: board) { board.string(forType: .string) == "answer" })
        let timeout = Date().addingTimeInterval(3)
        while board.string(forType: .string) == "answer" && Date() < timeout {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(board.string(forType: .string), "original")
        XCTAssertTrue(PasteHandoff.perform("answer", board: board) { true })
        board.clearContents()
        board.setString("other copy", forType: .string)
        PasteHandoff.finish()
        XCTAssertEqual(board.string(forType: .string), "other copy")
        XCTAssertFalse(PasteHandoff.perform("answer", board: board) { false })
        XCTAssertEqual(board.string(forType: .string), "other copy")
    }
}
