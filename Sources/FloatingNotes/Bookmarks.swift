import AppKit

struct Bookmark: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var accent: Accent
    var parentID: UUID? = nil

    static func legacy(_ accent: Accent) -> Bookmark? {
        guard accent != .lime, let index = Accent.allCases.firstIndex(of: accent) else { return nil }
        let id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!
        return Bookmark(id: id, name: accent.rawValue, accent: accent)
    }

    static func children(of parent: UUID?, in bookmarks: [Bookmark]) -> [Bookmark] {
        bookmarks.filter { $0.parentID == parent }.sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id.uuidString < b.id.uuidString : order == .orderedAscending
        }
    }

    /// Every bookmark in tree order with its depth. One whose parent is gone counts as top level.
    static func tree(_ bookmarks: [Bookmark]) -> [(bookmark: Bookmark, depth: Int)] {
        let known = Set(bookmarks.map(\.id))
        var result = [(bookmark: Bookmark, depth: Int)](), visited = Set<UUID>()
        func add(_ items: [Bookmark], _ depth: Int) {
            for item in items where visited.insert(item.id).inserted {
                result.append((item, depth))
                add(children(of: item.id, in: bookmarks), depth + 1)
            }
        }
        let top = bookmarks.map { item in
            var item = item
            if let parent = item.parentID, !known.contains(parent) { item.parentID = nil }
            return item
        }
        for root in children(of: nil, in: top) {
            add(bookmarks.filter { $0.id == root.id }, 0)
        }
        // Only a damaged list has bookmarks inside each other in a loop. They still have to be reachable.
        for item in bookmarks { add([item], 0) }
        return result
    }

    /// A bookmark and every bookmark inside it.
    static func inside(_ id: UUID, _ bookmarks: [Bookmark]) -> Set<UUID> {
        var found: Set<UUID> = [id], next = [id]
        while let parent = next.popLast() {
            for child in bookmarks where child.parentID == parent && found.insert(child.id).inserted { next.append(child.id) }
        }
        return found
    }

    /// The list without one bookmark. Those inside it move up a level.
    static func removing(_ id: UUID, from bookmarks: [Bookmark]) -> [Bookmark] {
        let parent = bookmarks.first { $0.id == id }?.parentID
        return bookmarks.filter { $0.id != id }.map { item in
            var item = item
            if item.parentID == id { item.parentID = parent }
            return item
        }
    }

    static func canMove(_ id: UUID, to parent: UUID?, in bookmarks: [Bookmark]) -> Bool {
        guard bookmarks.contains(where: { $0.id == id }) else { return false }
        var next = parent, visited: Set<UUID> = [id]
        while let candidate = next {
            guard visited.insert(candidate).inserted,
                  let bookmark = bookmarks.first(where: { $0.id == candidate }) else { return false }
            next = bookmark.parentID
        }
        return true
    }

    private static let common = Set("about after again also been before being both could does doing each from have here into just more most much note notes only other over same should some such than that them then there these they this those through very want were what when where which while will with would your today tomorrow tonight yesterday morning afternoon evening night week weekend month year monday tuesday wednesday thursday friday saturday sunday time date need call email send start finish check bring meet meeting talk tell make take give look come good great back next last thing things stuff please remember remind".split(separator: " ").map(String.init))

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func words(in note: Note) -> [String] {
        words(([note.title, note.text] + note.tags).joined(separator: " "))
    }

    private static func terms(_ words: [String]) -> Set<String> {
        Set(words.filter { $0.count >= 4 && $0.contains(where: \.isLetter) && !common.contains($0) })
    }

    /// Bookmarks that fit the note, best first. A word counts for less when it is found under several bookmarks.
    /// The whole name in the note counts as one word, or two when the name has several.
    ///
    /// `sure` is stricter, for speaking up unasked. A bookmark with many notes holds many everyday words, so without
    /// its name in the note a word counts only when several of its notes use it, or one note shares three words.
    static func ranked(for note: Note, from notes: [Note], bookmarks: [Bookmark]) -> [(bookmark: Bookmark, score: Double, sure: Double)] {
        let all = Set(words(in: note)), query = terms(Array(all))
        var found = Dictionary(bookmarks.map { ($0.id, [terms(words($0.name)).intersection(query)]) }, uniquingKeysWith: { a, _ in a })
        for example in notes where example.id != note.id && example.saved && example.deleted == nil {
            guard let id = example.bookmarkID, found[id] != nil else { continue }
            found[id]?.append(terms(words(in: example)).intersection(query))
        }
        let pools = found.mapValues { $0.reduce(Set()) { $0.union($1) } }
        var spread = [String: Double]()
        for pool in pools.values { for word in pool { spread[word, default: 0] += 1 } }
        return tree(bookmarks).map(\.bookmark).map { item in
            let name = Set(words(item.name)), examples = found[item.id] ?? []
            // "To do" has no word that means something.
            let whole = !name.isEmpty && name.isSubset(of: all), named = whole && !terms(Array(name)).isEmpty
            func total(_ words: Set<String>) -> Double {
                // Words of the name are not counted twice.
                words.subtracting(whole ? name : []).reduce(!whole ? 0 : named && name.count > 1 ? 2 : 1) { $0 + 1 / (spread[$1] ?? 1) }
            }
            let shared = pools[item.id] ?? [], score = total(shared)
            if named { return (item, score, score >= 2 ? score : 0) }
            let firm = total(shared.filter { word in
                let using = examples.filter { $0.contains(word) }
                return using.count > 1 || using.contains { $0.count > 2 }
            })
            return (item, score, firm >= 3 ? firm : 0)
        }.enumerated().filter { $0.element.1 >= 1 }.sorted {
            $0.element.1 == $1.element.1 ? $0.offset < $1.offset : $0.element.1 > $1.element.1
        }.map(\.element)
    }

    /// Speaks up only for a clear winner: enough of the note fits, and no other bookmark comes close.
    static func suggestion(for note: Note, from notes: [Note], bookmarks: [Bookmark]) -> Bookmark? {
        guard note.bookmarkID == nil else { return nil }
        let ranked = ranked(for: note, from: notes, bookmarks: bookmarks)
        guard let best = ranked.max(by: { $0.sure < $1.sure }), best.sure > 0,
              best.sure >= Double(terms(words(in: note)).count) / 4,
              ranked.allSatisfy({ $0.bookmark.id == best.bookmark.id || best.sure >= $0.score * 2 }) else { return nil }
        return best.bookmark
    }
}

