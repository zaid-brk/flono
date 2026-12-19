import Foundation

/// The text Pull reads: a note's title, its text, and the words in its images.
struct Page: Equatable {
    let title: String
    let text: String
    let images: [String]
}

/// A line that may answer a question, with the part of it that looks like the answer. Both are copied word for word.
struct Fact: Equatable {
    let value: String
    let line: String
    let note: Int
    /// Which of the note's images it is in, if it is not in the text.
    let image: Int?
    /// Every word asked for stands close to the value. Otherwise this is only one of the closest lines.
    let isAnswer: Bool
    /// It may replace an answer that was noted before, which is then no longer certain.
    var isNews = false
}

/// Reads each note once and remembers its parts, so that typing does not wait for all of them every time.
/// Only for the main thread.
final class Reader {
    private var kept = Kept()
    private var isPreparing = false
    private var images = [UUID: String]()

    /// The words in an image never change, so each is fetched once.
    func page(_ note: Note, _ read: (UUID) -> String?) -> Page {
        Page(title: note.title, text: note.text, images: note.images.map { image in
            if let words = images[image.id] { return words }
            guard let words = read(image.id) else { return "" }
            images[image.id] = words
            return words
        })
    }

    /// Reads many new notes in the background, and forgets those that are gone. Until it is done there are no answers.
    func prepare(_ notes: [(id: UUID, page: Page)], done: @escaping () -> Void) {
        guard !isPreparing else { return }
        let ids = Set(notes.map(\.id))
        kept.pages = kept.pages.filter { ids.contains($0.key) }
        guard notes.lazy.filter({ self.kept.pages[$0.id]?.page != $0.page }).prefix(100).count == 100 else { return }
        isPreparing = true
        var copy = kept
        DispatchQueue.global(qos: .userInitiated).async {
            _ = copy.parts(of: notes)
            DispatchQueue.main.async { [copy] in
                self.kept = copy
                self.isPreparing = false
                done()
            }
        }
    }

    /// The lines that fit a few typed words, best first.
    func pull(_ query: String, from notes: [(id: UUID, page: Page)], limit: Int = 3) -> [Fact] {
        let asked = Asked(query)
        guard !asked.terms.isEmpty, !isPreparing else { return [] }
        let parts = kept.parts(of: notes)
        return rank(asked, parts, kept.vocabulary, limit)
    }
}

private struct Kept {
    var pages = [UUID: (page: Page, parts: Parts)]()
    private(set) var vocabulary = Vocabulary()

    mutating func parts(of notes: [(id: UUID, page: Page)]) -> [Parts] {
        notes.map { id, page in
            if let kept = pages[id], kept.page == page { return kept.parts }
            let parts = Parts(page, &vocabulary)
            pages[id] = (page, parts)
            return parts
        }
    }
}

/// Every word of the notes once, so that a typed word is compared with each of them only once.
private struct Vocabulary {
    private(set) var words = [String]()
    private var numbers = [String: Int]()

    mutating func number(_ word: String) -> Int {
        if let number = numbers[word] { return number }
        numbers[word] = words.count
        words.append(word)
        return words.count - 1
    }

    func known(_ word: String) -> Int? { numbers[word] }

    func strengths(_ term: String) -> [Double] {
        let isKnown = numbers[term] != nil
        return words.map { strength(term, word: $0, isKnown: isKnown) }
    }
}

