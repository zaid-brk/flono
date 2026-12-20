import Foundation

private let loose: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

/// What a search found, best first, and the words to point out in each note. After a typo those are
/// the words that were probably meant.
struct Found {
    var notes: [Note]
    var words = [String]()
}

/// A row of the notes list: a note, or a line of it that fits what was asked.
struct Row {
    let note: Note
    var fact: Fact?
    /// The note does not have every word.
    var isClosest = false
    var screenshot: Screenshot?
    var remembered = false
    var answer: String? { fact.flatMap { $0.isAnswer ? $0.value : nil } }
}

/// Notes with the words in their title, then answers, then other notes with the words. If that is little, the closest lines too.
/// Pull puts every answer first.
func rows(_ query: String, in notes: [Note], _ store: Store, _ reader: Reader, answersFirst: Bool = false) -> (rows: [Row], words: [String]) {
    let found = search(query, in: notes, store), all = query.split(whereSeparator: \.isWhitespace).map(String.init)
    let words = all.filter { $0.first != "#" }, phrase = words.joined(separator: " ")
    guard !words.isEmpty else { return (found.notes.map { Row(note: $0) }, found.words) }
    let pool = matching(notes, all.filter { $0.first == "#" }.joined(separator: " "))
    let facts = reader.pull(phrase, from: pool.map { ($0.id, reader.page($0) { store.words(inImage: $0) }) })
        .map { Row(note: pool[$0.note], fact: $0, isClosest: !$0.isAnswer) }
    let answers = facts.filter { $0.answer != nil }
    let titled = answersFirst ? [] : found.notes.filter { $0.heading.range(of: phrase, options: loose) != nil }
    var rows = titled.map { note in answers.first { $0.note.id == note.id } ?? Row(note: note) }
    func add(_ more: [Row]) {
        let known = Set(rows.map(\.note.id))
        rows += more.filter { !known.contains($0.note.id) }
    }
    add(answers)
    add(facts.filter { $0.fact?.isNews == true })
    // Their best line, when there is one.
    add(found.notes.map { note in Row(note: note, fact: facts.first { $0.note.id == note.id }?.fact) })
    if rows.count < 3 { add(facts.filter { $0.answer == nil }) }
    return (rows, found.words.isEmpty ? words : found.words)
}

/// Looks for every word of the query in the index. Words like #school narrow the notes first.
/// Without other words the notes keep the order they came in.
func search(_ query: String, in notes: [Note], _ store: Store) -> Found {
    let all = query.split(whereSeparator: \.isWhitespace).map(String.init)
    let words = all.filter { $0.first != "#" }
    let pool = matching(notes, all.filter { $0.first == "#" }.joined(separator: " "))
    guard !words.isEmpty else { return Found(notes: pool) }
    let phrase = words.joined(separator: " ")
    let pictures = { (note: Note) in note.images.compactMap { store.words(inImage: $0.id) }.joined(separator: "\n") }
    let byID = Dictionary(pool.map { ($0.id, $0) }) { first, _ in first }
    func indexed(_ choices: [[String]]) throws -> [Note] { try store.search(choices).compactMap { byID[$0] } }

    // The index holds only letters and digits. It would take C++ for every word starting with c.
    if words.allSatisfy(isIndexed) {
        do {
            var hits = ranked(try indexed(words.map { [$0] }), phrase)
            // That was how words start. With few results, look inside words too, and always in scripts that
            // run words together or attach to them, from Hebrew and Arabic to Chinese. Each word takes a pass
            // over every word in the notes, so a pasted paragraph stops here.
            let joined = words.contains { $0.unicodeScalars.contains { $0.value >= 0x590 && !(0x1E00...0x2BFF ~= $0.value) } }
            guard words.count <= 6, hits.count < 8 || joined else { return Found(notes: hits, words: words) }
            // One letter is inside nearly every word, but in Chinese or Japanese it can be a word itself.
            let inside = try words.map { word in
                [word] + (word.count == 1 && word.first!.isASCII ? [] : try store.terms(containing: word))
            }
            let known = Set(hits.map(\.id))
            // A whole sentence can be one word of the index there, so read the notes instead.
            let more = joined ? matching(pool, phrase, pictures) : try indexed(inside)
            hits += ranked(more.filter { !known.contains($0.id) }, phrase)
            guard hits.isEmpty else { return Found(notes: hits, words: words) }

            // Only the words found nowhere can be typos. The others are still pointed out as typed.
            let meant = try inside.map { try indexed([$0]).isEmpty ? try store.terms(near: $0[0]) : $0 }
            guard meant != inside, meant.allSatisfy({ !$0.isEmpty }) else { return Found(notes: []) }
            return Found(notes: try indexed(meant),
                         words: zip(inside, meant).flatMap { $0 == $1 ? [$0[0]] : $1 })
        } catch {}
    }
    return Found(notes: ranked(matching(pool, phrase, pictures), phrase), words: words)
}

