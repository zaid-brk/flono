import Foundation

struct Meeting: Codable, Equatable, Identifiable {
    var id = UUID()
    var date = Date()
    var duration: TimeInterval = 0
    var transcript = ""
    var summary = ""
    var marks = [Mark]()
    struct Mark: Codable, Equatable {
        var offset: Int
        var seconds: TimeInterval
    }

    // NSTextStorage reports the replacement range after the edit, in UTF-16.
    mutating func track(_ range: NSRange, delta: Int, text: NSString, at seconds: TimeInterval?) {
        let end = range.upperBound - delta
        marks = marks.compactMap { mark in
            var mark = mark
            if mark.offset >= end { mark.offset += delta }
            else if mark.offset >= range.location { return nil }
            return mark.offset < text.length ? mark : nil
        }
        guard let seconds, range.length > 0, range.upperBound <= text.length else { return }
        var pos = range.location
        while pos < range.upperBound {
            let line = text.lineRange(for: NSRange(location: pos, length: 0))
            guard line.upperBound > pos else { break }
            if !marks.contains(where: { NSLocationInRange($0.offset, line) }),
               !text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                marks.append(Mark(offset: pos, seconds: seconds))
            }
            pos = line.upperBound
        }
    }
}

extension Note {
    var meetingText: String { meetings.map { $0.transcript + "\n" + $0.summary }.joined(separator: "\n") }
}
