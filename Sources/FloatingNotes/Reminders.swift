import AppKit
import UserNotifications

/// For the note or for one checklist item in it.
struct Reminder: Codable, Equatable {
    var item: UUID?
    /// For a repeating one, the round to be done or the next one. Settling the note keeps it right.
    var due: Date
    var repeats: Repeat?
}

/// A reminder that still counts, with what it is about.
struct Due: Equatable {
    let note: UUID
    let item: UUID?
    let date: Date
    let words: String
    var repeats: Repeat?

    /// This one and the next few rounds, so that alerts keep coming for a while when the app is not running.
    var rounds: [Due] {
        guard let repeats else { return [self] }
        var round = max(repeats.next ?? repeats.round, Clock.reading(at: .now))
        return [self] + (0..<8).map { _ in
            round = repeats.after(round)
            return Due(note: note, item: item, date: Clock.moment(of: round), words: words)
        }
    }

    /// Names the alert. A new date makes a new alert, so comparing names is enough to spot every change.
    var id: String { "\(note)|\(item?.uuidString ?? "")|\(Int(date.timeIntervalSince1970))" }

    /// Reads the note and item back from an alert's name.
    static func target(of id: String) -> (note: UUID, item: UUID?)? {
        let parts = id.components(separatedBy: "|")
        guard parts.count == 3, let note = UUID(uuidString: parts[0]) else { return nil }
        return (note, UUID(uuidString: parts[1]))
    }
}

extension Note {
    /// Reminders of a saved note, the earliest first. One for an item counts only while its box is open, or if it
    /// has a next round. Nothing is removed when an item is checked or deleted, so unchecking or undo brings its
    /// reminder back.
    var due: [Due] {
        guard saved, deleted == nil, let reminders else { return [] }
        let body = text as NSString
        return reminders.compactMap { reminder in
            guard let item = reminder.item else {
                return Due(note: id, item: nil, date: reminder.due, words: heading, repeats: reminder.repeats)
            }
            guard let at = format?.items.first(where: { $0.id == item })?.at, at + 2 <= body.length,
                  body.substring(with: NSRange(location: at, length: 1)) == String(Mark.open.rawValue)
                    || (reminder.repeats?.next != nil && isDone(item)) else { return nil }
            let end = body.paragraphRange(for: NSRange(location: at, length: 0)).upperBound
            let words = body.substring(with: NSRange(location: at + 2, length: max(0, end - at - 2)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Due(note: id, item: item, date: reminder.due, words: words.isEmpty ? heading : words, repeats: reminder.repeats)
        }.sorted { $0.date < $1.date }
    }
}

/// Keeps the alerts macOS holds in step with the reminders in the notes. macOS delivers them by itself, also
/// when the app is not running and after sleep.
@MainActor
final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private var work: Task<Void, Never>?
    var open: (@MainActor (UUID, UUID?) -> Void)?
    /// macOS will not show alerts. Reminders still show in the menu.
    private(set) var blocked = false

    override init() {
        super.init()
        center.delegate = self
    }

    /// Alerts to cancel and to add. One that is due stays, as macOS may be about to show it after sleep.
    /// So does one for an unreadable note, as nobody knows what became of its reminder.
    nonisolated static func changes(_ held: Set<String>, _ due: [Due], unreadable: Set<String> = [],
                                    now: Date = .now) -> (cancel: [String], add: [Due]) {
        let rounds = due.map { $0.rounds.filter { $0.date > now } }
        // ponytail: macOS may keep only the 64 soonest, as iOS does. Others are added as these pass. Every reminder
        // gets its first alert before any gets a second, or daily ones would push out one that is weeks away.
        let first = rounds.compactMap(\.first).sorted { $0.date < $1.date }.prefix(64)
        let next = first + rounds.flatMap { $0.dropFirst() }.sorted { $0.date < $1.date }.prefix(64 - first.count)
        let wanted = Set(next.map(\.id) + due.filter { $0.date <= now }.map(\.id))
        return (held.subtracting(wanted).filter { !isFor(unreadable, $0) }.sorted(), next.filter { !held.contains($0.id) })
    }

    private nonisolated static func isFor(_ notes: Set<String>, _ id: String) -> Bool {
        Due.target(of: id).map { notes.contains($0.note.uuidString) } ?? false
    }

    func settle() async { await work?.value }

    func match(_ due: [Due], unreadable: Set<String>) {
        // One at a time, or an older list could bring back what a newer one has cancelled.
        work = Task { [center, work] in
            await work?.value
            var status = await center.notificationSettings().authorizationStatus
            if status == .notDetermined, due.contains(where: { $0.repeats != nil || $0.date > .now }) {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
                status = await center.notificationSettings().authorizationStatus
            }
            let held = Set(await center.pendingNotificationRequests().map(\.identifier))
            let (cancel, add) = Self.changes(held, due, unreadable: unreadable)
            center.removePendingNotificationRequests(withIdentifiers: cancel)
            var failed = false
            for reminder in add {
                let content = UNMutableNotificationContent()
                // Alerts show on the lock screen, so they never say what the note does.
                content.title = "Reminder"
                content.body = "Click to open the note."
                content.sound = .default
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second, .timeZone],
                                                            from: reminder.date)
                let request = UNNotificationRequest(identifier: reminder.id, content: content,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
                do { try await center.add(request) } catch { failed = true }
            }
            blocked = status == .denied || failed
            // Those already shown go once the reminder is done or moved.
            let wanted = Set(due.map(\.id)), shown = await center.deliveredNotifications().map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: shown.filter {
                !wanted.contains($0) && !Self.isFor(unreadable, $0)
            })
        }
    }

    // Also while Flono itself is in use.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    // Comes in on a background thread, and windows may only be opened on the main one.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let target = Due.target(of: response.notification.request.identifier)
        DispatchQueue.main.async { [weak self] in
            if let target { self?.open?(target.note, target.item) }
            done()
        }
    }
}