private func rank(_ asked: Asked, _ notes: [Parts], _ vocabulary: Vocabulary, _ limit: Int) -> [Fact] {
    let tables = asked.terms.map(vocabulary.strengths), codes = vocabulary.strengths("code")
    func meets(_ term: Int, _ words: [Int]) -> Double { words.reduce(0) { max($0, tables[term][$1]) } }
    func isSaid(_ term: Int, _ words: [Int]) -> Bool { words.contains { tables[term][$0] > 0 } }
    func isAsked(_ words: [Int]) -> Bool { tables.indices.contains { isSaid($0, words) } }
    // A word found in few notes says more about which note is meant than one found in many.
    let weights = asked.terms.enumerated().map { number, term -> Double in
        let count = notes.filter { isSaid(number, $0.words) }.count
        return log(1 + Double(notes.count) / Double(max(count, 1))) * (Asked.generic.contains(term) ? 0.3 : 1)
    }
    let whole = weights.reduce(0, +)
    let changes = Set(Asked.changes.compactMap(vocabulary.known))
    var found = [(fact: Fact, score: Double, isNews: Bool)]()
    var promising = [(index: Int, anywhere: [Double], score: Double)]()
    for (index, note) in notes.enumerated() {
        let anywhere = tables.indices.map { meets($0, note.words) }
        let score = zip(weights, anywhere).reduce(0) { $0 + $1.0 * $1.1 }
        if score > 0 { promising.append((index, anywhere, score)) }
    }
    // Looking at lines is the slow part, and nobody reads past a few.
    if promising.count > 200 { promising = Array(promising.sorted { ($0.score, -$0.index) > ($1.score, -$1.index) }.prefix(200)).sorted { $0.index < $1.index } }
    for (index, anywhere, _) in promising {
        let note = notes[index]
        let heading = tables.indices.map { meets($0, note.heading) }, title = tables.indices.map { meets($0, note.title) }
        let covered = tables.indices.reduce(0) { $0 + (anywhere[$1] >= 0.6 ? weights[$1] : 0) } / whole
        let isNewNote = note.title.contains(where: changes.contains)
        let inLines = note.lines.map { line in tables.indices.map { meets($0, line.words) } }
        for (number, line) in note.lines.enumerated() {
            // A settings screen has the label on the line above.
            let hasLabel = number > 0 && note.lines[number - 1].image == line.image && note.lines[number - 1].isLabel
            for clause in line.clauses {
                let inClause = tables.indices.map { meets($0, clause.words) }
                var score = 0.0, isNear = true, isSaid = false
                for i in asked.terms.indices {
                    let above = hasLabel ? inLines[number - 1][i] : 0
                    // In "car insurance policy" the last word says most about the answer.
                    let best = max(inClause[i] * (1 + 0.1 * Double(i)), above * 0.95, inLines[number][i] * 0.8, heading[i] * 0.7, anywhere[i] * 0.35)
                    score += weights[i] * best
                    guard !Asked.generic.contains(asked.terms[i]) else { continue }
                    if max(inClause[i], above, inLines[number][i], title[i]) < 0.6 { isNear = false }
                    if max(inClause[i], above, inLines[number][i]) >= 0.6 { isSaid = true }
                }
                guard let value = answer(in: clause, of: line.text, asked, hasLabel: hasLabel && inLines[number - 1].contains { $0 > 0 }, isAsked: isAsked) else { continue }
                // In "sertraline 50mg, refill thru March, rx 8802146" the first number is not what "sertraline refill" asks for.
                let subject = asked.terms.indices.last { !Asked.generic.contains(asked.terms[$0]) && inLines[number][$0] >= 0.6 }
                // A password has its own label beside the one for the network.
                let isOwn = asked.shape?.isDistinct == true || (value.isNext && !secretWords.isDisjoint(with: asked.terms)) || subject.map { max(inClause[$0], hasLabel ? inLines[number - 1][$0] : 0) >= 0.6 } ?? true
                // "Passport number" must not be answered with another number in a note about a passport.
                let fits = asked.shape == nil || value.fits
                // "Office door code" must not be answered with the extension of whoever fixes the door.
                let hasCode = !asked.terms.contains("code") || (line.words + (hasLabel ? note.lines[number - 1].words : [])).contains { codes[$0] > 0 }
                let isAnswer = isNear && fits && hasCode && isOwn && !value.isUnsure && (isSaid || asked.shape?.isDistinct == true)
                score = score / whole + (fits ? 0.25 : 0) + (value.isNext ? 0.1 : 0) + (value.isExact ? 0.1 : 0)
                found.append((Fact(value: value.text, line: line.text, note: index, image: line.image, isAnswer: isAnswer), score,
                              fits && covered >= 0.5 && (isNewNote || clause.words.contains(where: changes.contains))))
            }
        }
    }
    // Equal scores keep the order of the notes, which has the last edited first.
    func rank(_ item: (fact: Fact, score: Double, isNews: Bool)) -> Double { item.score + (item.fact.isAnswer ? 0.05 : 0) }
    let ranked = found.enumerated().sorted { (rank($0.element), -$0.offset) > (rank($1.element), -$1.offset) }.map(\.element)
    var seen = Set<String>()
    var best = ranked.filter { $0.score >= 0.55 && seen.insert("\($0.fact.note) \($0.fact.line)").inserted }
    // "The combo is now 28-5-19" goes before an old combo. If it misses a word that was asked for, nothing is certain.
    let values = Set(best.filter { $0.fact.isAnswer && !$0.isNews }.map(\.fact.value))
    if let news = best.first(where: { $0.isNews && $0.fact.isAnswer }) ?? best.first(where: \.isNews), !values.isEmpty, !values.contains(news.fact.value) {
        if !news.fact.isAnswer {
            best = best.map { item in
                let fact = item.fact
                return (Fact(value: fact.value, line: fact.line, note: fact.note, image: fact.image, isAnswer: false), item.score, item.isNews)
            }
        }
        best.removeAll { $0.fact == news.fact }
        let first = Fact(value: news.fact.value, line: news.fact.line, note: news.fact.note, image: news.fact.image, isAnswer: news.fact.isAnswer, isNews: true)
        best.insert((first, news.score, true), at: 0)
    }
    let shown = best.prefix(limit).map(\.fact)
    return shown.filter(\.isAnswer) + shown.filter { !$0.isAnswer }
}

