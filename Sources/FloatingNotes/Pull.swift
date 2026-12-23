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
    /// Where the value is in the line, and the line in the text of the note or image.
    let range: NSRange
    let start: Int
    let note: Int
    /// Which of the note's images it is in, if it is not in the text.
    let image: Int?
    /// Every word asked for stands close to the value. Otherwise this is only one of the closest lines.
    var isAnswer: Bool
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
        // About what can be read between two keys.
        var count = 0, size = 0
        for (id, page) in notes where kept.pages[id]?.page != page {
            count += 1
            size += page.text.utf8.count + page.images.reduce(0) { $0 + $1.utf8.count }
            if count >= 100 || size >= 50_000 { break }
        }
        guard count >= 100 || size >= 50_000 else { return }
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
        return rank(asked, parts, &kept.vocabulary, limit)
    }
}

private struct Kept {
    var pages = [UUID: (page: Page, parts: Parts)]()
    var vocabulary = Vocabulary()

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
    /// For the last words asked for. Typing goes on with the last one, and the others stay the same.
    private var compared = [String: [Double]]()

    mutating func number(_ word: String) -> Int {
        if let number = numbers[word] { return number }
        numbers[word] = words.count
        words.append(word)
        compared = [:]
        return words.count - 1
    }

    func known(_ word: String) -> Int? { numbers[word] }

    mutating func strengths(_ term: String) -> [Double] {
        if let known = compared[term] { return known }
        let isKnown = numbers[term] != nil, all = words.map { strength(term, word: $0, isKnown: isKnown) }
        if compared.count >= 20 { compared = [:] }
        compared[term] = all
        return all
    }
}

