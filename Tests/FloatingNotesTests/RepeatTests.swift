import AppKit
import XCTest
@testable import FloatingNotes

final class RepeatTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!, tokyo = TimeZone(identifier: "Asia/Tokyo")!
    private let milk = UUID(), eggs = UUID()

    /// A clock reading, such as "2026-03-08 09:00".
    private func at(_ words: String) -> Date {
        try! Date(words.replacingOccurrences(of: " ", with: "T") + ":00Z", strategy: .iso8601)
    }
    private func moment(_ words: String, _ zone: TimeZone? = nil) -> Date { Clock.moment(of: at(words), in: zone ?? newYork) }

    private func rule(_ unit: Repeat.Unit, _ start: String, every: Int = 1, days: [Int] = []) -> Repeat {
        Repeat(unit: unit, every: every, days: days, start: at(start), round: at(start))
    }
    private func rounds(_ rule: Repeat, _ count: Int) -> [Date] {
        (0..<count).reduce(into: []) { found, _ in found.append(rule.after(found.last ?? rule.start.addingTimeInterval(-1))) }
    }

    /// Two open items, with the reminder on eggs unless it is for the note.
    private func list(_ rule: Repeat, whole: Bool = false) -> Note {
        var note = Note(text: "\u{2610} milk\n\u{2610} eggs", saved: true, title: "Shopping")
        note.format = Format(items: [.init(id: milk, at: 0), .init(id: eggs, at: 7)])
        note.reminders = [Reminder(item: whole ? nil : eggs, due: Clock.moment(of: rule.round, in: newYork), repeats: rule)]
        return note
    }
    private let checkedEggs = "\u{2610} milk\n\u{2611} eggs", checkedAll = "\u{2611} milk\n\u{2611} eggs"
    private let open = "\u{2610} milk\n\u{2610} eggs"

    func testRounds() {
        XCTAssertEqual(rounds(rule(.day, "2026-12-30 09:00", every: 2), 3),
                       [at("2026-12-30 09:00"), at("2027-01-01 09:00"), at("2027-01-03 09:00")])
        // The 31st comes back after a short month, also in a leap year.
        XCTAssertEqual(rounds(rule(.month, "2028-01-31 09:00"), 4),
                       [at("2028-01-31 09:00"), at("2028-02-29 09:00"), at("2028-03-31 09:00"), at("2028-04-30 09:00")])
        XCTAssertEqual(rounds(rule(.month, "2026-11-30 09:00", every: 3), 3),
                       [at("2026-11-30 09:00"), at("2027-02-28 09:00"), at("2027-05-30 09:00")])
        // Starts on a Saturday, so weekdays begin on Monday.
        XCTAssertEqual(rounds(rule(.week, "2026-12-19 09:00", days: [2, 3, 4, 5, 6]), 6),
                       ["21", "22", "23", "24", "25", "28"].map { at("2026-12-\($0) 09:00") })
        XCTAssertEqual(rounds(rule(.week, "2026-12-16 09:00", every: 2, days: [4, 5]), 4),
                       [at("2026-12-16 09:00"), at("2026-12-17 09:00"), at("2026-12-30 09:00"), at("2026-12-31 09:00")])
        // Far from the start, and damaged rules, must still end.
        XCTAssertEqual(rule(.month, "2026-01-31 09:00").after(at("2030-02-28 09:00")), at("2030-03-31 09:00"))
        XCTAssertEqual(rule(.week, "2026-12-16 09:00", every: 0, days: [9]).after(at("2026-12-16 09:00")), at("2026-12-23 09:00"))
        XCTAssertEqual(rule(.day, "2026-12-16 09:00", every: -3).after(at("2026-12-16 09:00")), at("2026-12-17 09:00"))
    }

    func testClockChangesKeepTheTimeOfDay() {
        XCTAssertEqual(Clock.reading(at: moment("2026-03-08 09:00"), in: newYork), at("2026-03-08 09:00"))
        XCTAssertEqual(moment("2026-03-08 09:00").timeIntervalSince(moment("2026-03-07 09:00")), 23 * 3600)
        XCTAssertEqual(moment("2026-11-01 09:00").timeIntervalSince(moment("2026-10-31 09:00")), 25 * 3600)
        // 2:30 does not exist that day, and 1:30 comes twice in autumn.
        XCTAssertEqual(moment("2026-03-08 02:30"), moment("2026-03-08 03:30"))
        XCTAssertEqual(moment("2026-11-01 01:30").timeIntervalSince(moment("2026-11-01 00:30")), 3600)
        // One round each night, through both.
        for (from, to) in [("2026-03-07 02:30", "2026-03-09 02:30"), ("2026-10-31 01:30", "2026-11-02 01:30")] {
            var note = list(rule(.day, from)), seen = Set<Date>(), now = moment(from)
            while now <= moment(to) {
                note.settle(now: now, in: newYork)
                seen.insert(note.reminders![0].due)
                now += 600
            }
            XCTAssertEqual(seen.count, 3)
        }
    }

    func testCheckingEndsOnlyThisRound() {
        var note = list(rule(.day, "2026-12-19 09:00"))
        note.text = checkedEggs
        note.settle(now: moment("2026-12-19 10:00"), in: newYork)
        XCTAssertEqual(note.reminders?[0].due, moment("2026-12-20 09:00"))
        XCTAssertEqual(note.text, checkedEggs)
        XCTAssertEqual(note.due.count, 1)
        // Unchecking brings the round back.
        var undone = note
        undone.text = open
        undone.settle(now: moment("2026-12-19 11:00"), in: newYork)
        XCTAssertEqual(undone.reminders?[0].due, moment("2026-12-19 09:00"))
        // Nothing happens early, and nothing happens twice.
        let before = note
        note.settle(now: moment("2026-12-20 08:59"), in: newYork)
        XCTAssertEqual(note, before)
        note.settle(now: moment("2026-12-20 09:00"), in: newYork)
        XCTAssertEqual(note.text, open)
        XCTAssertEqual(note.reminders?[0].due, moment("2026-12-20 09:00"))
        let after = note
        note.settle(now: moment("2026-12-20 09:00"), in: newYork)
        XCTAssertEqual(note, after)
        // Checked ahead of time, it skips the round that was still to come.
        var early = list(rule(.week, "2026-12-21 09:00"))
        early.text = checkedEggs
        early.settle(now: moment("2026-12-20 09:00"), in: newYork)
        XCTAssertEqual(early.reminders?[0].due, moment("2026-12-28 09:00"))
    }

    func testMissedRoundsCountAsOne() {
        // Asleep or switched off for days.
        var note = list(rule(.day, "2026-12-19 09:00"))
        note.settle(now: moment("2026-12-24 12:00"), in: newYork)
        XCTAssertEqual(note.reminders?[0].due, moment("2026-12-24 09:00"))
        note.text = checkedEggs
        note.settle(now: moment("2026-12-24 12:01"), in: newYork)
        XCTAssertEqual(note.reminders?[0].due, moment("2026-12-25 09:00"))
        // Done before a long sleep, it is open again after it.
        note.settle(now: moment("2026-12-30 12:00"), in: newYork)
        XCTAssertEqual(note.text, open)
        XCTAssertEqual(note.reminders?[0].due, moment("2026-12-30 09:00"))
    }

    func testTimeZoneChangeKeepsTheClockTime() {
        var note = list(rule(.day, "2026-12-20 09:00"))
        note.settle(now: moment("2026-12-19 12:00"), in: tokyo)
        XCTAssertEqual(note.reminders?[0].due, moment("2026-12-20 09:00", tokyo))
        XCTAssertNotEqual(note.reminders?[0].due, moment("2026-12-20 09:00"))
    }

    func testWholeNote() {
        var fresh = rule(.day, "2026-12-19 08:00")
        // Without the choice, boxes are left alone.
        var note = list(fresh, whole: true)
        note.text = checkedAll
        note.settle(now: moment("2026-12-21 08:00"), in: newYork)
        XCTAssertEqual(note.text, checkedAll)
        XCTAssertEqual(note.reminders?[0].due, moment("2026-12-21 08:00"))
        note.reminders?[0].repeats?.finish(now: moment("2026-12-21 08:30"))
        note.settle(now: moment("2026-12-21 08:30"), in: newYork)
        XCTAssertGreaterThan(note.reminders![0].due, moment("2026-12-21 08:30"))

        fresh.fresh = true
        note = list(fresh, whole: true)
        note.text = checkedAll
        note.settle(now: moment("2026-12-18 20:00"), in: newYork)
        XCTAssertEqual(note.reminders?[0].due, moment("2026-12-19 08:00"))
        note.settle(now: moment("2026-12-19 08:00"), in: newYork)
        XCTAssertEqual(note.text, open)
        // Half a list stays overdue until the next round clears it, and a whole one ends the round.
        note.text = checkedEggs
        note.settle(now: moment("2026-12-19 09:00"), in: newYork)
        XCTAssertEqual(note.text, checkedEggs)
        XCTAssertEqual(note.reminders?[0].due, moment("2026-12-19 08:00"))
        note.text = checkedAll
        note.settle(now: moment("2026-12-19 10:00"), in: newYork)
        XCTAssertEqual(note.reminders?[0].due, moment("2026-12-20 08:00"))
        XCTAssertEqual(note.text, checkedAll)
        // An item with its own rounds keeps to them.
        var weekly = rule(.week, "2026-12-19 08:00")
        weekly.next = at("2026-12-26 08:00")
        note.reminders?.append(Reminder(item: eggs, due: moment("2026-12-26 08:00"), repeats: weekly))
        note.settle(now: moment("2026-12-20 08:00"), in: newYork)
        XCTAssertEqual(note.text, checkedEggs)
    }

    func testOtherNotesStayAsTheyWere() {
        var note = list(rule(.day, "2026-12-19 09:00"))
        note.deleted = .now
        var same = note
        same.settle()
        XCTAssertEqual(same, note)
        note.deleted = nil
        note.format = nil
        note.text = "\u{2611}"
        note.settle()
        XCTAssertEqual(note.due, [])
        note.reminders = [Reminder(item: eggs, due: .distantPast)]
        same = note
        same.settle()
        XCTAssertEqual(same, note)
        XCTAssertFalse(String(decoding: try! JSONEncoder().encode(note), as: UTF8.self).contains("repeats"))
    }

    func testAlertsForTheNextRounds() throws {
        let start = Clock.reading(at: .now).addingTimeInterval(-3600)
        var note = list(Repeat(unit: .day, start: start, round: start))
        note.settle()
        let due = try XCTUnwrap(note.due.first), names = due.rounds.map(\.id)
        XCTAssertEqual(Set(names).count, 9)
        XCTAssertEqual(Alerts.changes([], [due]).add.count, 8)
        // Once checked, the alert for this round goes and the others stay.
        note.text = checkedEggs
        note.settle()
        let (cancel, add) = Alerts.changes(Set(names), note.due)
        XCTAssertEqual(cancel, [due.id])
        XCTAssertEqual(add.count, 1)
        // Many daily ones leave room for a single one far away, and the total stays within what macOS keeps.
        let daily = (0..<20).map { _ in Due(note: UUID(), item: nil, date: due.date, words: "", repeats: due.repeats) }
        let far = Due(note: UUID(), item: nil, date: Date(timeIntervalSinceNow: 90 * 86400), words: "")
        let all = Alerts.changes([], daily + [far]).add
        XCTAssertEqual(all.count, 64)
        XCTAssertTrue(all.contains(far))
    }

    func testFreshListLeavesOldRemindersEnded() {
        var daily = rule(.day, "2026-12-19 08:00")
        daily.fresh = true
        var note = list(daily, whole: true)
        note.text = checkedEggs
        let past = Reminder(item: eggs, due: moment("2026-12-10 08:00")), ahead = Reminder(item: eggs, due: moment("2026-12-30 08:00"))
        let unfinished = Reminder(item: milk, due: moment("2026-12-10 08:00"))
        note.reminders? += [past, ahead, unfinished]
        note.settle(now: moment("2026-12-19 08:00"), in: newYork)
        XCTAssertEqual(note.text, open)
        XCTAssertEqual(note.reminders?.dropFirst(), [ahead, unfinished])
    }

    func testClockPutBackAfterBeingWrong() {
        let now = moment("2026-12-19 12:00"), wrong = moment("2027-12-19 12:00")
        for text in [open, checkedEggs] {
            var note = list(rule(.day, "2026-12-19 09:00"))
            note.text = text
            note.settle(now: now, in: newYork)
            note.settle(now: wrong, in: newYork)
            note.text = text
            note.settle(now: wrong, in: newYork)
            note.settle(now: now, in: newYork)
            XCTAssertLessThan(note.reminders![0].due.timeIntervalSince(now), 2 * 86400)
            let again = note
            note.settle(now: now, in: newYork)
            XCTAssertEqual(note, again)
        }
    }

    func testLabels() {
        XCTAssertEqual(rule(.day, "2026-12-19 09:00").label, "daily")
        XCTAssertEqual(rule(.week, "2026-12-19 09:00", days: [7]).label, "weekly")
        XCTAssertEqual(rule(.week, "2026-12-19 09:00", days: [2, 3, 4, 5, 6]).label, "weekdays")
        XCTAssertEqual(rule(.month, "2026-12-19 09:00", every: 3).label, "every 3 months")
    }

    // MARK: In the app

    @MainActor private func launch(_ note: Note) throws -> (App, Panel) {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), suite = UUID().uuidString
        let app = App()
        app.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        app.store = try Store(url: folder.appending(path: "notes.sqlite"))
        try app.store.flush(note)
        addTeardownBlock { @MainActor in
            UserDefaults.standard.removePersistentDomain(forName: suite)
            app.picker.orderOut(nil)
            app.panels.forEach { $0.orderOut(nil) }
            try? FileManager.default.removeItem(at: folder)
        }
        app.openReminder(note.id, item: nil)
        return (app, try XCTUnwrap(app.panels.first { $0.note.id == note.id }))
    }

    /// Eggs were done, and their next round came a minute ago.
    private func waiting() -> Note {
        let round = Clock.reading(at: .now).addingTimeInterval(-60)
        var rule = Repeat(unit: .day, start: round.addingTimeInterval(-86400), round: round.addingTimeInterval(-86400))
        rule.next = round
        var note = list(rule)
        note.text = checkedEggs
        note.modified = Date(timeIntervalSince1970: 1_700_000_000)
        return note
    }

    @MainActor func testOpenNoteResetsWithoutBeingEdited() throws {
        let (app, panel) = try launch(waiting())
        panel.editor.setSelectedRange(NSRange(location: 4, length: 0))
        panel.settleReminders()
        XCTAssertEqual(panel.editor.string, open)
        XCTAssertEqual(panel.editor.selectedRange(), NSRange(location: 4, length: 0))
        XCTAssertEqual(panel.editor.format?.items.map(\.id), [milk, eggs])
        XCTAssertTrue(panel.flush())
        XCTAssertEqual(try app.store.load().first?.text, open)
        XCTAssertEqual(panel.note.modified, Date(timeIntervalSince1970: 1_700_000_000))
        // Checking it ends the round, keeps its bell, and undo takes that back.
        panel.editor.setSelectedRange(NSRange(location: 9, length: 0))
        panel.editor.toggleChecked()
        XCTAssertTrue(panel.flush())
        panel.showReminders()
        XCTAssertGreaterThan(try XCTUnwrap(panel.note.due.first).date, .now)
        XCTAssertEqual(panel.editor.reminded, [eggs])
        XCTAssertEqual(panel.editor.openItem(at: 9), eggs)
        panel.undoManager(for: panel.editor)?.undo()
        XCTAssertTrue(panel.flush())
        XCTAssertLessThan(try XCTUnwrap(panel.note.due.first).date, .now)
    }

    @MainActor func testResetWaitsForAnInputMethod() throws {
        let (_, panel) = try launch(waiting())
        // Opening does not settle, so the round is still waiting.
        XCTAssertEqual(panel.editor.string, checkedEggs)
        let end = panel.editor.string.utf16.count
        panel.editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: end, length: 0))
        panel.settleReminders()
        XCTAssertTrue(panel.flush())
        XCTAssertTrue(panel.editor.hasMarkedText())
        panel.editor.insertText("\u{4F60}", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(panel.flush())
        XCTAssertEqual(panel.editor.string, open + "\u{4F60}")
        XCTAssertEqual(panel.note.text, panel.editor.string)
    }

    @MainActor func testPickerKeepsTheThirtyFirstAndStartsTomorrow() throws {
        _ = NSApplication.shared
        let picker = ReminderPicker(), calendar = Calendar.current
        defer { picker.orderOut(nil) }
        // Now and due in February, so that the 31st is due on the 28th.
        let now = calendar.date(from: DateComponents(year: 2030, month: 2, day: 10, hour: 12))!
        var monthly = rule(.month, "2029-12-31 09:00")
        monthly.round = at("2030-02-28 09:00")
        picker.show("a", Reminder(due: Clock.moment(of: monthly.round), repeats: monthly), at: picker.frame, now: now)
        XCTAssertEqual(picker.reminder.repeats?.start, monthly.start)
        picker.time.dateValue = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: picker.time.dateValue)!
        var set = try XCTUnwrap(picker.reminder.repeats)
        XCTAssertEqual([set.round, set.after(set.round)], [at("2030-02-28 10:00"), at("2030-03-31 10:00")])
        picker.rhythm.selectItem(withTag: 4)
        picker.count.integerValue = 2
        picker.rhythmChanged()
        set = try XCTUnwrap(picker.reminder.repeats)
        XCTAssertEqual([set.round, set.after(set.after(set.round))], [at("2030-02-28 10:00"), at("2030-06-30 10:00")])
        XCTAssertEqual(set.start, at("2030-02-28 10:00"))
        // Changed once more, it still knows the day.
        picker.show("a", Reminder(due: Clock.moment(of: set.round), repeats: set), at: picker.frame, now: now)
        picker.rhythm.selectItem(withTag: 3)
        picker.rhythmChanged()
        set = try XCTUnwrap(picker.reminder.repeats)
        XCTAssertEqual([set.round, set.after(set.round)], [at("2030-02-28 10:00"), at("2030-03-31 10:00")])
        // The note keeps the date that the picker showed, with no earlier round from the old pace.
        var note = list(set, whole: true)
        note.settle(now: moment("2030-01-05 12:00"), in: newYork)
        XCTAssertEqual(note.reminders?[0].due, moment("2030-02-28 10:00"))
        note.settle(now: moment("2030-03-01 12:00"), in: newYork)
        XCTAssertEqual(note.reminders?[0].due, moment("2030-02-28 10:00"))

        picker.show("a", nil, at: picker.frame)
        let past = Date(timeIntervalSinceNow: -120)
        picker.day.minDate = nil
        (picker.day.dateValue, picker.time.dateValue) = (past, past)
        picker.changed()
        XCTAssertFalse(picker.setButton.isEnabled)
        picker.rhythm.selectItem(withTag: 1)
        picker.rhythmChanged()
        XCTAssertTrue(picker.setButton.isEnabled)
        XCTAssertEqual(picker.reminder.due.timeIntervalSince(past), 86400, accuracy: 3700)
    }

    @MainActor func testClosedNotesResetInTheStore() throws {
        let note = waiting(), (app, panel) = try launch(Note(text: "other", saved: true))
        defer { panel.orderOut(nil) }
        try app.store.flush(note)
        try app.store.settle(except: [note.id])
        XCTAssertEqual(try app.store.load().first { $0.id == note.id }?.text, checkedEggs)
        var writes = 0
        app.store.didWrite = { writes += 1 }
        try app.store.settle(except: [])
        try app.store.settle(except: [])
        let stored = try XCTUnwrap(app.store.load().first { $0.id == note.id })
        XCTAssertEqual(stored.text, open)
        XCTAssertEqual(stored.modified, note.modified)
        XCTAssertEqual(writes, 1)
    }

    @MainActor func testPickerSetsAndKeepsRhythms() throws {
        var note = list(rule(.day, "2026-12-19 09:00"))
        note.reminders = nil
        let (app, panel) = try launch(note), picker = app.picker
        func ask(_ item: UUID? = nil) { panel.askForReminder?(item) }
        ask()
        let height = picker.frame.height, top = picker.frame.maxY
        XCTAssertTrue(picker.fresh.isHidden)
        picker.rhythm.selectItem(withTag: 4)
        picker.rhythmChanged()
        XCTAssertGreaterThan(picker.frame.height, height)
        XCTAssertEqual(picker.frame.maxY, top, accuracy: 1)
        XCTAssertFalse(picker.fresh.isHidden || picker.weekdays.isHidden)
        picker.count.integerValue = 2
        for index in 0..<7 { picker.weekdays.setSelected(index < 3, forSegment: index) }
        picker.fresh.state = .on
        picker.setPressed()
        let set = try XCTUnwrap(panel.note.reminders?.first?.repeats)
        XCTAssertEqual([set.every, set.days.count], [2, 3])
        XCTAssertTrue(set.fresh && set.unit == .week)
        // Opening it again shows the same, and setting it without a change keeps it.
        ask()
        XCTAssertEqual(picker.rhythm.selectedTag(), 4)
        XCTAssertFalse(picker.clearButton.isHidden)
        XCTAssertTrue(picker.doneButton.isHidden)
        picker.setPressed()
        XCTAssertEqual(panel.note.reminders?.first?.repeats, set)
        // An item has no list of its own.
        ask(eggs)
        picker.rhythm.selectItem(withTag: 1)
        picker.rhythmChanged()
        XCTAssertTrue(picker.fresh.isHidden)
        picker.setPressed()
        XCTAssertEqual(panel.note.reminders?.count, 2)
        // Set on a checked item, it waits for the first round.
        panel.editor.setSelectedRange(NSRange(location: 9, length: 0))
        panel.editor.toggleChecked()
        XCTAssertTrue(panel.flush())
        ask(eggs)
        picker.setPressed()
        let eggsRule = try XCTUnwrap(panel.note.reminders?.first { $0.item == eggs }?.repeats)
        XCTAssertEqual(eggsRule.next, eggsRule.round)
        XCTAssertTrue(panel.note.isDone(eggs))
        // One that does not repeat needs an open box.
        panel.showReminders()
        ask(eggs)
        picker.rhythm.selectItem(withTag: 0)
        picker.setPressed()
        XCTAssertFalse(panel.note.isDone(eggs))
    }

    @MainActor func testDoneForNow() throws {
        let start = Clock.reading(at: .now).addingTimeInterval(-3600)
        var note = list(Repeat(unit: .day, start: start, round: start), whole: true)
        note.settle()
        let (app, panel) = try launch(note)
        panel.askForReminder?(nil)
        XCTAssertFalse(app.picker.doneButton.isHidden)
        XCTAssertGreaterThan(app.picker.date, .now)
        app.picker.donePressed()
        XCTAssertEqual(try XCTUnwrap(panel.note.reminders?.first).due.timeIntervalSinceNow, 23 * 3600, accuracy: 3700)
        XCTAssertEqual(panel.note.due.count, 1)
    }
}
