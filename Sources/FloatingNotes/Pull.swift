import Foundation

/// A fact copied word for word from a note or one of its images.
struct Fact: Equatable {
    let value: String
    /// The line it stands in.
    let line: String
    let note: Int
    let inImage: Bool
}

/// The text Pull reads: a note's title, its text, and the words in its images.
struct Page {
    let title: String
    let text: String
    let image: String
}

/// Answers a few typed words with facts from the notes, best first. Nothing unless every word is accounted for.
func pull(_ query: String, from pages: [Page]) -> [Fact] {
    let asked = Asked(query)
    guard !asked.terms.isEmpty else { return [] }
    let known = Set(pages.flatMap { split($0.title + " " + $0.text + " " + $0.image) })
    var found = [(fact: Fact, score: Double)]()
    for (index, page) in pages.enumerated() {
        let title = split(page.title), everything = title + split(page.text) + split(page.image)
        let anywhere = asked.terms.map { strength($0, in: everything, known) }
        guard !anywhere.contains(0) else { continue }
        let inTitle = asked.terms.map { strength($0, in: title, known) }
        for (body, inImage) in [(page.text, false), (page.image, true)] {
            for line in body.components(separatedBy: .newlines) where !line.isEmpty {
                let inLine = asked.terms.map { strength($0, in: split(line), known) }
                for clause in clauses(of: line) {
                    let inClause = asked.terms.map { strength($0, in: split(clause), known) }
                    guard let (value, isNext) = answer(in: clause, of: line, asked, inClause, known) else { continue }
                    // "Passport number" must not be answered with another number in a note about a passport.
                    guard asked.shape != nil || inLine.contains(where: { $0 > 0 }) else { continue }
                    var score = isNext ? 1.0 : 0
                    // In "car insurance policy" the last word says most about the answer.
                    for i in asked.terms.indices {
                        score += max(inClause[i] * (3 + 0.5 * Double(i)), inLine[i] * 2, inTitle[i] * 1.5, anywhere[i])
                    }
                    found.append((Fact(value: value, line: line, note: index, inImage: inImage), score))
                }
            }
        }
    }
    // Equal scores keep the order of the notes.
    let ranked = found.enumerated().sorted { ($0.element.score, -$0.offset) > ($1.element.score, -$1.offset) }.map(\.element.fact)
    var seen = Set<String>()
    return ranked.filter { seen.insert("\($0.note) \($0.value)").inserted }
}

/// What a query asks for: words to look for, and the shape the answer has if a word gives it away.
private struct Asked {
    var terms = [String]()
    var shape: Shape?

    init(_ query: String) {
        for word in split(query) where !Self.filler.contains(word) {
            if let shape = Self.shapes[word] { self.shape = shape } else { terms.append(word) }
        }
        // "Birthday" both has to be in the note and is a date.
        if shape == nil, terms.contains(where: { ["birthday", "deadline", "due"].contains($0) }) { shape = .date }
    }

    private static let filler: Set = ["the", "a", "an", "my", "of", "for", "is", "are", "was", "does", "do", "did", "what", "whats",
                                      "which", "s", "on", "in", "at", "to", "number", "no", "and", "how", "much", "many"]
    private static let shapes: [String: Shape] = [
        "email": .email, "mail": .email, "phone": .phone, "telephone": .phone, "mobile": .phone, "address": .address, "where": .address,
        "when": .date, "date": .date, "day": .date, "time": .time, "url": .link, "link": .link, "website": .link,
        "temperature": .temperature,
    ]
}

private enum Shape {
    case email, phone, address, date, time, link, temperature

    var pattern: String {
        let clock = #"\d{1,2}(?::\d{2})?\s?[ap]m\b|\d{1,2}:\d{2}"#
        let months = #"(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s\d{1,2}(?:st|nd|rd|th)?\b(?:,?\s\d{4})?"#
        let days = #"(?:mon|tues|wednes|thurs|fri|satur|sun)day"#
        return switch self {
        case .email: #"[\w.+-]+@[\w-]+(?:\.[\w-]+)+"#
        case .phone: #"\+?\(?\d{2,4}\)?[\s.-]\d{3}[\s.-]\d{3,4}\b"#
        case .address: #"\d+[a-z]?\s(?:[\w']+\s){1,3}(?:street|st|road|rd|avenue|ave|lane|ln|drive|dr|boulevard|blvd|way|court|square|place)\b(?:,\s[a-z]+)?"#
        case .date: "(?:\(days)\\s)?(?:\(months)|\\d{4}-\\d{2}-\\d{2}|\\d{1,2}/\\d{1,2}(?:/\\d{2,4})?)(?:\\s(?:\(clock)))?|\(days)(?:\\s(?:\(clock)))?|\(clock)"
        case .time: "(?:\(days)\\s)?(?:\(clock))"
        case .link: #"https?://\S+|www\.\S+"#
        case .temperature: #"-?\d+\s?°?[cf]\b"#
        }
    }

