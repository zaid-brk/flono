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
    mutating func track(_ range: NSRange, delta: Int, text: NSString) {
        let end = range.upperBound - delta
        marks = marks.compactMap { mark in
            var mark = mark
            if mark.offset >= end { mark.offset += delta }
            else if mark.offset >= range.location { return nil }
            return mark.offset < text.length ? mark : nil
        }
    }
}
