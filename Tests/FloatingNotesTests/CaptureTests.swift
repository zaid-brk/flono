import AppKit
import XCTest
@testable import FloatingNotes

final class CaptureTests: XCTestCase {
    @MainActor func testSelectedTextBecomesANewDraft() throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        let app = App()
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        app.store = try Store(url: url)
        let board = NSPasteboard(name: .init(suite))
        defer {
            app.panels.forEach { $0.orderOut(nil) }
            board.releaseGlobally()
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        func capture(_ text: String) -> String {
            var problem: NSString = ""
            board.clearContents()
            board.setString(text, forType: .string)
            app.capture(board, userData: nil, error: &problem)
            return problem as String
        }
        try app.store.flush(Note(text: "Older draft"))

        // With every note hidden, the older draft comes back and the new one is on top.
        XCTAssertEqual(capture("let x = 1\n\u{1F600}"), "")
        XCTAssertEqual(app.panels.map(\.editor.string), ["Older draft", "let x = 1\n\u{1F600}"])
        let panel = try XCTUnwrap(app.panels.last)
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(panel.firstResponder === panel.editor)
        XCTAssertEqual(panel.editor.selectedRange().location, panel.editor.string.utf16.count)
        XCTAssertFalse(panel.note.saved)
        // Written at once, without waiting for an edit.
        XCTAssertEqual(try Set(Store(url: url).load().map(\.text)), ["Older draft", "let x = 1\n\u{1F600}"])

        XCTAssertEqual(capture("Second"), "")
        XCTAssertEqual(app.panels.count, 3)
        XCTAssertNotEqual(app.panels[1].note.accent, app.panels[2].note.accent)
        XCTAssertNotEqual(capture(" \n"), "")
        XCTAssertEqual(app.panels.count, 3)
    }
}
