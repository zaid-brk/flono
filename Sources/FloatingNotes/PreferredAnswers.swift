import AppKit

/// Store the surrounding field, never a copy of the selected answer.
struct AnswerLink: Codable, Equatable {
    let phrase: String
    let id: UUID
    let image: UUID?
    let external: Bool
    let prefix: String
    let suffix: String

    static func key(_ string: String) -> String {
        string.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    init(_ phrase: String, row: Row) throws {
        guard !Self.key(phrase).isEmpty, let fact = row.fact, fact.isAnswer,
              let range = Range(fact.range, in: fact.line), String(fact.line[range]) == fact.value else {
            throw StorageError(message: "Choose an answer and enter a phrase.")
        }
        self.phrase = phrase
        id = row.note.id
        image = fact.image.map { row.note.images[$0].id }
        external = row.screenshot != nil
        prefix = String(fact.line[..<range.lowerBound])
        suffix = String(fact.line[range.upperBound...])
    }

    func resolve(_ store: Store, files: [Screenshot]) -> Row? {
        let shot = external ? files.first { $0.id == id && $0.available } : nil
        guard let note = external ? shot?.note : try? store.savedNote(id) else { return nil }
        let index = image.flatMap { id in note.images.firstIndex { $0.id == id } }
        let text: String
        if let image {
            guard index != nil, let words = store.words(inImage: image) else { return nil }
            text = words
        } else { text = note.text }
        // Moving a list item in or out does not change what it says.
        let prefix = String(prefix.dropFirst(Mark.level(of: prefix) ?? 0))
        var offset = 0, answer: Fact?
        for line in text.components(separatedBy: .newlines) {
            defer { offset += line.utf16.count + 1 }
            let level = Mark.level(of: line) ?? 0, words = line.dropFirst(level)
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty, words.hasPrefix(prefix), words.hasSuffix(suffix),
                  words.count > prefix.count + suffix.count else { continue }
            guard answer == nil else { return nil }
            let value = String(words.dropFirst(prefix.count).dropLast(suffix.count))
            guard !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            answer = Fact(value: value, line: line, range: NSRange(location: level + prefix.utf16.count, length: value.utf16.count),
                          start: offset, note: 0, image: index, isAnswer: true)
        }
        guard let answer else { return nil }
        return Row(note: note, fact: answer, screenshot: shot, remembered: true)
    }
}

final class AnswerBook {
    private let url: URL
    private(set) var links = [String: AnswerLink]()
    init(directory: URL) {
        url = directory.appendingPathComponent("PullAnswers.json")
        if let bytes = try? Data(contentsOf: url) {
            links = (try? JSONDecoder().decode([String: AnswerLink].self, from: bytes)) ?? [:]
        }
    }

    func lookup(_ query: String) -> AnswerLink? { links[AnswerLink.key(query)] }

    func update(_ link: AnswerLink?, replacing previous: String? = nil) throws {
        var edited = links
        if let previous { edited.removeValue(forKey: AnswerLink.key(previous)) }
        if let link { edited[AnswerLink.key(link.phrase)] = link }
        try persist(edited)
    }

    func forgetScreenshots() throws {
        if links.values.contains(where: \.external) { try persist(links.filter { !$0.value.external }) }
    }

    private func persist(_ edited: [String: AnswerLink]) throws {
        try JSONEncoder().encode(edited).write(to: url, options: .atomic)
        links = edited
    }
}

extension App {
    func prioritize(_ query: String, rows: inout [Row]) {
        list.needsChoice = false
        guard let link = answers.lookup(query) else { return }
        guard let result = link.resolve(store, files: screenshots.files) else {
            if link.external {
                list.needsChoice = screenshots.files.contains { $0.id == link.id && $0.available }
            } else {
                list.needsChoice = (try? store.savedNote(link.id)) != nil
            }
            rows.removeAll { $0.note.id == link.id }
            return
        }
        rows.removeAll { $0.note.id == result.note.id && ($0.fact == nil || ($0.fact?.start == result.fact?.start && $0.fact?.image == result.fact?.image)) }
        rows.insert(result, at: 0)
    }