@MainActor private final class BookmarkMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, checked: Bool = false, accent: Accent? = nil, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
        if let accent { image = .swatch(accent.color) }
    }

    required init(coder: NSCoder) { fatalError("Not used") }
    @objc private func run() { handler() }
}

@MainActor private final class BookmarkNameField: NSTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        window?.performEdit(event) == true || super.performKeyEquivalent(with: event)
    }
}

@MainActor enum BookmarkMenus {
    /// Every bookmark is one click away. `likely` are the ones that fit the note, best first.
    static func choose(_ current: UUID?, in bookmarks: [Bookmark], likely: [Bookmark] = [],
                       assign: @escaping (Bookmark?) -> Void, save: @escaping ([Bookmark]) -> Void) -> NSMenu {
        let menu = NSMenu(title: "Bookmark")
        if !likely.isEmpty {
            menu.addItem(.sectionHeader(title: "Suggested"))
            for item in likely { menu.addItem(BookmarkMenuItem(item.name, accent: item.accent) { assign(item) }) }
            menu.addItem(.sectionHeader(title: "All Bookmarks"))
        }
        menu.addItem(BookmarkMenuItem("Unassigned", checked: current == nil) { assign(nil) })
        addTree(to: menu, in: bookmarks, current: current) { assign($0) }
        menu.addItem(.separator())
        menu.addItem(BookmarkMenuItem("New Bookmark…") {
            if let made = create(in: bookmarks, parent: nil, save: save) { assign(made) }
        })
        guard !bookmarks.isEmpty else { return menu }
        let edit = NSMenuItem(title: "Edit Bookmarks", action: nil, keyEquivalent: "")
        let list = NSMenu(title: "Edit Bookmarks")
        for (bookmark, depth) in Bookmark.tree(bookmarks) {
            let item = NSMenuItem(title: bookmark.name, action: nil, keyEquivalent: "")
            item.image = .swatch(bookmark.accent.color)
            item.indentationLevel = min(depth, 15)
            item.submenu = manage(bookmark.id, in: bookmarks, save: save)
            list.addItem(item)
        }
        edit.submenu = list
        menu.addItem(edit)
        return menu
    }