private func rank(_ asked: Asked, _ notes: [Parts], _ vocabulary: inout Vocabulary, _ limit: Int) -> [Fact] {
    let tables = asked.terms.map { vocabulary.strengths($0) }, codes = vocabulary.strengths("code")
    func meets(_ term: Int, _ words: [Int]) -> Double { words.reduce(0) { max($0, tables[term][$1]) } }
    func isSaid(_ term: Int, _ words: [Int]) -> Bool { words.contains { tables[term][$0] > 0 } }
    func terms(_ words: [Int]) -> Set<Int> { Set(tables.indices.filter { isSaid($0, words) }) }
    // A word found in few notes says more about which note is meant than one found in many.
    let weights = asked.terms.enumerated().map { number, term -> Double in
        let count = notes.filter { isSaid(number, $0.words) }.count
        return log(1 + Double(notes.count) / Double(max(count, 1))) * (Asked.generic.contains(term) ? 0.3 : 1)
    }
    let whole = weights.reduce(0, +)
    let changes = Set(Asked.changes.compactMap(vocabulary.known)), moves = Set(Asked.moves.compactMap(vocabulary.known))
    func known(_ words: Set<String>) -> Set<Int> { Set(words.compactMap(vocabulary.known)) }
    let generic = known(Asked.generic.union(["numbers", "codes"])), references = known(referring), reference = known(["reference"]), plain = known(labels.union(places).union(Asked.shapes.keys))
    let replacing = changes.union(moves).union(known(correcting)), linking = replacing.union(known(joining.union(cues).union(labels).union(["use", "from", "they", "with"])))
    let replaced = known(["was", "from", "wrong", "replaced", "not"]), pointing = known(["now", "new", "to", "is", "instead"]), stamps = known(["updated", "update", "changed", "replaced", "reissued", "starting"])
    func isAsked(_ word: Int) -> Bool { tables.contains { $0[word] > 0 } }
    func isOther(_ word: Int) -> Bool { !isAsked(word) && !plain.contains(word) }
    /// "Booking reference" and "reference numbers" are about references. "Reference letters" is about letters.
    func namesReference(_ words: [Int]) -> Bool {
        words.indices.contains { references.contains(words[$0]) && (!reference.contains(words[$0]) || $0 + 1 == words.count || generic.contains(words[$0 + 1])) }
    }
    /// Whether a short line may not say what the line under it is about.
    func isDoubtful(_ number: Int, _ clause: Parts.Clause, _ value: NSRange, in lines: [Parts.Line]) -> Bool {
        let label = lines[number - 1], line = lines[number]
        // A balance after an empty line may be anyone's.
        if asked.terms.contains(where: { ["balance", "total"].contains($0) }), label.end + 1 < line.start { return true }
        // This total is one of a shopping list.
        if asked.terms.contains("total"), number + 2 < lines.count, lines[(number + 1)...(number + 2)].allSatisfy({ $0.image == line.image && $0.isLabel }) { return true }
        // "Larkspur launch / Pizza order: 88-20417" is about two things, "Garage / Door code: 7730" about one.
        let before = clause.pieces.filter { $0.range.upperBound <= value.location }.flatMap(\.words)
        // "State Farm" is about a farm, or at least named so. "Larkspur launch" is about a launch.
        let name = label.words.last.map(isAsked) == true ? [] : label.words
        if asked.shape == .code, (name + before).filter(isOther).count > 1 { return true }
        // "Number: 4471 for the photo shop"
        let after = clause.pieces.filter { $0.range.location >= value.upperBound }.flatMap(\.words)
        return after.count > 2 && vocabulary.words[after[0]] == "for" && vocabulary.words[after[1]] == "the" && after[2...].filter(isOther).count > 1
    }
    /// The values that a line such as "New one: QQ81PL" gives without saying what they are.
    func corrections(in line: Parts.Line) -> [String] {
        guard line.words.contains(where: replacing.contains) else { return [] }
        let dates = Shape.date.all(in: line.text).map(\.range)
        // "Updated Jan 6" only says when the note was edited. "Changed: Feb 16" gives a new date.
        let isStamp = line.words.allSatisfy { !pointing.contains($0) && (!replacing.contains($0) || stamps.contains($0)) }
            && line.clauses.first?.text.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("changed:") != true
        var values = [String](), isOld = false
        for clause in line.clauses {
            var before: Parts.Piece?
            let sure = values
            for piece in clause.pieces {
                defer { before = piece }
                let at = NSRange(location: clause.start + piece.range.location, length: piece.range.length)
                let bare = piece.text.trimmingCharacters(in: trimmed)
                if dates.contains(where: { NSIntersectionRange($0, at).length > 0 }) {
                    if asked.shape == .date, !isOld, !isStamp { values.append(bare) }
                } else if bare.contains(where: \.isNumber) || (bare.count >= 5 && bare.allSatisfy(\.isUppercase) && before.map { $0.text.hasSuffix(":") || $0.words.contains(where: pointing.contains) && !$0.words.contains(where: changes.contains) } == true) {
                    // "Updated 2026" says when.
                    let isYear = bare.range(of: #"^(?:19|20)\d{2}$"#, options: .regularExpression) != nil && !line.words.contains(where: pointing.contains)
                    if asked.shape != .date, !isOld, !isYear { values.append(bare) }
                } else {
                    // "New seat 12A" is about something else. What comes after the value, as in ", thanks Omar", does not matter.
                    guard piece.words.allSatisfy({ linking.contains($0) || isAsked($0) }) else { return sure }
                    // "Updated, was 11-22-3" and "wrong one: 11-22-3" give the old one again.
                    for word in piece.words { if replaced.contains(word) { isOld = true } else if pointing.contains(word) { isOld = false } }
                }
            }
        }
        return values
    }
    /// Whether one of the next lines replaces the value, and not one that stands closer to it.
    func isReplacedBelow(_ value: String, _ number: Int, in lines: [Parts.Line], _ below: inout Below) -> Bool {
        if below.new.isEmpty { below.new = lines.map(corrections) }
        // Nobody corrects a value from far away, and a log can have thousands of lines.
        guard let last = lines.indices[(number + 1)...].prefix(50).last(where: { !below.new[$0].isEmpty }) else { return false }
        func isMoney(_ text: String) -> Bool { text.contains { "$\u{20AC}\u{A3}".contains($0) } }
        func hasLetter(_ text: String) -> Bool { text.contains(where: \.isLetter) }
        func isClock(_ text: String) -> Bool { text.contains(":") || text.lowercased().hasSuffix("m") }
        let size = value.count, isSum = isMoney(value), isTime = isClock(value), hasColon = value.contains(":"), isMixed = hasLetter(value)
        func isLike(_ other: String) -> Bool {
            abs(other.count - size) <= (hasLetter(other) == isMixed ? 2 : 1) && isMoney(other) == isSum && other.contains(":") == hasColon
        }
        for row in (number + 1)...last {
            let line = lines[row]
            guard line.image == lines[number].image, !line.isLabel || line.words.contains(where: replacing.contains) else { return false }
            if below.new[row].contains(where: { !value.contains($0) && (asked.shape == .date ? isTime || !isClock($0) : isLike($0)) }) { return true }
            // The next change is then about this one.
            let numbers = below.numbers[row] ?? line.clauses.flatMap(\.pieces).map(\.text).filter { $0.contains(where: \.isNumber) }.map { $0.trimmingCharacters(in: trimmed) }
            below.numbers[row] = numbers
            if numbers.contains(where: { isLike($0) && hasLetter($0) == isMixed && !value.contains($0) }) { return false }
        }
        return false
    }
    var found = [(fact: Fact, score: Double, isNews: Bool)]()
    var replacedScore = 0.0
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
        let isNewNote = note.title.contains(where: moves.contains)
        var below = Below()
        let inLines = note.lines.map { line in tables.indices.map { meets($0, line.words) } }
        for (number, line) in note.lines.enumerated() {
            // A settings screen has the label on the line above.
            let hasLabel = number > 0 && note.lines[number - 1].image == line.image && note.lines[number - 1].isLabel
            let isMoved = isNewNote || line.words.contains(where: moves.contains)
            let inClauses = line.clauses.map { clause in tables.indices.map { meets($0, clause.words) } }
            for (part, clause) in line.clauses.enumerated() {
                let inClause = inClauses[part]
                var score = 0.0, isNear = true, isSaid = false, isVouched = false
                for i in asked.terms.indices {
                    let above = hasLabel ? inLines[number - 1][i] : 0
                    // In "car insurance policy" the last word says most about the answer.
                    let best = max(inClause[i] * (1 + 0.1 * Double(i)), above * 0.95, inLines[number][i] * 0.8, heading[i] * 0.7, anywhere[i] * 0.35)
                    score += weights[i] * best
                    guard !Asked.generic.contains(asked.terms[i]) else { continue }
                    if max(inClause[i], above, inLines[number][i], title[i]) < 0.6 { isNear = false }
                    if max(inClause[i], above, inLines[number][i]) >= 0.6 { isSaid = true }
                    if above >= 0.6, max(inClause[i], inLines[number][i], title[i]) < 0.6 {
                        isVouched = true
                        // A carpet is no car, but a doc is often a doctor.
                        if asked.terms[i].count <= 3, above < 0.8, asked.terms[i] != "doc" { isNear = false }
                    }
                }
                let said = clause.pieces.map { terms($0.words) }, (last, isTied) = anchor(clause, said, asked)
                let value = answer(in: clause, of: line.text, asked, hasLabel: hasLabel && inLines[number - 1].contains { $0 > 0 }, said: said, last: last)
                // In "sertraline 50mg, refill thru March, rx 8802146" the first number is not what "sertraline refill" asks for.
                let subject = asked.terms.indices.last { !Asked.generic.contains(asked.terms[$0]) && inLines[number][$0] >= 0.6 }
                // A password has its own label beside the one for the network.
                let isOwn = asked.shape?.isDistinct == true || (value.isNext && !secretWords.isDisjoint(with: asked.terms)) || subject.map { max(inClause[$0], hasLabel ? inLines[number - 1][$0] : 0) >= 0.6 } ?? true
                // "Mom's birthday is June 4, dad's is May 9" has another value for dad.
                let isOthers = asked.terms.indices.contains { term in
                    inClause[term] < 0.6 && !Asked.generic.contains(asked.terms[term]) && !(hasLabel && inLines[number - 1][term] >= 0.6)
                        && line.clauses.indices.contains { $0 > part && inClauses[$0][term] >= 0.6 && line.clauses[$0].text.contains(where: \.isNumber) }
                }
                // "Passport number" must not be answered with another number in a note about a passport.
                let fits = asked.shape == nil || value.fits
                // "Office door code" must not be answered with the extension of whoever fixes the door.
                let hasCode = !asked.terms.contains("code") || (line.words + (hasLabel ? note.lines[number - 1].words : [])).contains { codes[$0] > 0 }
                // "Hotel reference" must not be answered with just any number of the hotel.
                let hasReference = asked.terms.allSatisfy { !["ref", "reference"].contains($0) } || line.words.contains(where: references.contains)
                    || namesReference(note.title) || namesReference(note.heading) || (hasLabel && namesReference(note.lines[number - 1].words))
                var place = NSRange(location: clause.start + value.range.location, length: value.range.length), isUnsure = value.isUnsure, isReplaced = false
                if !value.isWhole {
                    switch replacement(of: place, in: line.text, asked) {
                    case .none: break
                    case .unclear: isUnsure = true
                    case let .value(range): (place, isReplaced, isUnsure) = (range, true, false)
                    }
                }
                let text = (line.text as NSString).substring(with: place)
                var isAnswer = isNear && fits && hasCode && hasReference && isOwn && !isOthers && place.length > 0 && !isUnsure && !isTied && (isSaid || asked.shape?.isDistinct == true)
                if isAnswer, isVouched && isDoubtful(number, clause, value.range, in: note.lines) { isAnswer = false }
                score = score / whole + (fits ? 0.25 : 0) + (value.isNext ? 0.1 : 0) + (value.isExact ? 0.1 : 0) - (isOthers ? 0.15 : 0)
                if isAnswer, isReplacedBelow(text, number, in: note.lines, &below) { (isAnswer, replacedScore) = (false, max(replacedScore, score)) }
                found.append((Fact(value: text, line: line.text, range: place, start: line.start, note: index, image: line.image, isAnswer: isAnswer), score,
                              fits && isSaid && !value.isWhole && covered >= 0.5 && (isMoved || isReplaced || clause.words.contains(where: changes.contains))))
            }
        }
    }
    // Equal scores keep the order of the notes, which has the last edited first.
    func rank(_ item: (fact: Fact, score: Double, isNews: Bool)) -> Double { item.score + (item.fact.isAnswer ? 0.05 : 0) }
    let ranked = found.enumerated().sorted { (rank($0.element), -$0.offset) > (rank($1.element), -$1.offset) }.map(\.element)
    var seen = Set<String>()
    var best = ranked.filter { $0.score >= 0.55 && seen.insert("\($0.fact.note) \($0.fact.image ?? -1) \($0.fact.start)").inserted }
    // "The combo is now 28-5-19" goes before an old combo. If it misses a word that was asked for, nothing is certain,
    // and neither is it when a note edited later says something else.
    let old = best.filter { $0.fact.isAnswer && !$0.isNews }
    // "Replaced the toner June 4" does not say which toner it is now.
    if best.contains(where: \.isNews), let value = old.first?.fact.value, !isDate(value) {
        for i in best.indices where best[i].isNews && isDate(best[i].fact.value) { (best[i].isNews, best[i].fact.isAnswer) = (false, false) }
    }
    if let at = best.firstIndex(where: { $0.isNews && $0.fact.isAnswer }) ?? best.firstIndex(where: \.isNews),
       let first = old.first, !old.contains(where: { $0.fact.value == best[at].fact.value }) {
        var news = best[at]
        for i in best.indices { best[i].fact.isAnswer = false }
        if news.fact.note <= first.fact.note {
            best.remove(at: at)
            news.fact.isNews = true
            best.insert(news, at: 0)
        }
    }
    // An answer that fits much worse than the best one is to something else, also when the best one was replaced.
    // The line that replaces it may fit worse.
    if let top = best.first(where: \.fact.isAnswer)?.score {
        for i in best.indices where best[i].score < (best[i].isNews ? top : max(top, replacedScore)) - 0.12 { best[i].fact.isAnswer = false }
    }
    let shown = best.prefix(limit).map(\.fact)
    return shown.filter(\.isAnswer) + shown.filter { !$0.isAnswer }
}