    func teach(_ query: String, row: Row?, editing: Bool) {
        let old = editing ? answers.lookup(query) : nil
        let alert = NSAlert()
        alert.messageText = editing ? "Edit remembered phrase" : row == nil ? "Add an answer" : "Remember this answer"
        alert.informativeText = row?.answer ?? "The answer will be saved in an editable note."
        let panel = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: row == nil ? 66 : 28))
        let phrase = NSTextField(frame: CGRect(x: 0, y: panel.frame.height - 26, width: 320, height: 24))
        phrase.placeholderString = "Phrase"
        phrase.setAccessibilityLabel("Phrase")
        phrase.stringValue = old?.phrase ?? query
        panel.addSubview(phrase)
        let value = NSTextField(frame: CGRect(x: 0, y: 0, width: 320, height: 24))
        if row == nil {
            value.placeholderString = "Answer"
            value.setAccessibilityLabel("Answer")
            panel.addSubview(value)
        }
        alert.accessoryView = panel
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if old != nil { alert.addButton(withTitle: "Forget Phrase") }
        alert.window.initialFirstResponder = row == nil ? value : phrase
        list.orderOutToOtherApp()
        NSApp.activate()
        do {
            let response = alert.runModal()
            if response == .alertThirdButtonReturn, let old {
                try answers.update(nil, replacing: old.phrase)
                return notice("Phrase forgotten")
            }
            guard response == .alertFirstButtonReturn else { return }
            let name = phrase.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return notice("Enter a phrase") }
            if let conflict = answers.lookup(name), conflict != old {
                let replace = NSAlert()
                replace.messageText = "Replace the answer for \"\(name)\"?"
                replace.addButton(withTitle: "Replace")
                replace.addButton(withTitle: "Cancel")
                guard replace.runModal() == .alertFirstButtonReturn else { return }
            }
            if let row {
                let link = try AnswerLink(name, row: row)
                guard link.resolve(store, files: screenshots.files)?.answer == row.answer else {
                    return notice("Choose a unique answer from the source")
                }
                try answers.update(link, replacing: old?.phrase)
            } else {
                try addAnswer(name, value: value.stringValue)
            }
            notice("Remembered \"\(name)\"")
        } catch { show(error) }
    }

    func addAnswer(_ name: String, value: String) throws {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.rangeOfCharacter(from: .newlines) == nil else {
            throw StorageError(message: "Enter a single line for the answer.")
        }
        var note = blank()
        note.saved = true
        note.text = text
        note.title = name
        let fact = Fact(value: text, line: text, range: NSRange(location: 0, length: text.utf16.count),
                        start: 0, note: 0, image: nil, isAnswer: true)
        let link = try AnswerLink(name, row: Row(note: note, fact: fact))
        try store.flush(note)
        try answers.update(link)
    }
}

/// "My address" has no subject for the usual reader to rank. Offer labeled fields for the user to choose.
func addressRows(_ notes: [Note]) -> [Row] {
    var rows = [Row]()
    for note in notes where note.text.localizedCaseInsensitiveContains("address") {
        var start = 0
        for line in note.text.components(separatedBy: .newlines) {
            defer { start += line.utf16.count + 1 }
            guard let label = line.range(of: #"\baddress\s*:\s*"#, options: [.caseInsensitive, .regularExpression]) else { continue }
            let value = String(line[label.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, let range = line.range(of: value, range: label.upperBound..<line.endIndex) else { continue }
            let fact = Fact(value: value, line: line, range: NSRange(range, in: line), start: start, note: 0, image: nil, isAnswer: true)
            rows.append(Row(note: note, fact: fact))
        }
    }
    return rows
}
