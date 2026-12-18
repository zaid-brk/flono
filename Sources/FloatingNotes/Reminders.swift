import AppKit
import UserNotifications

/// Alerts once, for the note or for one checklist item in it.
struct Reminder: Codable, Equatable {
    var item: UUID?
    var due: Date
}

/// A reminder that still counts, with what it is about.
struct Due: Equatable {
    let note: UUID
    let item: UUID?
    let date: Date
    let words: String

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
    /// Reminders of a saved note, the earliest first. One for an item counts only while its box is open. Nothing
    /// is removed when an item is checked or deleted, so unchecking or undo brings its reminder back.
    var due: [Due] {
        guard saved, deleted == nil, let reminders else { return [] }
        let body = text as NSString
        return reminders.compactMap { reminder in
            guard let item = reminder.item else {
                return Due(note: id, item: nil, date: reminder.due, words: heading)
            }
            guard let at = format?.items.first(where: { $0.id == item })?.at, at + 2 <= body.length,
                  body.substring(with: NSRange(location: at, length: 1)) == String(Mark.open.rawValue) else { return nil }
            let line = body.substring(with: body.paragraphRange(for: NSRange(location: at, length: 0)))
            let words = line.dropFirst(2).trimmingCharacters(in: .whitespacesAndNewlines)
            return Due(note: id, item: item, date: reminder.due, words: words.isEmpty ? heading : words)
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

    /// Alerts to cancel and reminders to add. One that is due stays, as macOS may be about to show it after sleep.
    nonisolated static func changes(_ held: Set<String>, _ due: [Due], now: Date = .now) -> (cancel: [String], add: [Due]) {
        let wanted = Set(due.map(\.id))
        // ponytail: macOS may keep only the 64 soonest, as iOS does. Later ones are added as these pass.
        let next = due.filter { $0.date > now }.sorted { $0.date < $1.date }.prefix(64)
        return (held.subtracting(wanted).sorted(), next.filter { !held.contains($0.id) })
    }

    func settle() async { await work?.value }

    func match(_ due: [Due]) {
        // One at a time, or an older list could bring back what a newer one has cancelled.
        work = Task { [center, work] in
            await work?.value
            var status = await center.notificationSettings().authorizationStatus
            if status == .notDetermined, due.contains(where: { $0.date > .now }) {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
                status = await center.notificationSettings().authorizationStatus
            }
            let held = Set(await center.pendingNotificationRequests().map(\.identifier))
            let (cancel, add) = Self.changes(held, due)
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
            center.removeDeliveredNotifications(withIdentifiers: shown.filter { !wanted.contains($0) })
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

/// Picks a day and a time. Return sets the reminder and Escape goes back.
final class ReminderPicker: FloatingPanel, NSWindowDelegate {
    static let size = CGSize(width: 220, height: 274)
    private let subject = NSTextField(labelWithString: "")
    let day = NSDatePicker(), time = NSDatePicker()
    let setButton = TabButton(), clearButton = TabButton()
    var choose: ((Date?) -> Void)?
    var cancel: (() -> Void)?

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        delegate = self
        title = "Reminder"
        subject.font = .systemFont(ofSize: 13, weight: .semibold)
        subject.textColor = .labelColor
        subject.lineBreakMode = .byTruncatingTail
        subject.frame = CGRect(x: 18, y: Self.size.height - 35, width: Self.size.width - 36, height: 18)
        day.datePickerStyle = .clockAndCalendar
        day.datePickerElements = .yearMonthDay
        day.drawsBackground = false
        day.isBordered = false
        day.setAccessibilityLabel("Day")
        day.sizeToFit()
        day.setFrameOrigin(CGPoint(x: (Self.size.width - day.frame.width) / 2, y: 84))
        time.datePickerStyle = .textFieldAndStepper
        time.datePickerElements = .hourMinute
        time.drawsBackground = false
        time.isBordered = false
        time.font = .systemFont(ofSize: 15)
        time.setAccessibilityLabel("Time")
        time.sizeToFit()
        time.setFrameOrigin(CGPoint(x: (Self.size.width - time.frame.width) / 2, y: 48))
        for picker in [day, time] {
            picker.target = self
            picker.action = #selector(changed)
        }
        setButton.style("Remind Me", self, #selector(setPressed))
        setButton.keyEquivalent = "\r"
        setButton.setFrameOrigin(CGPoint(x: Self.size.width - 12 - setButton.frame.width, y: 10))
        clearButton.style("Clear", self, #selector(clearPressed))
        clearButton.setFrameOrigin(CGPoint(x: 12, y: 10))
        [subject, day, time, clearButton, setButton].forEach(surface.addSubview)
        day.nextKeyView = time
        time.nextKeyView = clearButton
        clearButton.nextKeyView = setButton
        setButton.nextKeyView = day
    }

    /// The chosen day at the chosen time, to the minute.
    var date: Date {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time.dateValue)
        return Calendar.current.date(bySettingHour: clock.hour!, minute: clock.minute!, second: 0, of: day.dateValue)!
    }

    func show(_ words: String, _ due: Date?, at frame: CGRect, now: Date = .now) {
        subject.stringValue = words
        // Without a date still to come, offer a full hour that is at least half an hour away.
        let hour = Calendar.current.dateInterval(of: .hour, for: now.addingTimeInterval(1800))!.end
        let start = due.flatMap { $0 > now ? $0 : nil } ?? hour
        day.minDate = Calendar.current.startOfDay(for: now)
        day.dateValue = start
        time.dateValue = start
        clearButton.isHidden = due == nil
        changed()
        setFrame(frame, display: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(time)
    }

    @objc func changed() { setButton.isEnabled = date > .now }

    @objc func setPressed() {
        // It may have passed while the picker was open.
        guard date > .now else { return changed() }
        finish(date)
    }
    @objc func clearPressed() { finish(nil) }

    private func finish(_ date: Date?) {
        orderOut(nil)
        choose?(date)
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