// MARK: Reading notes

private struct Parts {
    struct Clause { let text: String, words: [Int], pieces: [(text: String, words: [Int])] }
    struct Line {
        let text: String, words: [Int], clauses: [Clause], image: Int?
        var isLabel: Bool { words.count <= 2 && !text.contains(where: \.isNumber) }
    }
    let title: [Int], heading: [Int], lines: [Line], words: [Int]

    init(_ page: Page, _ vocabulary: inout Vocabulary) {
        func numbers(_ text: String) -> [Int] { split(text).map { vocabulary.number($0) } }
        func read(_ text: String, _ image: Int?) -> [Line] {
            text.components(separatedBy: .newlines).filter { !$0.allSatisfy(\.isWhitespace) }.map { line in
                let parts = clauses(of: line).map { clause in
                    let pieces = clause.split(separator: " ").map { (text: String($0), words: numbers(String($0))) }
                    return Clause(text: clause, words: pieces.flatMap(\.words), pieces: pieces)
                }
                return Line(text: line, words: parts.flatMap(\.words), clauses: parts, image: image)
            }
        }
        let text = read(page.text, nil), images = page.images.enumerated().flatMap { read($1, $0) }
        title = numbers(page.title)
        lines = text + images
        // A note without a title says what it is about at the start. That helps it rank, but a long note can go on about anything.
        heading = title + (title.isEmpty ? Array((text.first ?? images.first)?.words.prefix(5) ?? []) : []) + (images.first?.words ?? [])
        words = Array(Set(title + lines.flatMap(\.words)))
    }
}