private func isIndexed(_ word: String) -> Bool {
    word.contains { $0.isLetter || $0.isNumber }
        && word.allSatisfy { $0.isLetter || $0.isNumber || "'\u{2019}-".contains($0) }
}

/// Exact titles first, then titles that start with the words, hold them, and then notes that hold them together.
/// Ties keep their order.
private func ranked(_ notes: [Note], _ phrase: String) -> [Note] {
    let single = !phrase.contains(" "), phrase = straight(phrase), quoted = phrase.contains("'")
    func rank(_ note: Note) -> Int {
        let heading = quoted ? straight(note.heading) : note.heading
        if let range = heading.range(of: phrase, options: loose) {
            return range == heading.startIndex..<heading.endIndex ? 0 : range.lowerBound == heading.startIndex ? 1 : 2
        }
        // A single word is in every one of these notes already.
        return single || (quoted ? straight(note.text) : note.text).range(of: phrase, options: loose) != nil ? 3 : 4
    }
    return notes.enumerated().map { (rank($1), $0, $1) }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
}

/// How many letters must be added, dropped, changed or swapped with their neighbor to get from one word to the other.
func typos(_ a: String, _ b: String) -> Int {
    let a = Array(a), b = Array(b)
    var rows = [Array(0...b.count)]
    for i in 0..<a.count {
        var row = [i + 1]
        for j in 0..<b.count {
            var best = min(row[j] + 1, rows[i][j + 1] + 1, rows[i][j] + (a[i] == b[j] ? 0 : 1))
            if i > 0, j > 0, a[i] == b[j - 1], a[i - 1] == b[j] { best = min(best, rows[i - 1][j - 1] + 1) }
            row.append(best)
        }
        rows.append(row)
    }
    return rows[a.count][b.count]
}

// MARK: Where a match is

/// The index takes both apostrophes as the same, so finding the place must too. Positions stay the same.
private func straight(_ string: String) -> String { string.replacingOccurrences(of: "\u{2019}", with: "'") }

/// The first place a word starts with this, or else the first place it appears at all.
private func find(_ word: String, in text: NSString, _ range: NSRange) -> NSRange? {
    var left = range, inside: NSRange?
    while left.length > 0 {
        let hit = text.range(of: word, options: loose, range: left)
        guard hit.location != NSNotFound, hit.length > 0 else { break }
        let before = hit.location == 0 ? nil : Unicode.Scalar(text.character(at: hit.location - 1))
        if before.map(CharacterSet.alphanumerics.contains) != true { return hit }
        inside = inside ?? hit
        left = NSRange(location: hit.upperBound, length: range.upperBound - hit.upperBound)
    }
    return inside
}

/// The passage to show and jump to: all the words together, or else the first one on the line with the most of them.
func place(of words: [String], in string: String) -> NSRange? {
    guard !words.isEmpty else { return nil }
    let text = straight(string) as NSString, all = NSRange(location: 0, length: text.length), words = words.map(straight)
    if let range = find(words.joined(separator: " "), in: text, all) { return range }
    var best: (count: Int, range: NSRange)?, at = 0
    while at < text.length {
        let line = text.lineRange(for: NSRange(location: at, length: 0))
        let hits = words.compactMap { find($0, in: text, line) }
        if hits.count > best?.count ?? 0 { best = (hits.count, hits.min { $0.location < $1.location }!) }
        at = line.upperBound
    }
    return best?.range
}

/// Where a fact stands in the text of its note: the answer itself, or else the first of the words asked for.
func place(of fact: Fact, _ words: [String], in string: String) -> NSRange? {
    let line = NSRange(location: fact.start, length: fact.line.utf16.count), text = string as NSString
    guard line.upperBound <= text.length, text.substring(with: line) == fact.line else { return nil }
    let hit = fact.isAnswer ? fact.range : place(of: words, in: fact.line) ?? NSRange(location: 0, length: line.length)
    return NSRange(location: line.location + hit.location, length: hit.length)
}

