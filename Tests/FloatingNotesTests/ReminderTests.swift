import AppKit
import XCTest
@testable import FloatingNotes

@MainActor
final class ReminderTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var store: Store!
    private let milk = UUID(), eggs = UUID()
    private let soon = Date(timeIntervalSinceNow: 3600), past = Date(timeIntervalSinceNow: -3600)

    override func setUp() async throws {
        _ = NSApplication.shared
        store = try Store(url: folder.appending(path: "notes.sqlite"))
    }

    override func tearDown() async throws {
        store = nil
        try? FileManager.default.removeItem(at: folder)
    }

    /// Two open items. The first reminder is for eggs and the second for the note.
    private func shopping() -> Note {
        var note = Note(text: "\u{2610} milk\n\u{2610} eggs", saved: true, title: "Shopping")
        note.format = Format(items: [.init(id: milk, at: 0), .init(id: eggs, at: 7)])
        note.reminders = [Reminder(item: nil, due: soon), Reminder(item: eggs, due: past)]
        return note
    }

    private func launch() throws -> App {
        let app = App(), suite = UUID().uuidString
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        app.store = store
        addTeardownBlock { @MainActor in
            UserDefaults.standard.removePersistentDomain(forName: suite)
            app.picker.orderOut(nil)
            app.panels.forEach { $0.orderOut(nil) }
        }
        return app
    }

    func testOnlyOpenItemsOfSavedNotesCount() throws {
        var note = shopping()
        XCTAssertEqual(note.due.map(\.words), ["eggs", "Shopping"])
        note.text = "\u{2610} milk\n\u{2611} eggs"
        XCTAssertEqual(note.due.map(\.item), [nil])
        // Unchecking brings it back, and so does undoing a deletion.
        note.text = "\u{2610} milk\n\u{2610} eggs"
        XCTAssertEqual(note.due.count, 2)
        note.deleted = .now
        XCTAssertEqual(note.due, [])
        note.deleted = nil
        note.saved = false
        XCTAssertEqual(note.due, [])
        // Damaged positions must not crash.
        note.saved = true
        note.format = Format(items: [.init(id: eggs, at: 500)])
        XCTAssertEqual(note.due.map(\.item), [nil])
    }

    func testStoreFindsRemindersAndReportsChanges() throws {
        var writes = 0
        store.didWrite = { writes += 1 }
        let note = shopping()
        try store.flush(note)
        try store.flush(Note(text: "says \"reminders\": only", saved: true))
        XCTAssertEqual(try store.load().first { $0.id == note.id }?.reminders, note.reminders)
        XCTAssertEqual(try store.due(), note.due)
        try store.erase([note])
        XCTAssertEqual(try store.due(), [])
        XCTAssertEqual(writes, 3)
        // Notes without reminders are stored as before.
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(Note(text: "a")), as: UTF8.self).contains("reminders"))
    }

    func testAlertsFollowTheReminders() throws {
        let due = shopping().due, eggs = due[0], whole = due[1]
        // What is overdue is not scheduled again.
        var (cancel, add) = Alerts.changes([], due)
        XCTAssertEqual([cancel, add.map(\.id)], [[], [whole.id]])
        // Nothing happens twice. An alert macOS has not delivered yet, as after sleep, is left to it.
        (cancel, add) = Alerts.changes([whole.id, eggs.id], due)
        XCTAssertEqual([cancel, add.map(\.id)], [[], []])
        // Moving one replaces its alert.
        var moved = shopping()
        moved.id = whole.note
        moved.reminders = [Reminder(item: nil, due: soon.addingTimeInterval(60))]
        (cancel, add) = Alerts.changes([whole.id], moved.due)
        XCTAssertEqual([cancel, add.map(\.id)], [[whole.id], moved.due.map(\.id)])
        XCTAssertEqual(Alerts.changes([whole.id], []).cancel, [whole.id])
        let target = try XCTUnwrap(Due.target(of: eggs.id))
        XCTAssertEqual(target.note, eggs.note)
        XCTAssertEqual(target.item, self.eggs)
        XCTAssertNil(try XCTUnwrap(Due.target(of: whole.id)).item)
        XCTAssertNil(Due.target(of: "other"))
        let many = (1...100).map { Due(note: UUID(), item: nil, date: soon.addingTimeInterval(Double(-$0)), words: "") }
        XCTAssertEqual(Alerts.changes([], many).add.map(\.id), many.suffix(64).reversed().map(\.id))
    }

    func testOpeningAReminderGoesToItsItem() throws {
        let note = shopping()
        try store.flush(note)
        let app = try launch()
        app.openReminder(note.id, item: milk)
        let panel = try XCTUnwrap(app.panels.first { $0.note.id == note.id })
        XCTAssertEqual(panel.editor.selectedRange(), NSRange(location: 6, length: 0))
        panel.toggleCollapsed()
        app.openReminder(note.id, item: eggs)
        XCTAssertFalse(panel.note.collapsed)
        XCTAssertEqual(panel.editor.selectedRange(), NSRange(location: 13, length: 0))
        // Items and notes that are gone.
        app.openReminder(note.id, item: UUID())
        app.openReminder(UUID(), item: nil)
        XCTAssertEqual(app.panels.count, 1)
    }

    func testMenuListsOverdueThenUpcoming() throws {
        try store.flush(shopping())
        let app = try launch(), menu = NSMenu()
        app.menuNeedsUpdate(menu)
        let entry = try XCTUnwrap(menu.item(withTitle: "Reminders")), items = try XCTUnwrap(entry.submenu).items
        XCTAssertEqual(items.map { $0.isSectionHeader ? $0.title : ($0.representedObject as? Due)?.words },
                       ["Overdue", "eggs", "Upcoming", "Shopping"])
        XCTAssertEqual(entry.badge?.itemCount, 1)
        app.chooseReminder(items[1])
        XCTAssertEqual(app.panels.first?.editor.selectedRange().location, 13)
    }

    func testSettingMovingAndClearing() throws {
        let app = try launch()
        app.toggle()
        let panel = try XCTUnwrap(app.panels.first)
        func entry(_ item: UUID? = nil) -> NSMenuItem { panel.filingItems(on: item)[2] }
        XCTAssertNil(entry().action)
        for key in ["[", "]", " "] { panel.editor.insertText(key, replacementRange: panel.editor.selectedRange()) }
        panel.editor.insertText("call home", replacementRange: panel.editor.selectedRange())
        let item = try XCTUnwrap(panel.editor.openItem(at: 4))
        panel.remindMe(entry(item))
        XCTAssertTrue(app.picker.isVisible)
        XCTAssertGreaterThan(app.picker.date, .now)
        XCTAssertTrue(app.picker.clearButton.isHidden)
        app.picker.setPressed()
        // A draft is saved, or the reminder would be lost with it.
        XCTAssertTrue(panel.note.saved)
        XCTAssertEqual(try store.due().map(\.words), ["call home"])
        XCTAssertFalse(panel.bell.isHidden)
        XCTAssertEqual(panel.editor.reminded, [item])
        panel.remindMe(entry())
        app.picker.setPressed()
        XCTAssertEqual(try store.due().count, 2)
        // Checking the item ends its reminder only.
        panel.editor.setSelectedRange(NSRange(location: 4, length: 0))
        panel.editor.toggleChecked()
        XCTAssertTrue(panel.flush())
        panel.showReminders()
        XCTAssertEqual(try store.due().map(\.item), [nil])
        XCTAssertEqual(panel.editor.reminded, [])
        panel.remindMe(entry())
        XCTAssertFalse(app.picker.clearButton.isHidden)
        app.picker.clearPressed()
        XCTAssertEqual(try store.due(), [])
        XCTAssertTrue(panel.bell.isHidden)
    }

    func testPickerGoesAwayWithItsNote() throws {
        let note = shopping()
        try store.flush(note)
        let app = try launch()
        app.openReminder(note.id, item: nil)
        let panel = try XCTUnwrap(app.panels.first)
        panel.remindMe(panel.filingItems()[2])
        XCTAssertTrue(app.picker.isVisible)
        app.toggle()
        XCTAssertFalse(app.picker.isVisible)
        app.toggle()
        panel.remindMe(panel.filingItems()[2])
        panel.deleteNote()
        XCTAssertFalse(app.picker.isVisible)
        XCTAssertEqual(try store.due(), [])
        app.toast.dismiss()
    }

    func testBellLineStaysClearOfTheListButton() throws {
        let note = shopping()
        try store.flush(note)
        let app = try launch()
        app.openReminder(note.id, item: nil)
        let panel = try XCTUnwrap(app.panels.first)
        for width in [400.0, 250, 600] {
            panel.setFrame(CGRect(origin: panel.frame.origin, size: CGSize(width: width, height: 440)), display: true)
            XCTAssertLessThan(panel.bell.frame.maxX, panel.listButton.frame.minX)
            XCTAssertGreaterThan(panel.bell.frame.width, 100)
        }
    }

    func testRestoringABackupBringsInItsReminders() throws {
        try store.flush(shopping())
        try store.backUp(now: Date(timeIntervalSinceNow: -86400))
        try store.erase(store.load())
        let app = try launch()
        app.alert = { XCTFail($0.localizedDescription) }
        app.confirmRestore = { _ in true }
        func wait() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.5)) }
        wait()
        XCTAssertNil(app.nextDue)
        let menu = NSMenu()
        app.menuNeedsUpdate(menu)
        app.chooseBackup(try XCTUnwrap(menu.item(withTitle: "Restore Backup")?.submenu?.items.last))
        wait()
        XCTAssertEqual(try XCTUnwrap(app.nextDue?.fireDate.timeIntervalSince(soon)), 0.5, accuracy: 0.1)
        app.nextDue?.invalidate()
    }

    func testPickerRefusesThePastAndCombinesDayAndTime() throws {
        let picker = ReminderPicker(), calendar = Calendar.current
        defer { picker.orderOut(nil) }
        var chosen: Date?
        picker.choose = { chosen = $0?.due }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: .now)!
        picker.show("a", Reminder(due: past), at: picker.frame)
        // An overdue one starts from a time still to come.
        XCTAssertTrue(picker.setButton.isEnabled)
        picker.day.minDate = nil
        picker.day.dateValue = past.addingTimeInterval(-86400)
        picker.changed()
        XCTAssertFalse(picker.setButton.isEnabled)
        picker.setPressed()
        XCTAssertNil(chosen)
        picker.day.dateValue = tomorrow
        picker.time.dateValue = calendar.date(bySettingHour: 7, minute: 45, second: 30, of: past)!
        picker.setPressed()
        XCTAssertEqual(chosen, calendar.date(bySettingHour: 7, minute: 45, second: 0, of: tomorrow))
    }

    func testShortLabels() {
        let calendar = Calendar.current, noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
        XCTAssertEqual(noon.shortLabel(now: noon), "Overdue")
        XCTAssertEqual(noon.addingTimeInterval(3600).shortLabel(now: noon),
                       noon.addingTimeInterval(3600).formatted(date: .omitted, time: .shortened))
        XCTAssertEqual(noon.addingTimeInterval(86400).shortLabel(now: noon), "Tomorrow")
    }
}