/// The parts of a line that each say one thing. An address keeps its comma, and "No. 5" its full stop.
private func clauses(of line: String) -> [String] {
    var line = line
    if line.contains(". ") { line = line.replacingOccurrences(of: #"\b(no|dr|mr|mrs|ms|st|ext|prof|approx)\.\s"#, with: "$1.\u{1}", options: [.regularExpression, .caseInsensitive]) }
    if line.contains(", "), line.contains(where: \.isNumber), let address = Shape.address.first(in: line) {
        line = line.replacingOccurrences(of: address, with: address.replacingOccurrences(of: ", ", with: ",\u{1}"))
    }
    return line.replacingOccurrences(of: #",\s|;\s|\s/\s|[.!?]+\s|\s-\s|\s\("#, with: "\n", options: .regularExpression)
        .components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\u{1}", with: " ") }.filter { !$0.isEmpty }
}

private func split(_ text: String) -> [String] {
    var text = text.utf8.allSatisfy { $0 < 128 } ? text.lowercased() : text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    if text.contains("'") || text.contains("\u{2019}") {
        text = text.replacingOccurrences(of: "['\u{2019}]s\\b|['\u{2019}]", with: "", options: .regularExpression)
    }
    if text.contains("wi-fi") { text = text.replacingOccurrences(of: "wi-fi", with: "wifi") }
    // 50mg is also mg.
    if text.contains(where: \.isNumber) {
        text = text.replacingOccurrences(of: #"\b(\d+)(mg|psi|cm|kg|ml|lbs)\b"#, with: "$1 $2", options: .regularExpression)
    }
    return text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
}

// MARK: Reading the question

private struct Asked {
    var terms = [String]()
    var shape: Shape?

    init(_ query: String) {
        var isFixed = false
        for word in split(query) where !Self.filler.contains(word) {
            if let new = Self.shapes[word] {
                // "Dentist phone number" asks for a phone, not for any number.
                if new != .code || !isFixed { shape = new }
                if Self.only.contains(word) { isFixed = true; continue }
            }
            terms.append(word)
        }
        // A network's name and password share a line, which may say only "wifi".
        if terms.contains(where: { ["wifi", "wlan"].contains($0) }) { terms.removeAll { secretWords.contains($0) && !["wifi", "wlan"].contains($0) } }
        if query.range(of: "how much", options: .caseInsensitive) != nil { shape = .money }
    }

    /// Said so often that they hardly tell one note from another.
    /// A line with one of these replaces what was noted before.
    static let changes: Set = ["now", "changed", "new", "moved", "updated", "update", "instead", "starting"]
    static let generic: Set = ["number", "code", "id", "no", "ref", "reference"]
    private static let filler: Set = ["the", "a", "an", "my", "our", "of", "for", "is", "are", "was", "does", "do", "did", "what", "whats", "which",
                                      "s", "on", "in", "at", "to", "and", "how", "much", "many", "we", "i", "it", "there", "with", "from", "be",
                                      "doing", "have", "has", "will", "that", "this", "me", "again"]
    /// These say only what the answer looks like, and need not be in the note.
    private static let only: Set = ["email", "mail", "phone", "telephone", "mobile", "cell", "address", "adress", "where", "when", "date", "day", "time",
                                    "url", "link", "website", "temperature", "temp", "who", "cost", "price", "ip"]
    private static let shapes: [String: Shape] = {
        let groups: [(Shape, String)] = [
            (.email, "email mail"), (.phone, "phone telephone mobile cell"), (.address, "address adress where"),
            (.date, "when date day exam midterm birthday bday deadline due appt appointment expires expiry"), (.time, "time"), (.link, "url link website"),
            (.temperature, "temperature temp"), (.name, "who"), (.ip, "ip"),
            (.money, "cost price quote rent fee budget balance deposit total refund salary"),
            (.code, "number extension code id no ref reference pin combo combination password pasword passwrd pw passcode wifi wlan confirmation booking serial policy vin ein "
                + "plate tracking order membership member routing ticket microchip chip alarm account acct locker licence license"),
        ]
        return Dictionary(uniqueKeysWithValues: groups.flatMap { shape, words in words.split(separator: " ").map { (String($0), shape) } })
    }()
}

private enum Shape: CaseIterable {
    case email, phone, address, date, time, link, temperature, ip, money, name, code

    /// Looks like nothing else, so the note's title is enough to say what it belongs to.
    var isDistinct: Bool { [.email, .phone, .address, .date, .link, .temperature, .ip].contains(self) }

    private static let clock = #"(?:\d{1,2}(?::\d{2})?\s?[ap]m\b|\d{1,2}:\d{2}(?::\d{2})?)"#
    private static let month = #"(?:jan|feb|mar|apr|may|june?|july?|aug|sept?|oct|nov|dec)(?:[a-z]{2,})?\.?"#
    private static let weekday = #"(?:mon|tues?|wed|wednes|thurs?|fri|sat|satur|sun)(?:days?)?"#

    var patterns: [String] {
        let (clock, month, weekday) = (Self.clock, Self.month, Self.weekday)
        let after = "(?:,?\\s(?:at\\s)?\(clock))?"
        return switch self {
        case .email: [#"[\w.+-]+@[\w-]+(?:\.[\w-]+)+"#]
        case .phone: [#"(?:\+\d{1,3}\s?)?\(?\d{2,4}\)?[\s.-]\d{3}[\s.-]\d{3,4}\b"#, #"\b\d{3}[.-]\d{4}\b"#]
        case .address: [#"\d+[a-z]?\s(?:[\w']+\s){1,3}(?:street|st|road|rd|avenue|ave|lane|ln|drive|dr|boulevard|blvd|way|court|ct|square|sq|place|pl|terrace|close|row)\b(?:,\s(?-i:[A-Z][a-z]+))?"#,
                        #"(?:rua|rue|via|calle|avenida|avenue|plaza|piazza)\s(?:[\w']+\s){1,4}\d+"#, #"[\w]+(?:strasse|stra\u00dfe|weg|straat)\s\d+"#]
        case .date: ["(?:\\b\(weekday),?\\s)?\\b(?:\(month)\\s\\d{1,2}(?:st|nd|rd|th)?\\b(?:,?\\s\\d{4})?|\\d{1,2}(?:st|nd|rd|th)?\\s\(month)\\b(?:\\s\\d{4})?|\\d{4}-\\d{2}-\\d{2}|\\d{1,2}/\\d{1,2}(?:/\\d{2,4})?)\(after)",
                     "\\b\(month)\\s\\d{4}\\b", "\\b\(weekday)\\b\(after)", #"\b\d{1,2}(?:st|nd|rd|th)\b"#, clock]
        case .time: ["(?:\\b\(weekday)\\s)?\(clock)"]
        case .link: [#"https?://\S+|www\.\S+"#, #"\b[\w-]+(?:\.[\w-]+)*\.(?:com|org|net|io|app|dev|example)\b\S*"#]
        case .temperature: [#"-?\d+\s?°?\s?[cf]\b"#, #"\d+\s?(?:°|degrees)"#]
        case .ip: [#"\b\d{1,3}(?:\.\d{1,3}){3}\b"#]
        case .money: [#"[$€£]\s?\d[\d,]*(?:\.\d{2})?k?"#, #"\b\d[\d,]*\.\d{2}\b"#, #"\b\d{1,3}(?:,\d{3})+\b"#, #"\b\d{2,5}\b"#]
        case .name: [#"(?-i:(?:(?:Dr|Mr|Ms|Mrs|Prof)\.?\s)?[A-Z][a-z]+(?:\s[A-Z][a-z]+)?)"#]
        case .code: []
        }
    }

    private static let compiled = Dictionary(uniqueKeysWithValues: allCases.map { shape in
        (shape, shape.patterns.map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) })
    })

    func first(in text: String) -> String? { all(in: text).first?.value }

    /// Matches of the most exact pattern that has any.
    func all(in text: String) -> [(value: String, range: NSRange)] {
        for pattern in Self.compiled[self] ?? [] {
            let hits = pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
            if !hits.isEmpty { return hits.map { ((text as NSString).substring(with: $0.range), $0.range) } }
        }
        return []
    }
}

// MARK: Matching words

/// Words that name the same thing in notes and questions.
private let alike: [String: Set<Int>] = [
    "password pasword pw pass passcode passphrase", "wifi wlan network ssid wireless router", "code combo combination pin",
    "confirmation conf booking booked reservation reference ref", "flight fly boarding airline", "plate license licence registration",
    "ein tax taxes", "id member membership", "doctor dr", "deadline due", "due expires expiry", "color colour paint",
    "price cost quote quoted fee charges charge total", "car vehicle auto", "end ends expires until", "apartment flat apt", "number no num",
    "birthday bday born", "appointment appt booked visit", "interest rate apy", "server box", "production prod", "mum mom mums moms mother",
    "dose dosage mg", "pressure psi", "temperature temp oven", "account acct", "launch release ship", "arrive arrives arrival delivery lands",
    "leave leaves departs departure depart", "job work office", "holiday vacation trip", "mobile cell phone", "school class", "owe owes",
    "allergy allergies allergic", "picture photo", "buy bought", "size fits", "room rm", "floor fl", "spot space", "level lvl", "approx about", "extension ext", "reservation res",
].enumerated().reduce(into: [:]) { groups, next in
    for word in next.element.split(separator: " ") { groups[String(word), default: []].insert(next.offset) }
}

/// How well a word meets a term: 1 for the word itself, less for another form, a synonym, a part or a typo.
private func strength(_ term: String, word: String, isKnown: Bool) -> Double {
    if term == word { return 1 }
    if stem(term) == stem(word) { return 0.95 }
    if let groups = alike[term], let others = alike[word], !groups.isDisjoint(with: others) { return 0.85 }
    let shared = zip(term, word).prefix { $0 == $1 }.count
    if shared >= 5, Double(shared) >= 0.7 * Double(max(term.count, word.count)) { return 0.8 }
    if term.count >= 3, word.hasPrefix(term) { return 0.7 }
    if term.count >= 4, word.hasSuffix(term) { return 0.65 }
    if word.count >= 5, term.hasSuffix(word) { return 0.65 }
    // A typo, unless the word as typed is in the notes.
    if term.count >= 5, !isKnown, term.first == word.first, isOneEdit(term, word) { return 0.65 }
    return 0
}

private func stem(_ word: String) -> String {
    for ending in ["als", "al", "ing", "es", "ed", "s", "e"] where word.count - ending.count >= (ending == "s" ? 2 : 3) && word.hasSuffix(ending) {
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

// MARK: Finding the value

private struct Value {
    let text: String
    var fits = false
    /// It directly follows a word that was asked for.
    var isNext = false
    /// It has a currency sign, or the like.
    var isExact = false
    /// It may well be the wrong part of the line.
    var isUnsure = false
}

private let trimmed = CharacterSet(charactersIn: " :,;.()=")
private let units: Set = ["psi", "cm", "mm", "m", "km", "kg", "g", "mg", "ml", "l", "c", "f", "am", "pm", "cups", "eggs", "weeks", "days", "hours",
                          "minutes", "lbs", "oz", "apy", "gb", "tb"]
private let secretWords: Set = ["password", "pasword", "pw", "pass", "passcode", "passphrase", "wifi", "wlan"]

private func answer(in part: Parts.Clause, of line: String, _ asked: Asked, hasLabel: Bool, isAsked: ([Int]) -> Bool) -> Value? {
    let clause = part.text, words = part.pieces.map(\.text)
    let last = part.pieces.lastIndex { isAsked($0.words) }
    if !secretWords.isDisjoint(with: asked.terms) {
        return secret(words, clause, line, hasLabel: hasLabel)
    }
    if let shape = asked.shape, shape != .code {
        let hits = shape.all(in: clause)
        guard !hits.isEmpty else { return fallback(clause) }
        // The first one after the last word asked for, or else the nearest before it.
        let start = last.map { (words[...$0].joined(separator: " ") as NSString).length } ?? 0
        let hit = hits.first { $0.range.location >= start } ?? hits.last!
        let value = hit.value.trimmingCharacters(in: trimmed)
        return Value(text: value, fits: true, isNext: last != nil && hit.range.location >= start,
                     isExact: shape == .money && value.contains { "$€£.,".contains($0) })
    }
    let isCode = { (word: String) in word.contains(where: \.isNumber) }
    if let last {
        // The unit itself was asked for, as in 34 psi for a pressure.
        if isCode(words[last]), units.contains(where: { words[last].lowercased().hasSuffix($0) }) {
            return Value(text: words[last].trimmingCharacters(in: trimmed), fits: true, isNext: true)
        }
        if last > 0, units.contains(words[last].lowercased().trimmingCharacters(in: trimmed)), isCode(words[last - 1]) {
            return Value(text: run(from: last - 1, in: words, after: -1, whole: false), fits: true, isNext: true)
        }
        let rest = words[(last + 1)...].drop { split($0).allSatisfy { labels.contains($0) } }
        if let first = rest.firstIndex(where: isCode), asked.shape == .code || first - rest.startIndex <= 3 {
            let value = run(from: first, in: words, after: asked.shape == .code ? last : rest.startIndex - 1, whole: asked.shape == nil)
            // "Midterm 2 moved to Nov 19" does not say that the midterm is 2.
            let next = (first + 1..<words.count).first { !isCode(words[$0]) && !units.contains(words[$0].lowercased().trimmingCharacters(in: trimmed)) }
            return Value(text: value, fits: true, isNext: first == rest.startIndex,
                         isUnsure: asked.shape == nil && next.map { words[$0].first?.isLowercase == true } ?? false)
        }
        if asked.shape == .code, let first = words[..<last].lastIndex(where: isCode) {
            return Value(text: run(from: first, in: words, after: -1, whole: false), fits: true)
        }
        if asked.shape == nil, !rest.isEmpty, rest.count <= 6 {
            // "Teacher: Ms Abernathy" says what it is. "Ask Omar about the lease" only goes on.
            let isLabel = words[last].hasSuffix(":") || words[last].hasSuffix("=") || ["is", "=", ":"].contains(words[last + 1].lowercased())
            return Value(text: rest.joined(separator: " ").trimmingCharacters(in: trimmed), fits: true, isNext: true,
                         isUnsure: !isLabel || line.contains(where: \.isNumber))
        }
        // "50mg sertraline" has its value in front.
        if asked.shape == nil, let first = words[..<last].lastIndex(where: isCode) {
            return Value(text: run(from: first, in: words, after: -1, whole: false), fits: true)
        }
    } else if let first = words.firstIndex(where: isCode), asked.shape == .code || hasLabel {
        return Value(text: run(from: first, in: words, after: -1, whole: false), fits: true, isNext: hasLabel)
    }
    return fallback(clause)
}

private func fallback(_ clause: String) -> Value { Value(text: clause.trimmingCharacters(in: trimmed)) }

private let labels: Set = ["is", "was", "number", "no", "code", "id", "address", "until", "on", "at", "the", "combo", "combination", "to", "of", "acct", "conf", "tracking", "serial", "policy",
                           "booking", "confirmation", "reference", "ref", "pin", "for", "my", "has", "are"]

/// Digits that belong together, with a unit after them and capitals such as KLM or RX before them.
private func run(from first: Int, in words: [String], after: Int, whole: Bool) -> String {
    var start = first, end = first + 1
    let hasDigit = { (word: String) in word.contains(where: \.isNumber) }
    while end < words.count, hasDigit(words[end]) || units.contains(words[end].lowercased().trimmingCharacters(in: trimmed)) { end += 1 }
    while start - 1 > after, whole || (words[start - 1].count <= 5 && words[start - 1].allSatisfy(\.isUppercase)) { start -= 1 }
    return words[start..<end].joined(separator: " ").trimmingCharacters(in: trimmed)
}

/// A password stands after its label, or second in "name / password".
private func secret(_ words: [String], _ clause: String, _ line: String, hasLabel: Bool) -> Value {
    let isLabel = { (word: String) in !secretWords.isDisjoint(with: split(word)) }
    let isSecret = { (word: String) in word.count >= 4 && (word.contains(where: \.isNumber) || word.dropLast().contains { "-._!@#$%*".contains($0) }) }
    if let label = words.lastIndex(where: isLabel) {
        let rest = words[(label + 1)...].drop { ["is", "=", ":", "there", "-"].contains($0.lowercased()) }
        let isNamed = !secretWords.subtracting(["wifi", "wlan"]).isDisjoint(with: split(words[label]))
        if let value = rest.first(where: isSecret) ?? (isNamed && rest.count == 1 ? rest.first : nil) {
            let text = value.trimmingCharacters(in: CharacterSet(charactersIn: ",;=:()"))
            return Value(text: text, fits: isNamed || !line.contains(" / "), isNext: isNamed)
        }
    }
    if words.count == 1, isSecret(words[0]), hasLabel || line.hasSuffix(" / " + clause) { return Value(text: clause, fits: true, isNext: true) }
    return fallback(clause)
}