/// The line of a fact, cut to fit a row, and where the answer is in it.
func excerpt(of fact: Fact, isClosest: Bool = false) -> (line: String, answer: NSRange?) {
    let text = fact.line as NSString, hit = fact.isAnswer ? fact.range : nil
    let lead = (isClosest ? "Closest: " : "") + (fact.image == nil ? "" : "Image: ")
    var start = Mark(rawValue: fact.line.first ?? " ") == nil ? 0 : min(2, text.length), cut = ""
    if let hit, hit.location > 30 {
        let near = NSRange(location: hit.location - 24, length: 24), space = text.range(of: " ", range: near)
        start = space.location == NSNotFound ? text.rangeOfComposedCharacterSequence(at: near.location).location : space.upperBound
        cut = "\u{2026}"
    }
    if let hit { start = min(start, hit.location) }
    // Plenty for the row.
    let end = max(start, hit?.upperBound ?? 0, text.length > start + 240 ? text.rangeOfComposedCharacterSequence(at: start + 240).location : text.length)
    let moved = (lead + cut).utf16.count - start
    return (lead + cut + text.substring(with: NSRange(location: start, length: end - start)),
            hit.map { NSRange(location: $0.location + moved, length: $0.length) })
}

/// The image a search found, with the line in it, when the note itself does not have the words.
func picture(of words: [String], in note: Note, _ read: (UUID) -> String?) -> (id: UUID, line: String)? {
    func holdsAll(_ text: String) -> Bool { matches(of: words, in: text).count == words.count }
    guard !words.isEmpty, !note.images.isEmpty, !holdsAll(note.title + "\n" + note.text) else { return nil }
    let inText = place(of: words, in: note.text) != nil
    // Words in the title are in view already, so look for the others.
    let words = inText ? words : words.filter { matches(of: [$0], in: note.title).isEmpty }
    let found = note.images.compactMap { image in
        read(image.id).flatMap { text in
            place(of: words, in: text).map { (image.id, (text as NSString).substring(with: (text as NSString).lineRange(for: $0)), holdsAll(text)) }
        }
    }
    // Some of the words in the text count for more than the same few in an image.
    guard let best = found.first(where: \.2) ?? (inText ? nil : found.first) else { return nil }
    return (best.0, String(best.1.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)))
}

/// One line of the note to show under its title: the one with the match, or else the first that is not the title.
func excerpt(of note: Note, _ words: [String], _ read: (UUID) -> String? = { _ in nil }) -> String? {
    if let found = picture(of: words, in: note, read) { return "Image: " + found.line }
    let text = note.text as NSString
    let titled = note.title.contains { !$0.isWhitespace }
    func clean(_ range: NSRange) -> String {
        var line = text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = line.first, Mark(rawValue: first) != nil { line = String(line.dropFirst(2)) }
        // Plenty for the row, and a page without line breaks stays cheap to draw.
        return String(line.prefix(200))
    }
    var heading: NSRange?, body: String?, at = 0
    while at < text.length, body == nil {
        let line = text.lineRange(for: NSRange(location: at, length: 0))
        if !clean(line).isEmpty {
            if titled || heading != nil { body = clean(line) } else { heading = line }
        }
        at = line.upperBound
    }
    guard let hit = place(of: words, in: note.text) else { return body }
    let line = text.lineRange(for: hit), before = hit.location - line.location
    // The title already shows it.
    if line == heading, hit.upperBound - line.location <= 30 { return body }
    guard before > 30 else { return clean(line) }
    let near = NSRange(location: hit.location - 24, length: 24)
    let space = text.range(of: " ", range: near)
    let start = space.location == NSNotFound
        ? text.rangeOfComposedCharacterSequence(at: near.location).location : space.upperBound
    return "\u{2026}" + clean(NSRange(location: start, length: line.upperBound - start))
}

/// Every place in a line to point out.
func matches(of words: [String], in string: String) -> [NSRange] {
    let text = straight(string) as NSString
    return words.compactMap { find(straight($0), in: text, NSRange(location: 0, length: text.length)) }
}
