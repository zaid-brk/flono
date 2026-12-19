import Foundation

/// A clock time without a time zone, kept as if it were in UTC. Days there are always 24 hours long, so counting
/// rounds cannot go wrong when the clocks change, and 9:00 stays 9:00 in every time zone.
enum Clock {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    static func reading(at moment: Date, in zone: TimeZone = .current) -> Date {
        moment.addingTimeInterval(Double(zone.secondsFromGMT(for: moment)))
    }

    /// When the clock shows this. A time skipped in spring comes an hour later, and one that comes twice in
    /// autumn counts the first time.
    static func moment(of reading: Date, in zone: TimeZone = .current) -> Date {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        return local.date(from: calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reading))!
    }
}

/// How often a reminder comes back, and how far it has come. All dates here are clock readings.
struct Repeat: Codable, Equatable {
    enum Unit: String, Codable, CaseIterable { case day, week, month }

    var unit: Unit
    var every = 1
    /// For weeks, numbered as in Calendar. Without any, the weekday of the start. For months, a later day than the
    /// start has, such as the 31st for a start on February 28.
    var days = [Int]()
    /// Rounds are counted from here, so a monthly one from the 31st returns to the 31st after a short month.
    var start: Date
    /// The round to be done, or the one just done while there is a next.
    var round: Date
    /// Set once the round is done. That is when the boxes open again.
    var next: Date?
    /// Unchecks every item of the note for each round.
    var fresh = false
    /// The last round the items were unchecked for.
    var opened: Date?

    static func weekday(_ reading: Date) -> Int { Clock.calendar.component(.weekday, from: reading) }

    /// The first round later than this.
    func after(_ time: Date) -> Date {
        let every = max(1, every), passed = time.timeIntervalSince(start) / 86400
        switch unit {
        case .day:
            let count = max(0, (passed / Double(every)).rounded(.down) + 1)
            return start.addingTimeInterval(count * Double(every) * 86400)
        case .week:
            let first = Self.weekday(start), known = days.filter { (1...7).contains($0) }, days = known.isEmpty ? [first] : known
            let offset = (first - Calendar.current.firstWeekday + 7) % 7
            var day = max(0, Int(passed.rounded(.down)))
            while true {
                let date = start.addingTimeInterval(Double(day) * 86400)
                if date > time, (offset + day) / 7 % every == 0, days.contains((first - 1 + day) % 7 + 1) { return date }
                day += 1
            }
        case .month:
            var count = max(0, (Clock.calendar.dateComponents([.month], from: start, to: time).month ?? 0) / every - 1)
            while true {
                var date = Clock.calendar.date(byAdding: .month, value: count * every, to: start)!
                if let wanted = days.first {
                    let last = Clock.calendar.range(of: .day, in: .month, for: date)!.count
                    let more = min(wanted, last) - Clock.calendar.component(.day, from: date)
                    date += Double(max(0, more)) * 86400
                }
                if date > time { return date }
                count += 1
            }
        }
    }

    /// Leaves out when, which the date next to it says.
    var label: String {
        let names = Calendar.current.shortWeekdaySymbols
        switch (unit, every) {
        case (.day, ...1): return "daily"
        case (.month, ...1): return "monthly"
        case (.week, ...1):
            if days.sorted() == [2, 3, 4, 5, 6] { return "weekdays" }
            return days.count < 2 ? "weekly" : days.sorted().filter { (1...7).contains($0) }.map { names[$0 - 1] }.joined(separator: ", ")
        default: return "every \(every) \(unit.rawValue)s"
        }
    }

    func sameRhythm(as other: Repeat) -> Bool { unit == other.unit && every == other.every && days == other.days }

    /// Ends this round without checking anything, for a reminder on a whole note.
    mutating func finish(now: Date = .now) {
        (round, next) = (after(max(round, Clock.reading(at: now))), nil)
    }
}

extension Note {
    private static func isBox(_ text: NSString, _ at: Int) -> Bool {
        guard at >= 0, at + 2 <= text.length, text.character(at: at + 1) == 32 else { return false }
        return Unicode.Scalar(text.character(at: at)).map { Mark(rawValue: Character($0))?.isBox == true } ?? false
    }

    func isDone(_ item: UUID) -> Bool {
        let body = text as NSString
        guard let at = format?.items.first(where: { $0.id == item })?.at, Self.isBox(body, at) else { return false }
        return body.substring(with: NSRange(location: at, length: 1)) == String(Mark.done.rawValue)
    }

    /// Brings repeating reminders up to now. A checked item is done for this round and opens again at the next.
    /// Rounds that were missed count as one. Doing this twice changes nothing more, and unchecking an item
    /// before the next round brings the current one back.
    mutating func settle(now: Date = .now, in zone: TimeZone = .current) {
        guard saved, deleted == nil, let old = reminders, old.contains(where: { $0.repeats != nil }) else { return }
        let body = NSMutableString(string: text), own = Set(old.filter { $0.repeats != nil }.compactMap(\.item))
        let clock = Clock.reading(at: now, in: zone)
        var reopened = Set<UUID>()
        func passed(_ reading: Date) -> Bool { Clock.moment(of: reading, in: zone) <= now }
        reminders = old.map { reminder in
            guard var rule = reminder.repeats else { return reminder }
            // An item with its own rounds does not follow those of the note.
            let boxes = (format?.items ?? []).filter {
                reminder.item == nil ? rule.fresh && !own.contains($0.id) : $0.id == reminder.item
            }.filter { Self.isBox(body, $0.at) }
            func isDone(_ box: Format.Item) -> Bool {
                body.substring(with: NSRange(location: box.at, length: 1)) == String(Mark.done.rawValue)
            }
            var done: Bool { !boxes.isEmpty && boxes.allSatisfy(isDone) }
            func open() {
                for box in boxes where isDone(box) {
                    body.replaceCharacters(in: NSRange(location: box.at, length: 1), with: String(Mark.open.rawValue))
                    reopened.insert(box.id)
                }
            }
            // A clock that was wrong for a while may have moved these too far ahead.
            rule.next = rule.next.map { min($0, rule.after(rule.after(clock))) }
            if let next = rule.next {
                if passed(next) {
                    (rule.round, rule.next) = (next, nil)
                    open()
                } else if !done { rule.next = nil }
            }
            if rule.next == nil { rule.round = min(rule.round, rule.after(clock)) }
            if rule.next == nil, reminder.item == nil || !done {
                while case let later = rule.after(rule.round), passed(later) { rule.round = later }
                if reminder.item == nil, passed(rule.round), rule.opened != rule.round {
                    rule.opened = rule.round
                    open()
                }
            }
            // A list can be checked before its first round. That is not yet this round's work.
            if rule.next == nil, done, reminder.item != nil || passed(rule.round) {
                rule.next = rule.after(max(rule.round, clock))
            }
            return Reminder(item: reminder.item, due: Clock.moment(of: rule.next ?? rule.round, in: zone), repeats: rule)
        }
        // Checking an item ended its one-time reminder. A fresh list must not bring back one that has passed.
        reminders?.removeAll { $0.repeats == nil && $0.due <= now && $0.item.map(reopened.contains) == true }
        if text != body as String { text = body as String }
    }
}