/// Picks a day, a time and how often. Return sets the reminder and Escape goes back.
final class ReminderPicker: FloatingPanel, NSWindowDelegate, NSTextFieldDelegate {
    static let size = CGSize(width: 220, height: 302)
    private let subject = NSTextField(labelWithString: "")
    let day = NSDatePicker(), time = NSDatePicker()
    /// Never, the three units, a line and Custom.
    let rhythm = NSPopUpButton(), unit = NSPopUpButton()
    let count = NSTextField(), stepper = NSStepper()
    let weekdays = NSSegmentedControl()
    let fresh = NSButton(checkboxWithTitle: "Uncheck all items", target: nil, action: nil)
    let setButton = TabButton(), clearButton = TabButton(), doneButton = TabButton()
    private let custom = NSView()
    private static let customTag = 4
    var choose: ((Reminder?) -> Void)?
    /// Ends the current round of a reminder on a whole note.
    var finishRound: (() -> Void)?
    var cancel: (() -> Void)?
    var fit: (CGRect) -> CGRect = { $0 }
    private var old: Repeat?
    private var offered = Date.distantPast
    private var canClear = false, hasItems = false, isLate = false

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        delegate = self
        title = "Reminder"
        subject.font = .systemFont(ofSize: 13, weight: .semibold)
        subject.textColor = .labelColor
        subject.lineBreakMode = .byTruncatingTail
        day.datePickerStyle = .clockAndCalendar
        day.datePickerElements = .yearMonthDay
        day.drawsBackground = false
        day.isBordered = false
        day.setAccessibilityLabel("Day")
        day.sizeToFit()
        time.datePickerStyle = .textFieldAndStepper
        time.datePickerElements = .hourMinute
        time.drawsBackground = false
        time.isBordered = false
        time.font = .systemFont(ofSize: 15)
        time.setAccessibilityLabel("Time")
        time.sizeToFit()
        for picker in [day, time] {
            picker.target = self
            picker.action = #selector(changed)
        }
        for (tag, name) in ["Does Not Repeat", "Daily", "Weekly", "Monthly", "Custom"].enumerated() {
            if tag == Self.customTag { rhythm.menu?.addItem(.separator()) }
            rhythm.addItem(withTitle: name)
            rhythm.lastItem?.tag = tag
        }
        rhythm.setAccessibilityLabel("Repeat")
        unit.addItems(withTitles: ["Days", "Weeks", "Months"])
        unit.setAccessibilityLabel("Unit")
        for popup in [rhythm, unit] {
            popup.isBordered = false
            popup.font = .systemFont(ofSize: 13)
            popup.target = self
            popup.action = #selector(rhythmChanged)
            popup.sizeToFit()
        }
        let every = NSTextField(labelWithString: "Every")
        every.font = .systemFont(ofSize: 13)
        every.sizeToFit()
        count.font = .systemFont(ofSize: 13)
        count.alignment = .right
        count.delegate = self
        count.setAccessibilityLabel("How many")
        stepper.minValue = 1
        stepper.maxValue = 99
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(stepped)
        stepper.sizeToFit()
        every.setFrameOrigin(CGPoint(x: 0, y: 4))
        count.frame = CGRect(x: every.frame.maxX + 6, y: 1, width: 32, height: 22)
        stepper.setFrameOrigin(CGPoint(x: count.frame.maxX + 3, y: (24 - stepper.frame.height) / 2))
        unit.setFrameOrigin(CGPoint(x: stepper.frame.maxX + 4, y: (24 - unit.frame.height) / 2))
        custom.setFrameSize(CGSize(width: unit.frame.maxX, height: 24))
        [every, count, stepper, unit].forEach(custom.addSubview)
        weekdays.segmentCount = 7
        weekdays.trackingMode = .selectAny
        weekdays.controlSize = .small
        weekdays.setAccessibilityLabel("Weekdays")
        for (index, number) in Self.order.enumerated() {
            weekdays.setLabel(Calendar.current.veryShortWeekdaySymbols[number - 1], forSegment: index)
            weekdays.setToolTip(Calendar.current.weekdaySymbols[number - 1], forSegment: index)
            weekdays.setWidth(25, forSegment: index)
        }
        weekdays.sizeToFit()
        fresh.font = .systemFont(ofSize: 12)
        fresh.toolTip = "Every round starts with an unchecked list"
        fresh.sizeToFit()
        setButton.style("Remind Me", self, #selector(setPressed))
        setButton.keyEquivalent = "\r"
        clearButton.style("Clear", self, #selector(clearPressed))
        doneButton.style("Done for Now", self, #selector(donePressed))
        doneButton.toolTip = "Remind me again at the next round"
        [subject, day, time, rhythm, custom, weekdays, fresh, doneButton, clearButton, setButton].forEach(surface.addSubview)
        layout()
    }

    /// Weekday numbers in the order this Mac shows them.
    private static var order: [Int] { (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 } }

    /// Rows from the bottom up, as many as the choices need. The top edge stays where it is.
    private func layout() {
        let repeats = rhythm.selectedTag() > 0, isCustom = rhythm.selectedTag() == Self.customTag
        custom.isHidden = !isCustom
        weekdays.isHidden = !isCustom || unit.indexOfSelectedItem != 1
        fresh.isHidden = !repeats || !hasItems
        doneButton.isHidden = !isLate
        clearButton.isHidden = !canClear
        clearButton.setFrameOrigin(CGPoint(x: 12, y: 10))
        setButton.setFrameOrigin(CGPoint(x: Self.size.width - 12 - setButton.frame.width, y: 10))
        var y: CGFloat = 44
        for row in [doneButton, fresh, weekdays, custom, rhythm, time] as [NSView] where !row.isHidden {
            row.setFrameOrigin(CGPoint(x: ((Self.size.width - row.frame.width) / 2).rounded(), y: y + ((24 - row.frame.height) / 2).rounded()))
            y += 30
        }
        day.setFrameOrigin(CGPoint(x: (Self.size.width - day.frame.width) / 2, y: y + 2))
        let height = day.frame.maxY + 42
        subject.frame = CGRect(x: 18, y: height - 35, width: Self.size.width - 36, height: 18)
        let size = CGSize(width: Self.size.width, height: height)
        let moved = CGRect(x: frame.minX, y: frame.maxY - height, width: size.width, height: height)
        setFrame(isVisible ? fit(moved) : moved, display: true)
        let loop = ([day, time, rhythm] as [NSView]) + (isCustom ? [count, stepper, unit] : [])
            + [weekdays, fresh, doneButton, clearButton, setButton].filter { !$0.isHidden }
        for (view, next) in zip(loop, loop.dropFirst() + [day]) { view.nextKeyView = next }
    }

    /// The chosen day at the chosen time, to the minute.
    var date: Date {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time.dateValue)
        return Calendar.current.date(bySettingHour: clock.hour!, minute: clock.minute!, second: 0, of: day.dateValue)!
    }

    /// What the choices add up to. The first round is the first that fits them, from the chosen day on.
    var reminder: Reminder {
        let tag = rhythm.selectedTag()
        guard tag > 0 else { return Reminder(due: date) }
        let start = Clock.reading(at: date), isCustom = tag == Self.customTag
        var rule = Repeat(unit: Repeat.Unit.allCases[isCustom ? unit.indexOfSelectedItem : tag - 1], start: start, round: start)
        if isCustom { rule.every = number }
        if rule.unit == .week {
            let chosen = isCustom ? Self.order.enumerated().filter { weekdays.isSelected(forSegment: $0.offset) }.map(\.element) : []
            rule.days = chosen.isEmpty ? [Repeat.weekday(start)] : chosen.sorted()
        }
        // With the same date and rhythm, keep counting from the old start. It may be on the 31st.
        if let old, date == offered, rule.sameRhythm(as: old) {
            rule.start = old.start
        } else if let old, old.unit == .month, rule.unit == .month, Calendar.current.isDate(date, inSameDayAs: offered) {
            // A new time or pace while it is due on the 28th still leads back to the 31st.
            let wanted = old.days.first ?? Clock.calendar.component(.day, from: old.start)
            if wanted > Clock.calendar.component(.day, from: start) { rule.days = [wanted] }
        }
        // Daily at 8:00, set in the afternoon, starts tomorrow.
        rule.round = rule.after(max(start.addingTimeInterval(-1), Clock.reading(at: .now)))
        rule.fresh = !fresh.isHidden && fresh.state == .on
        return Reminder(due: Clock.moment(of: rule.round), repeats: rule)
    }

    private var number: Int { min(99, max(1, count.integerValue)) }

    /// `items` says whether the reminder is for a whole note that has a checklist.
    func show(_ words: String, _ reminder: Reminder?, items: Bool = false, at frame: CGRect, now: Date = .now) {
        subject.stringValue = words
        old = reminder?.repeats
        // Without a date still to come, offer a full hour that is at least half an hour away.
        let hour = Calendar.current.dateInterval(of: .hour, for: now.addingTimeInterval(1800))!.end
        let due = reminder.map { reminder in
            guard reminder.due <= now, let rule = reminder.repeats else { return reminder.due }
            return Clock.moment(of: rule.after(max(rule.round, Clock.reading(at: now))))
        }
        offered = due.flatMap { $0 > now ? $0 : nil } ?? hour
        day.minDate = Calendar.current.startOfDay(for: now)
        day.dateValue = offered
        time.dateValue = offered
        let simple = old.map { $0.every <= 1 && $0.days.count < 2 } ?? true
        rhythm.selectItem(withTag: old.map { simple ? Repeat.Unit.allCases.firstIndex(of: $0.unit)! + 1 : Self.customTag } ?? 0)
        unit.selectItem(at: Repeat.Unit.allCases.firstIndex(of: old?.unit ?? .week)!)
        count.integerValue = old?.every ?? 1
        stepper.integerValue = number
        let days = old.flatMap { $0.unit != .week || $0.days.isEmpty ? nil : $0.days } ?? [Repeat.weekday(Clock.reading(at: offered))]
        for (index, number) in Self.order.enumerated() { weekdays.setSelected(days.contains(number), forSegment: index) }
        fresh.state = old?.fresh == true ? .on : .off
        canClear = reminder != nil
        hasItems = items
        isLate = reminder.map { $0.item == nil && $0.repeats != nil && $0.due <= now } ?? false
        changed()
        setFrame(frame, display: true)
        layout()
        setFrame(fit(self.frame), display: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(time)
    }

    @objc func changed() { setButton.isEnabled = reminder.due > .now }
    @objc func rhythmChanged() {
        layout()
        changed()
    }
    @objc private func stepped() { count.integerValue = stepper.integerValue }
    func controlTextDidChange(_ notification: Notification) { stepper.integerValue = number }
    func controlTextDidEndEditing(_ notification: Notification) { count.integerValue = number }

    @objc func setPressed() {
        // It may have passed while the picker was open.
        let reminder = reminder
        guard reminder.due > .now else { return changed() }
        finish(reminder)
    }
    @objc func clearPressed() { finish(nil) }
    @objc func donePressed() {
        orderOut(nil)
        finishRound?()
    }

    private func finish(_ reminder: Reminder?) {
        orderOut(nil)
        choose?(reminder)
    }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
        cancel?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers == "w" {
            cancelOperation(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func windowDidResignKey(_ notification: Notification) { orderOut(nil) }
}

extension Date {
    /// For the strip of a collapsed note, where little fits.
    func shortLabel(now: Date = .now) -> String {
        let calendar = Calendar.current
        if self <= now { return "Overdue" }
        if calendar.isDate(self, inSameDayAs: now) { return formatted(date: .omitted, time: .shortened) }
        if calendar.isDate(self, inSameDayAs: now.addingTimeInterval(86400)) { return "Tomorrow" }
        return formatted(.dateTime.day().month())
    }
}

extension NSMenuItem {
    /// A date followed by the words it belongs to, in grey.
    func setLabel(_ date: Date, _ words: String?) {
        title = date.menuLabel
        let label = NSMutableAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 0)])
        if let words {
            label.append(NSAttributedString(string: "  " + words.prefix(40) + (words.count > 40 ? "\u{2026}" : ""), attributes: [
                .font: NSFont.menuFont(ofSize: 0), .foregroundColor: NSColor.secondaryLabelColor]))
        }
        attributedTitle = label
    }
}