    static func manage(_ id: UUID, in bookmarks: [Bookmark], save: @escaping ([Bookmark]) -> Void) -> NSMenu {
        let menu = NSMenu(title: "Edit Bookmark")
        guard let bookmark = bookmarks.first(where: { $0.id == id }) else { return menu }
        menu.addItem(BookmarkMenuItem("Rename…") { rename(id, in: bookmarks, save: save) })
        let colors = NSMenu(title: "Color")
        for accent in Accent.allCases {
            colors.addItem(BookmarkMenuItem(accent.rawValue, checked: bookmark.accent == accent, accent: accent) {
                update(id, in: bookmarks, save: save) { $0.accent = accent }
            })
        }
        let color = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
        color.submenu = colors
        menu.addItem(color)
        let destinations = NSMenu(title: "Move To")
        destinations.addItem(BookmarkMenuItem("Top Level", checked: bookmark.parentID == nil) {
            update(id, in: bookmarks, save: save) { $0.parentID = nil }
        })
        let eligible = bookmarks.filter { Bookmark.canMove(id, to: $0.id, in: bookmarks) }
        addTree(to: destinations, in: eligible, current: bookmark.parentID) { parent in
            update(id, in: bookmarks, save: save) { $0.parentID = parent.id }
        }
        let move = NSMenuItem(title: "Move To", action: nil, keyEquivalent: "")
        move.submenu = destinations
        menu.addItem(move)
        menu.addItem(BookmarkMenuItem("New Bookmark Inside…") { create(in: bookmarks, parent: id, save: save) })
        menu.addItem(.separator())
        menu.addItem(BookmarkMenuItem("Delete…") {
            guard confirmDelete(bookmark) else { return }
            save(Bookmark.removing(id, from: bookmarks))
        })
        return menu
    }

    /// Replaced in tests, which cannot answer an alert.
    static var confirmDelete: (Bookmark) -> Bool = { bookmark in
        let alert = NSAlert()
        alert.messageText = "Delete the bookmark \u{201C}" + bookmark.name + "\u{201D}?"
        alert.informativeText = "Its notes are kept and become unassigned. Bookmarks inside it move up a level."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func rename(_ id: UUID, in bookmarks: [Bookmark], save: ([Bookmark]) -> Void) {
        guard let bookmark = bookmarks.first(where: { $0.id == id }),
              let name = askName("Rename Bookmark", initial: bookmark.name) else { return }
        update(id, in: bookmarks, save: save) { $0.name = name }
    }

    private static func addTree(to menu: NSMenu, in bookmarks: [Bookmark], current: UUID?,
                                select: @escaping (Bookmark) -> Void) {
        for (bookmark, depth) in Bookmark.tree(bookmarks) {
            let item = BookmarkMenuItem(bookmark.name, checked: current == bookmark.id, accent: bookmark.accent) {
                select(bookmark)
            }
            item.indentationLevel = min(depth, 15)
            menu.addItem(item)
        }
    }

    private static func update(_ id: UUID, in bookmarks: [Bookmark], save: ([Bookmark]) -> Void,
                               change: (inout Bookmark) -> Void) {
        var result = bookmarks
        guard let index = result.firstIndex(where: { $0.id == id }) else { return }
        change(&result[index])
        save(result)
    }

    @discardableResult static func create(in bookmarks: [Bookmark], parent: UUID?, save: ([Bookmark]) -> Void) -> Bookmark? {
        guard let name = askName("New Bookmark") else { return nil }
        let used = Set(bookmarks.map(\.accent))
        let accent = Accent.allCases.first { $0 != .lime && !used.contains($0) } ?? .lime
        let bookmark = Bookmark(name: name, accent: accent, parentID: parent)
        save(bookmarks + [bookmark])
        return bookmark
    }

    private static func askName(_ title: String, initial: String = "") -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = BookmarkNameField(frame: CGRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = initial
        field.placeholderString = "Name"
        field.setAccessibilityLabel("Bookmark Name")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}