// MARK: Reading notes

private struct Parts {
    struct Piece { let text: String, range: NSRange, words: [Int] }
    /// A piece of a line. Ranges in it count from its start, and that from the start of the line.
    struct Clause { let text: String, start: Int, words: [Int], pieces: [Piece] }
    struct Line {
        let text: String, start: Int, words: [Int], clauses: [Clause], image: Int?
        var end: Int { start + text.utf16.count }
        /// One thing in a list says nothing about the next.
        var isLabel: Bool { words.count <= 2 && !text.contains(where: \.isNumber) && listMark.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) == nil }
    }
    let title: [Int], heading: [Int], lines: [Line], words: [Int]

    init(_ page: Page, _ vocabulary: inout Vocabulary) {
        func numbers(_ text: String) -> [Int] { split(text).map { vocabulary.number($0) } }
        func read(_ text: String, _ image: Int?) -> [Line] {
            var start = 0
            return text.components(separatedBy: .newlines).compactMap { line in
                defer { start += line.utf16.count + 1 }
                guard !line.allSatisfy(\.isWhitespace) else { return nil }
                let parts = clauses(of: line).map { range in
                    let clause = (line as NSString).substring(with: range)
                    let pieces = clause.split(separator: " ").map { piece in
                        Piece(text: String(piece), range: NSRange(piece.startIndex..<piece.endIndex, in: clause), words: numbers(String(piece)))
                    }
                    return Clause(text: clause, start: range.location, words: pieces.flatMap(\.words), pieces: pieces)
                }
                return Line(text: line, start: start, words: parts.flatMap(\.words), clauses: parts, image: image)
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

private let separator = try! NSRegularExpression(pattern: #",\s|;\s|\s/\s|[.!?]{1,9}\s|\s-\s|\s\((?!\d+\))"#)
private let shortened = try! NSRegularExpression(pattern: #"\b(?:no|dr|mr|mrs|ms|st|ext|prof|approx)\.\s"#, options: .caseInsensitive)

private let listMark = try! NSRegularExpression(pattern: #"^\s*(?:[\u2022\u2610\u2611]\s*|[-*]\s+)"#)
private let longDate = try! NSRegularExpression(pattern: #"\b[a-z]{3,9}\.?\s\d{1,2}(?:st|nd|rd|th)?,\s(?:19|20)\d{2}\b|"#
    + #"\b(?:mon|tue|wed|thu|fri|sat|sun)[a-z]{0,6},\s(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]{0,6}\.?\s\d{1,2}(?:st|nd|rd|th)?(?:,\s(?:19|20)\d{2})?\b"#, options: .caseInsensitive)

/// The parts of a line that each say one thing, without the box or bullet. An address keeps its comma, and "No. 5" its full stop.
private func clauses(of line: String) -> [NSRange] {
    let text = line as NSString, whole = NSRange(location: 0, length: text.length)
    var kept = line.contains(". ") ? shortened.matches(in: line, range: whole).map(\.range) : []
    if line.contains(", "), line.contains(where: \.isNumber) {
        kept += longDate.matches(in: line, range: whole).map(\.range)
        if let address = Shape.address.all(in: line).first { kept.append(address.range) }
    }
    var found = [NSRange](), start = listMark.firstMatch(in: line, range: whole)?.range.length ?? 0
    for cut in separator.matches(in: line, range: whole).map(\.range) where cut.location >= start && !kept.contains(where: { NSIntersectionRange($0, cut).length > 0 }) {
        found.append(NSRange(location: start, length: cut.location - start))
        start = cut.upperBound
    }
    found.append(NSRange(location: start, length: text.length - start))
    return found.filter { $0.length > 0 }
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
        // In "exam room" the value is a room number, even if the date appears first.
        if !isFixed, shape == .date, terms.contains("room") || terms.contains("rm") { shape = .code }
        // Nearly every note says only "plate".
        if terms.contains("plate") { terms.removeAll { ["license", "licence"].contains($0) } }
        // A network's name and password share a line, which may say only "wifi".
        if terms.contains(where: { ["wifi", "wlan"].contains($0) }) { terms.removeAll { secretWords.contains($0) && !["wifi", "wlan"].contains($0) } }
        if query.range(of: "how much", options: .caseInsensitive) != nil { shape = .money }
    }

    /// Beside a value, these say that it replaces what was noted before. The second ones do so anywhere in a line or title.
    static let changes: Set = ["now", "new", "instead", "starting", "actually"]
    static let moves: Set = ["changed", "moved", "updated", "update", "pushed", "rescheduled", "postponed", "switched", "replaced"]
    /// Said so often that they hardly tell one note from another.
    static let generic: Set = ["number", "code", "id", "no", "ref", "reference"]
    private static let filler: Set = ["the", "a", "an", "my", "our", "of", "for", "is", "are", "was", "does", "do", "did", "what", "whats", "which",
                                      "s", "on", "in", "at", "to", "and", "how", "much", "many", "we", "i", "it", "there", "with", "from", "be",
                                      "doing", "have", "has", "will", "that", "this", "me", "again"]
    /// These say only what the answer looks like, and need not be in the note.
    private static let only: Set = ["email", "mail", "phone", "telephone", "mobile", "cell", "address", "adress", "where", "when", "date", "day", "time",
                                    "url", "link", "website", "temperature", "temp", "who", "cost", "price", "ip"]
    static let shapes: [String: Shape] = {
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

    private static let clock = #"(?<![\d.:])(?:\d{1,2}(?:[:.]\d{2})?\s?[ap]m\b|\d{1,2}:\d{2}(?::\d{2})?)"#
    /// 1,234.50 and 1.234,50, never a part of one.
    private static let amount = #"(?:\d{1,3}(?:[.,]\d{3})+|\d{1,15})(?:[.,]\d{1,2})?(?![.,]?\d)"#
    private static let size = #"(?:\s?(?:k|m|bn|thousand|million|billion)\b)?"#
    private static let month = #"(?:jan|feb|mar|apr|may|june?|july?|aug|sept?|oct|nov|dec)(?:[a-z]{2,})?\.?"#
    private static let weekday = #"(?:mon|tues?|wed|wednes|thurs?|fri|sat|satur|sun)(?:days?)?"#

    var patterns: [String] {
        let (clock, month, weekday, amount, size) = (Self.clock, Self.month, Self.weekday, Self.amount, Self.size)
        let after = "(?:,?\\s(?:at\\s)?\(clock))?"
        return switch self {
        case .email: [#"[\w.+-]{1,64}@[\w-]{1,63}(?:\.[\w-]{1,63}){1,5}"#]
        case .phone: [#"(?<!\d)(?:\+\d{1,3}\s?)?(?:\(\d{2,5}\)\s?|\d{2,5}[\s.-])\d{3,4}[\s.-]?\d{3,4}\b"#, #"\b\d{3}[.-]\d{4}\b"#]
        case .address: [#"\d+[a-z]?\s(?:[\w']+\s){1,3}(?:street|st|road|rd|avenue|ave|lane|ln|drive|dr|boulevard|blvd|way|court|ct|square|sq|place|pl|terrace|close|row)\b(?:,\s(?-i:[A-Z][a-z]+))?"#,
                        #"(?:rua|rue|via|calle|avenida|avenue|plaza|piazza)\s(?:[\w']+\s){1,4}\d+"#, #"\b\w{1,40}(?:strasse|stra\u00dfe|weg|straat)\s\d+"#]
        case .date: ["(?:\\b\(weekday),?\\s)?\\b(?:\(month)\\s\\d{1,2}(?:st|nd|rd|th)?\\b(?:,?\\s\\d{4})?|\\d{1,2}(?:st|nd|rd|th)?\\s\(month)\\b(?:,?\\s\\d{4})?|\\d{4}-\\d{2}-\\d{2}|\\d{1,2}/(?:19|20)\\d{2}(?!\\d)|\\d{1,2}/\\d{1,2}(?:/\\d{2,4})?(?!\\d))\(after)",
                     "\\b\(month)\\s\\d{4}\\b", "\\b\(weekday)\\b\(after)", #"\b\d{1,2}(?:st|nd|rd|th)\b"#, clock]
        case .time: ["(?:\\b\(weekday)\\s)?\(clock)"]
        case .link: [#"https?://\S+|www\.\S+"#, #"\b[\w-]{1,63}(?:\.[\w-]{1,63}){0,4}\.(?:com|org|net|io|app|dev|example)\b\S*"#]
        case .temperature: [#"-?\d+\s?°?\s?[cf]\b"#, #"\d+\s?(?:°|degrees)"#]
        case .ip: [#"\b\d{1,3}(?:\.\d{1,3}){3}\b"#]
        case .money: ["[$\u{20AC}\u{A3}]\\s?(?:\\d{1,3}(?:\\s\\d{3})+[.,]\\d{2}(?!\\d)|\(amount))\(size)|(?<![\\d.,])(?:\\d{1,3}(?:\\s\\d{3})+|\(amount))\(size)\\s?[$\u{20AC}\u{A3}](?!\\s?\\d)",
                      "(?<![\\d.,])(?:\(amount)\\s?(?:k|thousand|million|billion)\\b|\\d[\\d,]{0,15}\\.\\d{2}(?![.,]?\\d)|\\d{1,3}(?:,\\d{3})+(?![.,]?\\d))",
                      #"(?<![\w.,])\d{2,5}\b(?![.,]\d)(?:\s(?:g|kg|mg|ml|l|oz|lbs|cups)\b)?"#]
        case .name: [#"(?-i:(?:(?:Dr|Mr|Ms|Mrs|Prof)\.?\s)?[A-Z][a-z]+(?:\s[A-Z][a-z]+)?)"#]
        case .code: []
        }
    }

    private static let compiled = Dictionary(uniqueKeysWithValues: allCases.map { shape in
        (shape, shape.patterns.map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) })
    })

    /// Matches of the most exact pattern that has any.
    func all(in text: String) -> [(value: String, range: NSRange)] {
        // A pasted log can be one endless line.
        let part = NSRange(location: 0, length: min((text as NSString).length, 2000))
        if self == .email, !text.contains("@") { return [] }
        for pattern in Self.compiled[self] ?? [] {
            let hits = pattern.matches(in: text, range: part)
            if !hits.isEmpty { return hits.map { ((text as NSString).substring(with: $0.range), $0.range) } }
        }
        return []
    }
}

// MARK: Matching words

/// Words that name the same thing in notes and questions.
private let alike: [String: Set<Int>] = [
    "password pasword pw pass passcode passphrase", "wifi wlan network ssid wireless router", "code combo combination pin",
    "confirmation conf booking booked reservation reference ref", "flight fly boarding airline", "plate registration reg", "license licence", "chip microchip",
    "ein tax taxes", "id member membership", "doctor dr", "vet veterinary veterinarian", "biology bio", "university uni", "insurance ins", "laboratory lab", "deadline due", "due expires expiry", "color colour paint",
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
    let range: NSRange
    var fits = false
    /// It directly follows a word that was asked for.
    var isNext = false
    /// It has a currency sign, or the like.
    var isExact = false
    /// It may well be the wrong part of the line.
    var isUnsure = false
    /// No value was found, so this is all there is.
    var isWhole = false
}

private let trimmed = CharacterSet(charactersIn: " :,;.()=")
private let units: Set = ["psi", "cm", "mm", "m", "km", "kg", "g", "mg", "ml", "l", "c", "f", "am", "pm", "cups", "eggs", "weeks", "days", "hours",
                          "minutes", "lbs", "oz", "apy", "gb", "tb"]
/// 14Jan, 24JAN2026, 4-JAN-2026 and Jan14. A serial number may look like this too.
private let shortDate: String = {
    let month = "(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"
    return "^(?:\\d{1,2}[-./]?\(month)(?:[-./]?(?:\\d{4}|\\d{2}))?|\(month)[-./]?(?:\\d{4}|\\d{1,2}(?:[-./]\\d{4})?)|(?:19|20)\\d{2}\(month)\\d{1,2})$"
}()
/// Parts of a place, which do not make it another one.
private let places: Set = ["door", "gate", "front", "back", "side", "main", "entry", "office", "home", "work", "building", "unit", "key", "keypad", "lockbox", "spare", "bank", "model"]
private let correcting: Set = ["rebooked", "reissued", "wrong", "correction", "corrected"]
private let referring: Set = ["ref", "refs", "reference", "references", "booking", "bookings", "booked", "reservation", "reservations", "res", "confirmation",
                              "confirmations", "conf", "claim"]
private let secretWords: Set = ["password", "pasword", "pw", "pass", "passcode", "passphrase", "wifi", "wlan"]
private let labels: Set = ["is", "was", "number", "no", "code", "id", "address", "until", "on", "at", "the", "combo", "combination", "to", "of", "acct", "conf",
                           "tracking", "serial", "policy", "booking", "confirmation", "reference", "ref", "pin", "for", "my", "has", "are"]

private func trim(_ range: NSRange, in text: String, _ set: CharacterSet = trimmed) -> NSRange {
    let text = text as NSString, isOut = { (at: Int) in Unicode.Scalar(text.character(at: at)).map(set.contains) ?? false }
    let open = 40, close = 41, equals = 61
    func at(_ index: Int) -> Int { Int(text.character(at: index)) }
    func has(_ sign: String, _ start: Int, _ end: Int) -> Bool { text.range(of: sign, options: .literal, range: NSRange(location: start, length: end - start)).location != NSNotFound }
    var start = range.location, end = range.upperBound
    while start < end {
        // "Foo_(bar)" and "(555) 555-0199" keep their brackets, and a key its equals signs.
        if isOut(start), at(start) != open || at(end - 1) == close || !has(")", start, end) {
            if at(start) == open, at(end - 1) == close { end -= 1 }
            start += 1
        } else if isOut(end - 1), at(end - 1) != equals, at(end - 1) != close || !has("(", start, end) {
            end -= 1
        } else { break }
    }
    return NSRange(location: start, length: end - start)
}

/// The last word asked for, where most of them stand together. "Front door code 4411 and back door code 7782" has two such places.
/// They are tied when both have the same words, as for "door code".
private func anchor(_ clause: Parts.Clause, _ said: [Set<Int>], _ asked: Asked) -> (last: Int?, isTied: Bool) {
    var places = [(last: Int, terms: Set<Int>)](), isNew = true
    for (i, terms) in said.enumerated() {
        if terms.isEmpty {
            if clause.pieces[i].text.contains(where: \.isNumber) { isNew = true }
        } else if isNew {
            places.append((i, terms))
            isNew = false
        } else {
            places[places.count - 1] = (i, places[places.count - 1].terms.union(terms))
        }
    }
    func weight(_ terms: Set<Int>) -> Double { terms.reduce(0) { $0 + (Asked.generic.contains(asked.terms[$1]) ? 0.3 : 1) } }
    guard let most = places.map({ weight($0.terms) }).max(), let best = places.last(where: { weight($0.terms) == most }) else { return (nil, false) }
    return (best.last, places.filter { $0.terms == best.terms }.count > 1)
}

private func answer(in clause: Parts.Clause, of line: String, _ asked: Asked, hasLabel: Bool, said: [Set<Int>], last: Int?) -> Value {
    let pieces = clause.pieces
    // "They changed the gate" says nothing about which gate.
    let nothing = Value(range: trim(NSRange(location: 0, length: (clause.text as NSString).length), in: clause.text), isUnsure: true, isWhole: true)
    func span(_ first: Int, _ last: Int) -> NSRange { trim(NSUnionRange(pieces[first].range, pieces[last].range), in: clause.text) }
    if !secretWords.isDisjoint(with: asked.terms) { return secret(clause, line, hasLabel: hasLabel, last: last) ?? nothing }
    // In "github: github.com/name" the query matches both the label and the URL.
    // A single URL after a matching label is the value, even when it contains digits.
    if asked.shape == nil, last != nil, clause.text.contains("."),
       let separator = clause.text.firstIndex(where: { $0 == ":" || $0 == "=" }) {
        let label = split(String(clause.text[..<separator]))
        let tail = clause.text[clause.text.index(after: separator)...]
        let value = tail.trimmingCharacters(in: .whitespaces)
        if !value.isEmpty, !value.contains(where: \.isWhitespace), asked.terms.allSatisfy(label.contains),
           let link = Shape.link.all(in: value).first, link.range.length == value.utf16.count,
           let match = tail.range(of: value) {
            let range = NSRange(match, in: clause.text)
            return Value(range: trim(range, in: clause.text), fits: true, isNext: true, isExact: true)
        }
    }
    if let shape = asked.shape, shape != .code {
        let hits = shape.all(in: clause.text)
        guard !hits.isEmpty else { return nothing }
        // The first one after the last word asked for, or else the nearest before it.
        let start = last.map { pieces[$0].range.upperBound } ?? 0
        let hit = hits.first { $0.range.location >= start } ?? hits.last!
        return Value(range: trim(hit.range, in: clause.text), fits: true, isNext: last != nil && hit.range.location >= start,
                     isExact: shape == .money && hit.value.contains { "$\u{20AC}\u{A3}.,".contains($0) })
    }
    guard clause.text.contains(where: \.isNumber) || last != nil else { return nothing }
    let dates = clause.text.contains(where: \.isNumber) ? Shape.date.all(in: clause.text).map(\.range) : []
    func date(_ piece: Int) -> NSRange? { dates.first { NSIntersectionRange($0, pieces[piece].range).length > 0 } }
    func hasDigit(_ piece: Int) -> Bool { pieces[piece].text.contains(where: \.isNumber) }
    // A day in October is not a code.
    func isCode(_ piece: Int) -> Bool {
        hasDigit(piece) && (asked.shape == nil || date(piece) == nil && (referring.isDisjoint(with: asked.terms) || pieces[piece].text.trimmingCharacters(in: trimmed).range(of: shortDate, options: [.regularExpression, .caseInsensitive]) == nil))
    }
    func isUnit(_ piece: Int) -> Bool { units.contains(pieces[piece].text.lowercased().trimmingCharacters(in: trimmed)) }
    /// Digits that belong together, with a unit after them and capitals such as KLM or RX before them. A date stays whole.
    func run(_ first: Int, after: Int = -1, whole: Bool = false) -> (range: NSRange, end: Int) {
        if let date = date(first) { return (trim(date, in: clause.text), pieces.lastIndex { $0.range.location < date.upperBound } ?? first) }
        var start = first, end = first
        while end + 1 < pieces.count, hasDigit(end + 1) && date(end + 1) == nil || isUnit(end + 1) { end += 1 }
        while start - 1 > after, whole || (pieces[start - 1].text.count <= 5 && pieces[start - 1].text.allSatisfy(\.isUppercase)) { start -= 1 }
        return (span(start, end), end)
    }
    guard let last else {
        guard asked.shape == .code || hasLabel, let first = pieces.indices.first(where: isCode) else { return nothing }
        return Value(range: run(first).range, fits: true, isNext: hasLabel)
    }
    // The unit itself was asked for, as in 34 psi for a pressure.
    if hasDigit(last), units.contains(where: { pieces[last].text.lowercased().hasSuffix($0) }) { return Value(range: span(last, last), fits: true, isNext: true) }
    if last > 0, isUnit(last), hasDigit(last - 1) { return Value(range: run(last - 1).range, fits: true, isNext: true) }
    let rest = pieces.indices[(last + 1)...].drop { pieces[$0].text.contains(where: \.isLetter) && split(pieces[$0].text).allSatisfy(labels.contains) }
    if let first = rest.first(where: isCode), asked.shape == .code || first - rest.startIndex <= 3 {
        let (range, end) = run(first, after: asked.shape == .code ? last : rest.startIndex - 1, whole: asked.shape == nil)
        // "Midterm 2 moved to Nov 19" does not say that the midterm is 2.
        let goesOn = end + 1 < pieces.count && pieces[end + 1].text.first?.isLowercase == true
        return Value(range: range, fits: true, isNext: first == rest.startIndex, isUnsure: asked.shape == nil && goesOn)
    }
    let before = pieces.indices[..<last].last(where: isCode)
    if asked.shape == .code { return before.map { Value(range: run($0).range, fits: true, isUnsure: last - $0 > 2) } ?? nothing }
    if !rest.isEmpty, rest.count <= 6 {
        // "Teacher: Ms Abernathy" says what it is. "Ask Omar about the lease" only goes on.
        let isLabel = [":", "="].contains { pieces[last].text.hasSuffix($0) } || ["is", "=", ":"].contains(pieces[last + 1].text.lowercased())
        return Value(range: span(rest.startIndex, rest.endIndex - 1), fits: true, isNext: true, isUnsure: !isLabel || line.contains(where: \.isNumber))
    }
    // "50mg sertraline" has its value in front.
    return before.map { Value(range: run($0).range, fits: true, isUnsure: last - $0 > 2) } ?? nothing
}

/// What each line of one note says, read once: the values it gives in place of others, and all its numbers.
private struct Below {
    var new = [[String]]()
    var numbers = [Int: [String]]()
}

private enum Replacement { case none, unclear, value(NSRange) }

private let moving = Asked.moves.union(["slipped", "bumped", "shifted", "delayed", "raised", "dropped", "went", "rose", "increased"])
private let cues: Set = ["now", "new", "anymore", "currently", "to"]
private let joining: Set = ["and", "but", "so", "it", "its", "is", "has", "been", "got", "then", "the", "a", "at", "on", "one", "back", "up", "down", "for", "was",
                            "last", "year", "month", "week", "before", "until", "previously", "originally"]

private func isDate(_ value: String) -> Bool { value.contains(where: \.isNumber) && Shape.date.all(in: value).first?.range.location == 0 }

/// The value that a line gives in place of an older one: "gate code was 3302, now 4411", or "moved from 3pm to 4pm".
/// Only words that join the two may stand between them, or else it is unclear whether they belong together.
private func replacement(of old: NSRange, in line: String, _ asked: Asked) -> Replacement {
    let text = line as NSString, tail = NSRange(location: old.upperBound, length: min(text.length - old.upperBound, 120))
    guard tail.length > 3, asked.terms.allSatisfy({ !["old", "previous"].contains($0) }) else { return .none }
    let value = text.substring(with: old), after = text.substring(with: tail)
    guard after.contains("->") || after.contains("=>") || after.contains("\u{2192}") || !cues.isDisjoint(with: split(after)) else { return .none }
    let before = split(text.substring(with: NSRange(location: max(0, old.location - 120), length: min(old.location, 120))))
    func isClock(_ text: String) -> Bool { text.range(of: #"^\d{1,2}(?:[:.]\d{2}|\s?[ap]m)"#, options: [.regularExpression, .caseInsensitive]) != nil }
    let isDate = isDate(value)
    let shape: Shape? = isDate ? .date : value.contains(where: { "$\u{20AC}\u{A3}".contains($0) }) ? .money : asked.shape == .code ? nil : asked.shape
    let hits = shape.map { $0.all(in: after).map(\.range) } ?? []
    // "Moved to 3pm to 4pm" gives a range, so its second "to" is not a change.
    var isRange = isDate && before.last == "to" && after.hasPrefix(" to ")
    var isMoving = !moving.isDisjoint(with: before), hasCue = false, isClear = true, start = after.startIndex
    while let first = after[start...].firstIndex(where: { !" ,;.()".contains($0) }) {
        let end = after[first...].firstIndex(of: " ") ?? after.endIndex, token = String(after[first..<end]), words = split(token)
        if hasCue {
            let at = NSRange(first..<end, in: after)
            let range = shape == nil ? (token.contains(where: \.isNumber) || (!secretWords.isDisjoint(with: asked.terms) && token.count >= 4 && token.contains { "-._!@#$%*".contains($0) }) ? at : nil)
                : hits.first { $0.location == at.location }
            if let range {
                let new = trim(NSRange(location: tail.location + range.location, length: range.length), in: line)
                return !isClear || isDate && isClock(value) != isClock(text.substring(with: new)) ? .unclear : .value(new)
            }
            // "Moved to Friday" makes the old one wrong even so.
            if !words.allSatisfy({ joining.contains($0) || $0 == "to" || asked.terms.contains($0) || labels.contains($0) }) { return isMoving ? .unclear : .none }
        } else if ["->", "=>", "\u{2192}"].contains(token) {
            hasCue = true
            // It may also go from one time to the next.
            if isDate { isClear = false }
        } else if words == ["to"] ? isMoving && !isRange : !cues.isDisjoint(with: words) {
            hasCue = true
        } else if !moving.isDisjoint(with: words) {
            isMoving = true
            isRange = false
        } else if !words.allSatisfy({ joining.contains($0) || asked.terms.contains($0) }) {
            isClear = false
        }
        start = end
    }
    return .none
}

/// A password stands after its label, or second in "name / password".
private func secret(_ clause: Parts.Clause, _ line: String, hasLabel: Bool, last: Int?) -> Value? {
    let pieces = clause.pieces, marks = CharacterSet(charactersIn: ",;=:()")
    let labels = pieces.map { piece in piece.text.utf8.count > 40 ? [] : secretWords.intersection(split(piece.text)) }
    let isSecret = { (piece: Parts.Piece) in
        piece.text.count >= 4 && piece.text.range(of: #"^\d{1,2}/\d{1,4}(?:/\d{2,4})?$"#, options: .regularExpression) == nil && (piece.text.contains(where: \.isNumber) || piece.text.dropLast().contains { "-._!@#$%*".contains($0) })
    }
    let named = pieces.indices.filter { !labels[$0].subtracting(["wifi", "wlan"]).isEmpty }
    if let at = last ?? labels.lastIndex { !$0.isEmpty } {
        // In "home wifi pw maple-22 and guest pw birch-99" the first label after the words asked for, unless one is right before them.
        let before = named.last { $0 < at }, next = named.first { $0 >= at }
        let isBefore = before.map { !pieces[$0..<at].contains(where: isSecret) } ?? false
        let label = isBefore ? at : next ?? before ?? labels.lastIndex { !$0.isEmpty } ?? at, isNamed = !named.isEmpty
        let rest = pieces[(label + 1)...].drop { ["is", "=", ":", "there", "-", "now"].contains($0.text.lowercased()) }
        if let value = rest.first(where: isSecret) ?? (isNamed && rest.count == 1 ? rest.first : nil) {
            return Value(range: trim(value.range, in: clause.text, marks), fits: isNamed || !line.contains(" / "), isNext: isNamed,
                         isUnsure: last == nil && named.count > 1)
        }
    }
    if pieces.count == 1, isSecret(pieces[0]), hasLabel || line.hasSuffix(" / " + clause.text) {
        return Value(range: trim(pieces[0].range, in: clause.text, marks), fits: true, isNext: true)
    }
    return nil
}
