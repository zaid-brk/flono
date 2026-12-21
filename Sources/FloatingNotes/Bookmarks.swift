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

    private static let common = Set("about after again also been before being both could does doing each from have here into just more most much note notes only other over same should some such than that them then there these they this those through very want were what when where which while will with would your".split(separator: " ").map(String.init))

    private static func terms(in note: Note) -> Set<String> {
        let text = ([note.title, note.text] + note.tags).joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter {
            $0.count >= 4 && $0.contains(where: \.isLetter) && !common.contains($0)
        })
    }

    /// Compare with examples the user has actually assigned. A close rival or a single shared word is insufficient.
    static func suggestion(for note: Note, from notes: [Note], bookmarks: [Bookmark]) -> Bookmark? {
        guard note.bookmarkID == nil else { return nil }
        let query = terms(in: note)
        guard query.count >= 2 else { return nil }
        let available = Set(bookmarks.map(\.id))
        var scores = [UUID: Double]()
        for example in notes where example.id != note.id && example.saved && example.deleted == nil {
            guard let id = example.bookmarkID, available.contains(id) else { continue }
            let words = terms(in: example)
            let shared = query.intersection(words).count
            guard shared >= 2 else { continue }
            let score = Double(shared * 2) / Double(query.count + words.count)
            scores[id] = max(scores[id] ?? 0, score)
        }
        let ranked = scores.sorted { $0.value > $1.value }
        guard let best = ranked.first, best.value >= 0.55,
              ranked.count == 1 || best.value - ranked[1].value >= 0.2 else { return nil }
        return bookmarks.first { $0.id == best.key }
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
    static func choose(_ current: UUID?, in bookmarks: [Bookmark], assign: @escaping (Bookmark?) -> Void,
                       save: @escaping ([Bookmark]) -> Void) -> NSMenu {
        let menu = NSMenu(title: "Bookmark")
        menu.addItem(BookmarkMenuItem("Unassigned", checked: current == nil) { assign(nil) })
        menu.addItem(.separator())
        addTree(to: menu, parent: nil, in: bookmarks, current: current, visited: []) { assign($0) }
        if !bookmarks.isEmpty { menu.addItem(.separator()) }
        menu.addItem(BookmarkMenuItem("New Bookmark…") {
            if let made = create(in: bookmarks, parent: nil, save: save) { assign(made) }
        })
        let settings = NSMenuItem(title: "Manage Bookmarks", action: nil, keyEquivalent: "")
        settings.submenu = manage(current, in: bookmarks, save: save)
        menu.addItem(settings)
        return menu
    }

    static func manage(_ id: UUID?, in bookmarks: [Bookmark], save: @escaping ([Bookmark]) -> Void) -> NSMenu {
        let menu = NSMenu(title: "Manage Bookmarks")
        menu.addItem(BookmarkMenuItem("New Bookmark…") { _ = create(in: bookmarks, parent: nil, save: save) })
        guard let id, let bookmark = bookmarks.first(where: { $0.id == id }) else { return menu }
        menu.addItem(BookmarkMenuItem("New Child Bookmark…") { _ = create(in: bookmarks, parent: id, save: save) })
        menu.addItem(.separator())
        menu.addItem(BookmarkMenuItem("Rename…") {
            guard let name = askName("Rename Bookmark", initial: bookmark.name) else { return }
            update(id, in: bookmarks, save: save) { $0.name = name }
        })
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
        addTree(to: destinations, parent: nil, in: eligible, current: bookmark.parentID, visited: []) { parent in
            update(id, in: bookmarks, save: save) { $0.parentID = parent.id }
        }
        let move = NSMenuItem(title: "Move To", action: nil, keyEquivalent: "")
        move.submenu = destinations
        menu.addItem(move)
        return menu
    }

    private static func addTree(to menu: NSMenu, parent: UUID?, in bookmarks: [Bookmark], current: UUID?,
                                visited: Set<UUID>, select: @escaping (Bookmark) -> Void) {
        for bookmark in Bookmark.children(of: parent, in: bookmarks) where !visited.contains(bookmark.id) {
            let children = Bookmark.children(of: bookmark.id, in: bookmarks)
            if children.isEmpty {
                menu.addItem(BookmarkMenuItem(bookmark.name, checked: current == bookmark.id, accent: bookmark.accent) {
                    select(bookmark)
                })
            } else {
                let branch = NSMenuItem(title: bookmark.name, action: nil, keyEquivalent: "")
                branch.image = .swatch(bookmark.accent.color)
                branch.state = current == bookmark.id ? .on : .off
                let submenu = NSMenu(title: bookmark.name)
                submenu.addItem(BookmarkMenuItem(bookmark.name, checked: current == bookmark.id, accent: bookmark.accent) {
                    select(bookmark)
                })
                submenu.addItem(.separator())
                addTree(to: submenu, parent: bookmark.id, in: bookmarks, current: current,
                        visited: visited.union([bookmark.id]), select: select)
                branch.submenu = submenu
                menu.addItem(branch)
            }
        }
    }

    private static func update(_ id: UUID, in bookmarks: [Bookmark], save: ([Bookmark]) -> Void,
                               change: (inout Bookmark) -> Void) {
        var result = bookmarks
        guard let index = result.firstIndex(where: { $0.id == id }) else { return }
        change(&result[index])
        save(result)
    }

    private static func create(in bookmarks: [Bookmark], parent: UUID?, save: ([Bookmark]) -> Void) -> Bookmark? {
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
