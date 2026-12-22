import AppKit
import XCTest
@testable import FloatingNotes

final class ScreenshotFolderTests: XCTestCase {
    private final class Reads: @unchecked Sendable {
        private let lock = NSLock()
        private var names = [String]()
        func add(_ file: URL) { lock.withLock { names.append(file.lastPathComponent) } }
        func count(_ name: String) -> Int { lock.withLock { names.filter { $0 == name }.count } }
    }
    private var temp: URL!
    private var images: URL { temp.appendingPathComponent("images") }
    private var index: URL { temp.appendingPathComponent("ScreenshotIndex.json") }

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: temp) }

    private func save(_ text: String, _ name: String) throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 240, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 900, height: 240).fill()
        (text as NSString).draw(at: NSPoint(x: 40, y: 90), withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: images.appendingPathComponent(name))
    }
    private func damage(_ name: String, _ text: String = "not an image") throws {
        try Data(text.utf8).write(to: images.appendingPathComponent(name))
    }
    @MainActor private func folder(_ reads: Reads) -> ScreenshotFolder {
        let folder = ScreenshotFolder(directory: temp)
        folder.recognize = { reads.add($0); return Screenshot.recognize($0) }
        return folder
    }
    @MainActor private func finish(_ folder: ScreenshotFolder) {
        let deadline = Date(timeIntervalSinceNow: 60)
        while folder.status.hasPrefix("Checking") || folder.status.hasPrefix("Reading"), Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertLessThan(Date(), deadline, folder.status)
    }
    @MainActor private func scan(_ folder: ScreenshotFolder) {
        folder.scan()
        finish(folder)
    }
    private func written() throws -> Date {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: index.path)[.modificationDate] as? Date)
    }
    /// What a new launch would find.
    @MainActor private func indexed() -> [String] { ScreenshotFolder(directory: temp).files.map(\.file.lastPathComponent).sorted() }

    @MainActor func testAnUnreadableImageIsTriedOnceAndTheIndexIsWrittenOnce() throws {
        try save("Gate 14", "good.png")
        try damage("broken.png")
        let reads = Reads(), first = folder(reads)
        defer { first.stop() }
        first.connect(images)
        finish(first)
        let date = try written()
        for _ in 0..<2 {
            scan(first)
            XCTAssertEqual(first.status, "1 screenshots · 1 unreadable")
        }
        XCTAssertEqual(reads.count("broken.png"), 1)
        XCTAssertEqual(reads.count("good.png"), 1)
        XCTAssertEqual(try written(), date)

        first.togglePause()
        XCTAssertTrue(ScreenshotFolder(directory: temp).paused)
        first.togglePause()
        finish(first)
        XCTAssertFalse(ScreenshotFolder(directory: temp).paused)
        XCTAssertEqual(reads.count("broken.png"), 1)

        first.stop()
        let resumed = try written()
        let next = folder(reads)
        defer { next.stop() }
        next.start()
        finish(next)
        XCTAssertEqual(next.files, first.files)
        XCTAssertEqual(reads.count("good.png"), 1)
        XCTAssertEqual(reads.count("broken.png"), 2, "a new launch tries once more")
        XCTAssertEqual(try written(), resumed)

        next.disconnect()
        XCTAssertFalse(FileManager.default.fileExists(atPath: index.path))
    }

    @MainActor func testAChangedImageIsReadAgain() throws {
        try damage("ticket.png")
        let reads = Reads(), folder = folder(reads)
        defer { folder.stop() }
        folder.connect(images)
        finish(folder)
        XCTAssertEqual(folder.status, "0 screenshots · 1 unreadable")

        try save("Section 114", "ticket.png")
        scan(folder)
        XCTAssertEqual(folder.files.first?.lines.map(\.text), ["Section 114"])
        XCTAssertEqual(folder.status, "1 screenshots")
        XCTAssertEqual(indexed(), ["ticket.png"])

        try damage("ticket.png")
        scan(folder)
        scan(folder)
        XCTAssertEqual(reads.count("ticket.png"), 3)
        XCTAssertEqual(folder.status, "0 screenshots · 1 unreadable")
        XCTAssertEqual(indexed(), [])

        try FileManager.default.removeItem(at: images.appendingPathComponent("ticket.png"))
        scan(folder)
        XCTAssertEqual(folder.status, "0 screenshots")
    }

    @MainActor func testAnImageThatChangesWhileItIsReadIsTriedAgain() throws {
        try damage("saving.png", "half")
        let reads = Reads(), folder = folder(reads)
        defer { folder.stop() }
        folder.recognize = { file in
            reads.add(file)
            if reads.count("saving.png") == 1 { try? Data("the whole file".utf8).write(to: file) }
            return nil
        }
        folder.connect(images)
        finish(folder)
        scan(folder)
        scan(folder)
        XCTAssertEqual(reads.count("saving.png"), 2)
    }

    @MainActor func testTheIndexIsRightAfterTheFolderWasAway() throws {
        try save("Gate 14", "good.png")
        try damage("broken.png")
        let reads = Reads(), folder = folder(reads), away = temp.appendingPathComponent("away")
        defer { folder.stop() }
        folder.connect(images)
        finish(folder)
        try FileManager.default.moveItem(at: images, to: away)
        scan(folder)
        XCTAssertEqual(folder.status, "Folder unavailable")
        XCTAssertTrue(folder.files.isEmpty)
        try FileManager.default.moveItem(at: away, to: images)
        scan(folder)
        XCTAssertEqual(folder.status, "1 screenshots · 1 unreadable")
        XCTAssertEqual(reads.count("broken.png"), 1)
        XCTAssertEqual(indexed(), ["good.png"])
        XCTAssertEqual(ScreenshotFolder(directory: temp).files, folder.files)

        try FileManager.default.removeItem(at: images)
        scan(folder)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        scan(folder)
        XCTAssertEqual(folder.status, "0 screenshots")
        XCTAssertEqual(indexed(), [])
    }

    @MainActor func testScreenshotsAndRememberedAnswersComeBackWithTheFolder() throws {
        try save("Gate: B14", "gate.png")
        try save("Hall 7", "hall.png")
        let reads = Reads(), folder = folder(reads), away = temp.appendingPathComponent("away")
        let store = try Store(url: temp.appendingPathComponent("notes.sqlite"))
        defer { folder.stop() }
        folder.connect(images)
        finish(folder)
        let before = folder.files, line = "Gate: B14"
        let shot = try XCTUnwrap(before.first { $0.note.text == line })
        let fact = Fact(value: "B14", line: line, range: NSRange(location: 6, length: 3), start: 0, note: 0, image: nil, isAnswer: true)
        let link = try AnswerLink("my gate", row: Row(note: shot.note, fact: fact, screenshot: shot))
        XCTAssertEqual(link.resolve(store, files: folder.files)?.answer, "B14")
        var changes = 0
        folder.changed = { changes += 1 }

        try FileManager.default.moveItem(at: images, to: away)
        for _ in 0..<2 {
            scan(folder)
            XCTAssertEqual(folder.status, "Folder unavailable")
            XCTAssertTrue(folder.files.isEmpty)
            XCTAssertNil(link.resolve(store, files: folder.files))
        }
        XCTAssertEqual(changes, 1)

        // One went for good meanwhile and the other did not change.
        try FileManager.default.removeItem(at: away.appendingPathComponent("hall.png"))
        try FileManager.default.moveItem(at: away, to: images)
        scan(folder)
        XCTAssertEqual(folder.files, [shot])
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(link.resolve(store, files: folder.files)?.answer, "B14")
        XCTAssertEqual(reads.count("gate.png"), 1)
        XCTAssertEqual(ScreenshotFolder(directory: temp).files, [shot])
    }

    @MainActor func testScreenshotsComeBackIfTheFolderWentAwayDuringTheScan() throws {
        try save("Gate 14", "gate.png")
        let reads = Reads(), folder = folder(reads), from = images, away = temp.appendingPathComponent("away")
        defer { folder.stop() }
        folder.connect(images)
        finish(folder)
        let before = folder.files
        folder.listed = { try? FileManager.default.moveItem(at: from, to: away) }
        scan(folder)
        XCTAssertEqual(folder.status, "Folder unavailable")
        XCTAssertTrue(folder.files.isEmpty)
        folder.listed = {}
        try FileManager.default.moveItem(at: away, to: images)
        scan(folder)
        XCTAssertEqual(folder.files, before)
        XCTAssertEqual(reads.count("gate.png"), 1)
        XCTAssertEqual(indexed(), ["gate.png"])
    }

    @MainActor func testAnImageIsReadLaterIfTheFolderWentAwayDuringTheScan() throws {
        try save("Gate 14", "good.png")
        let reads = Reads(), folder = folder(reads), from = images, away = temp.appendingPathComponent("away")
        defer { folder.stop() }
        folder.recognize = { file in
            reads.add(file)
            if reads.count("good.png") == 1 { try? FileManager.default.moveItem(at: from, to: away) }
            return Screenshot.recognize(file)
        }
        folder.connect(images)
        finish(folder)
        XCTAssertTrue(folder.files.isEmpty)
        try FileManager.default.moveItem(at: away, to: images)
        scan(folder)
        XCTAssertEqual(folder.files.first?.lines.map(\.text), ["Gate 14"])
    }
}