    func first(in text: String) -> String? {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]).map { String(text[$0]) }
    }
}

/// Words that name the same thing on forms, tickets and labels.
private let alike: [Set<String>] = [
    ["password", "pw", "pass", "passcode", "passphrase"], ["wifi", "wlan", "network", "ssid"], ["code", "combo", "combination", "pin"],
    ["confirmation", "booking", "reservation", "reference"], ["flight", "boarding", "airline"], ["plate", "license", "licence", "registration"],
    ["ein", "tax", "taxes"], ["id", "member", "membership", "ein"], ["doctor", "dr"], ["deadline", "due"], ["color", "colour", "paint"],
    ["total", "price", "cost"], ["car", "vehicle"], ["end", "ends", "expires", "until"], ["apartment", "flat"],
]

private func split(_ text: String) -> [String] {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        .replacingOccurrences(of: "['\u{2019}]s\\b|['\u{2019}]", with: "", options: .regularExpression)
        .replacingOccurrences(of: "wi-fi", with: "wifi")
        .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
}

/// How well a term is met by the best of some words: 1 for the word itself, less for an ending, a synonym or a typo.
private func strength(_ term: String, in words: [String], _ known: Set<String>) -> Double {
    words.reduce(0) { max($0, strength(term, word: $1, known)) }
}

private func strength(_ term: String, word: String, _ known: Set<String>) -> Double {
    if term == word { return 1 }
    if stem(term) == stem(word) { return 0.95 }
    if alike.contains(where: { $0.contains(term) && $0.contains(word) }) { return 0.8 }
    if term.count >= 3, word.hasPrefix(term) { return 0.7 }
    // A typo, unless the word as typed is in the notes.
    if term.count >= 5, !known.contains(term), term.first == word.first, isOneEdit(term, word) { return 0.6 }
    return 0
}

private func stem(_ word: String) -> String {
    for ending in ["als", "al", "ing", "es", "ed", "s", "e"] where word.count - ending.count >= 3 && word.hasSuffix(ending) {
        return String(word.dropLast(ending.count))
    }
    return word
}

private func isOneEdit(_ a: String, _ b: String) -> Bool {
    let a = Array(a), b = Array(b)
    guard abs(a.count - b.count) <= 1 else { return false }
    let start = zip(a, b).prefix { $0 == $1 }.count
    let end = zip(a.dropFirst(start).reversed(), b.dropFirst(start).reversed()).prefix { $0 == $1 }.count
    return max(a.count, b.count) - start - end <= 1
}

/// The parts of a line that each say one thing. An address keeps its comma.
private func clauses(of line: String) -> [String] {
    var line = line
    if let address = Shape.address.first(in: line) {
        line = line.replacingOccurrences(of: address, with: address.replacingOccurrences(of: ", ", with: ",\u{1}"))
    }
    return line.replacingOccurrences(of: #",\s|;\s|\s/\s|\.\s"#, with: "\n", options: .regularExpression)
        .components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\u{1}", with: " ") }.filter { !$0.isEmpty }
}

/// The value a clause gives, and whether it directly follows a word that was asked for.
private func answer(in clause: String, of line: String, _ asked: Asked, _ inClause: [Double], _ known: Set<String>) -> (String, Bool)? {
    if let shape = asked.shape { return shape.first(in: clause).map { ($0, inClause.contains { $0 > 0 }) } }
    let words = clause.split(separator: " ").map(String.init)
    let isAsked = { (word: String) in asked.terms.contains { strength($0, in: split(word), known) > 0 } }
    guard let last = words.lastIndex(where: isAsked) else {
        // "Guest wifi name / password" leaves the second part without a label.
        guard asked.terms.contains(where: { strength($0, word: "password", known) >= 0.8 }), line.hasSuffix(" / " + clause),
              strength("wifi", in: split(line), known) > 0, words.count == 1 else { return nil }
        return (clause, false)
    }
    let skipped: Set = ["is", "number", "no", "code", "id", "address", "until", "on", "at", "the", "was"]
    var rest = words[(last + 1)...].drop { split($0).allSatisfy(skipped.contains) }
    // "Thursday spin class" has its answer in front.
    guard !rest.isEmpty else { return nil }
    let hasDigit = { (word: String) in word.contains(where: \.isNumber) }
    if let first = rest.firstIndex(where: hasDigit) {
        guard first - rest.startIndex <= 3 else { return nil }
        var end = first + 1
        while end < rest.endIndex, hasDigit(rest[end]) || units.contains(rest[end].lowercased()) { end += 1 }
        rest = rest[..<end]
    } else if rest.count > 5 { return nil }
    let value = rest.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " :,;."))
    return value.isEmpty || !clause.contains(value) ? nil : (value, true)
}

private let units: Set = ["psi", "cm", "mm", "m", "km", "kg", "g", "ml", "l", "c", "f", "am", "pm", "cups", "eggs", "weeks", "days", "hours", "minutes", "lbs", "oz"]
