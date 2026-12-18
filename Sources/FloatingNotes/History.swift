import Foundation

extension Date {
    private static let label: DateFormatter = {
        let format = DateFormatter()
        format.dateStyle = .medium
        format.timeStyle = .short
        format.doesRelativeDateFormatting = true
        return format
    }()

    /// Such as "Yesterday at 14:05".
    var menuLabel: String { Self.label.string(from: self) }
}

extension Note {
    /// The first line this version has and the other lacks, or else its last one, where it stops short.
    func line(changedFrom other: Note) -> String? {
        let lines = { (note: Note) in
            ([note.title] + note.text.components(separatedBy: .newlines))
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let mine = lines(self), theirs = Set(lines(other))
        return mine.first { !theirs.contains($0) } ?? mine.last
    }
}
