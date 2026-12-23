import AppKit
import XCTest
@testable import FloatingNotes

@MainActor
final class WelcomeTests: XCTestCase {
    private var root: URL!, app: App!, suite = ""

    override func setUpWithError() throws {
        _ = NSApplication.shared
        suite = UUID().uuidString
        root = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        app = App()
        app.defaults = UserDefaults(suiteName: suite)!
        app.store = try Store(url: root.appending(path: "notes.sqlite"))
    }

    override func tearDown() {
        app.defaults.removePersistentDomain(forName: suite)
        app = nil
        try? FileManager.default.removeItem(at: root)
    }

    func testOnlySomeoneWithoutNotesIsNewAndOnlyOnce() throws {
        XCTAssertTrue(app.isNewUser())
        XCTAssertFalse(app.isNewUser())
        app.defaults.removeObject(forKey: "welcomed")
        // A draft counts.
        try app.store.flush(Note(text: "Milk", saved: false, title: "Shop"))
        XCTAssertFalse(app.isNewUser())
        XCTAssertTrue(app.defaults.bool(forKey: "welcomed"))
    }

    func testEachButtonAsksAndOpensItsSettings() {
        let welcome = Welcome()
        var text = false, screen = false, asked = [String](), opened = [String]()
        welcome.access = CaptureAccess(trusted: { text }, screenAllowed: { screen },
                                       askForText: { asked.append("text") }, askForScreen: { asked.append("screen") })
        welcome.open = { opened.append($0.query ?? "") }
        welcome.fill(.control, .pullCommand, .captureC)
        welcome.textButton.performClick(nil)
        welcome.screenButton.performClick(nil)
        XCTAssertEqual(asked, ["text", "screen"])
        XCTAssertEqual(opened, ["Privacy_Accessibility", "Privacy_ScreenCapture"])
        text = true
        welcome.refresh()
        XCTAssertEqual([welcome.textButton.isHidden, welcome.screenButton.isHidden], [true, false])
        screen = true
        welcome.refresh()
        XCTAssertTrue(welcome.screenButton.isHidden)
        text = false
        welcome.refresh()
        XCTAssertFalse(welcome.textButton.isHidden)
    }

    func testDoubleControlStartsAgainOnceAllowed() throws {
        let shortcut = Shortcut()
        defer { shortcut.stop() }
        var allowed = false
        shortcut.trusted = { allowed }
        try shortcut.start(.control) {}
        XCTAssertFalse(shortcut.retry())
        allowed = true
        XCTAssertTrue(shortcut.retry())
        XCTAssertEqual(shortcut.binding, .control)
        XCTAssertFalse(shortcut.retry())
        // Another choice made in the meantime stays.
        for choice in [Binding.off, .command] {
            allowed = false
            try shortcut.start(.control) {}
            try shortcut.start(choice) {}
            allowed = true
            XCTAssertFalse(shortcut.retry())
            XCTAssertEqual(shortcut.binding, choice)
        }
    }

    /// Draws the panel into a file without showing it: FLONO_DRAW=/some/folder swift test --filter testDraw
    func testDraw() throws {
        guard let folder = ProcessInfo.processInfo.environment["FLONO_DRAW"] else { throw XCTSkip("Only for looking at it") }
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let welcome = Welcome()
            welcome.appearance = NSAppearance(named: look)
            welcome.access = CaptureAccess(trusted: { name == "dark" }, screenAllowed: { false }, askForText: {}, askForScreen: {})
            app.tint(welcome, .pine)
            welcome.fill(.control, .pullCommand, .captureC)
            let view = welcome.surface, bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "welcome-\(name).png"))
        }
    }
}
