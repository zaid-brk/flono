import AppKit

private final class BookmarkRow: NSObject {
    let bookmark: Bookmark?
    var children = [BookmarkRow]()
    var id: UUID? { bookmark?.id }

    init(_ bookmark: Bookmark? = nil) {
        self.bookmark = bookmark
    }
}

private final class BookmarkOutline: NSOutlineView {
    var menuForRow: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        menuForRow?(row(at: convert(event.locationInWindow, from: nil)))
    }
}

private final class NotesTable: NSTableView {
    var menuForRow: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        menuForRow?(row(at: convert(event.locationInWindow, from: nil)))
    }
}

private final class LibraryPanes: NSView {
    let preferredWidths: [CGFloat] = [220, 300, 0]

    override func layout() {
        super.layout()
        let visible = subviews.enumerated().filter { !$0.element.isHidden }
        let browserWidth = visible.reduce(CGFloat(0)) { $0 + preferredWidths[$1.offset] }
        // Leave room for the editor at the window's minimum size.
        let reserved: CGFloat = visible.contains(where: { $0.offset == 2 }) ? 320 : 0
        let scale = browserWidth > 0 ? min(1, max(0, bounds.width - reserved) / browserWidth) : 1
        var remaining = bounds.width
        var x: CGFloat = 0
        for (position, entry) in visible.enumerated() {
            let (index, pane) = entry
            let width = position == visible.count - 1 ? remaining : min(preferredWidths[index] * scale, remaining)
            pane.frame = CGRect(x: x, y: 0, width: width, height: bounds.height)
            remaining -= width
            x += width
        }
    }
}

/// The main library keeps its browser controls outside the existing note editor.
@MainActor
final class LibraryWindow: NSWindow, NSWindowDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate,
                           NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let editorHost = NSView()
    var onSelect: ((UUID?) -> Void)?
    var onNew: ((UUID?) -> Void)?
    var onPopOut: (() -> Void)?
    var onBookmarkMenu: ((UUID) -> NSMenu)?
    var onNewBookmark: (() -> Void)?
    var onRenameBookmark: ((UUID) -> Void)?
    var onNoteMenu: ((Note) -> NSMenu?)?
    /// A note was dropped on a bookmark.
    var onFile: ((_ note: UUID, _ bookmark: UUID) -> Void)?
    static let noteType = NSPasteboard.PasteboardType("com.zaidbrk.FloatingNotes.note")
    var onClose: (() -> Void)?
    var didFocus: (() -> Void)?
    var canClose: (() -> Bool)?
    var editorShortcut: ((NSEvent) -> Bool)?
    /// Notes that fit the query, best first. Without words they keep the order they came in.
    var find: (String, [Note]) -> [Note] = { matching($1, $0) }

    private(set) var selectedBookmarkID: UUID?
    private(set) var selectedNoteID: UUID?
    private(set) var visibleNotes = [Note]()

    private let panes = LibraryPanes()
    private let bookmarkPane = NSView(), notesPane = NSView(), editorPane = NSView()
    private let outline = BookmarkOutline()
    private let table = NotesTable()
    let search = NSSearchField()
    private let notesHeading = NSTextField(labelWithString: "All Notes")
    private let emptyNotes = NSTextField(labelWithString: "No notes")
    private let emptyEditor = NSTextField(labelWithString: "Select a note")
    private var toggles = [NSButton]()
    private let popOut = NSButton()
    private var roots = [BookmarkRow]()
    private var bookmarkRows = [UUID: BookmarkRow]()
    private var lastBookmarks: [Bookmark]?
    private var allNotes = [Note]()
    private var updating = false

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 1080, height: 700),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable],
                   backing: .buffered, defer: false)
        title = "Flono Library"
        minSize = CGSize(width: 720, height: 460)
        isReleasedWhenClosed = false
        delegate = self
        center()
        build()
    }

    private func build() {
        let root = NSView(frame: CGRect(origin: .zero, size: contentRect(forFrameRect: frame).size))
        contentView = root
        backgroundColor = .windowBackgroundColor

        let toolbar = NSStackView()
        toolbar.orientation = .horizontal
        toolbar.spacing = 8
        let labels = ["Bookmarks", "Notes", "Editor"]
        let symbols = ["sidebar.leading", "list.bullet", "doc.text"]
        for index in labels.indices {
            let button = NSButton()
            configure(button, symbol: symbols[index], label: "Show or hide " + labels[index],
                      action: #selector(togglePane(_:)))
            button.setButtonType(.toggle)
            button.state = .on
            button.tag = index
            toolbar.addArrangedSubview(button)
            toggles.append(button)
        }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        toolbar.addArrangedSubview(spacer)
        configure(popOut, symbol: "arrow.up.right.square", label: "Pop Out Note", action: #selector(popOutPressed))
        popOut.isEnabled = false
        toolbar.addArrangedSubview(popOut)
        root.addSubview(toolbar)

        let rule = NSBox()
        rule.boxType = .separator
        root.addSubview(rule)
        panes.frame = CGRect(x: 0, y: 0, width: root.bounds.width, height: root.bounds.height - 49)
        root.addSubview(panes)
        for pane in [bookmarkPane, notesPane, editorPane] {
            panes.addSubview(pane)
        }
        // Give each pane its initial frame before adding constraints to its controls.
        panes.layout()

        toolbar.translatesAutoresizingMaskIntoConstraints = false
        rule.translatesAutoresizingMaskIntoConstraints = false
        panes.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 9),
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            toolbar.heightAnchor.constraint(equalToConstant: 30),
            rule.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 9),
            rule.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            panes.topAnchor.constraint(equalTo: rule.bottomAnchor),
            panes.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            panes.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            panes.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        buildBookmarks()
        buildNotes()
        buildEditor()
        // The first note may be embedded before the window is ordered front.
        root.layoutSubtreeIfNeeded()
    }

    private func configure(_ button: NSButton, symbol: String, label: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.imagePosition = .imageOnly
        button.bezelStyle = .texturedRounded
        button.target = self
        button.action = action
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 32).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
    }

    private func addRule(to pane: NSView) {
        let rule = NSBox()
        rule.boxType = .custom
        rule.borderWidth = 0
        rule.fillColor = .separatorColor
        rule.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(rule)
        NSLayoutConstraint.activate([
            rule.widthAnchor.constraint(equalToConstant: 1),
            rule.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            rule.topAnchor.constraint(equalTo: pane.topAnchor),
            rule.bottomAnchor.constraint(equalTo: pane.bottomAnchor)
        ])
    }

    private func heading(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    private func setup(_ table: NSTableView, in pane: NSView, below controls: NSView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        table.backgroundColor = .clear
        table.headerView = nil
        table.selectionHighlightStyle = .regular
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.intercellSpacing = CGSize(width: 0, height: 1)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("content"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        if let outline = table as? NSOutlineView { outline.outlineTableColumn = column }
        scroll.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -5),
            scroll.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: -6)
        ])
        return scroll
    }

    private func header(_ controls: [NSView], in pane: NSView) -> NSStackView {
        let stack = NSStackView(views: controls)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: pane.topAnchor, constant: 12),
            stack.heightAnchor.constraint(equalToConstant: 30)
        ])
        return stack
    }

    private func buildBookmarks() {
        let add = NSButton()
        configure(add, symbol: "plus", label: "New Bookmark", action: #selector(newBookmark))
        let label = heading("Bookmarks")
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = header([label, add], in: bookmarkPane)
        outline.indentationPerLevel = 15
        outline.rowHeight = 29
        outline.setAccessibilityLabel("Bookmarks")
        outline.dataSource = self
        outline.delegate = self
        outline.menuForRow = { [weak self] index in
            guard let self, index >= 0, let row = self.outline.item(atRow: index) as? BookmarkRow,
                  let id = row.id else { return nil }
            return self.onBookmarkMenu?(id)
        }
        outline.target = self
        outline.doubleAction = #selector(renameClicked)
        outline.registerForDraggedTypes([Self.noteType])
        _ = setup(outline, in: bookmarkPane, below: controls)
        addRule(to: bookmarkPane)
    }

    private func buildNotes() {
        let add = NSButton()
        configure(add, symbol: "square.and.pencil", label: "New Note", action: #selector(newNote))
        notesHeading.font = .systemFont(ofSize: 13, weight: .semibold)
        notesHeading.lineBreakMode = .byTruncatingTail
        notesHeading.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = header([notesHeading, add], in: notesPane)
        search.placeholderString = "Search notes"
        search.setAccessibilityLabel("Search notes")
        search.delegate = self
        search.translatesAutoresizingMaskIntoConstraints = false
        notesPane.addSubview(search)
        NSLayoutConstraint.activate([
            search.leadingAnchor.constraint(equalTo: notesPane.leadingAnchor, constant: 12),
            search.trailingAnchor.constraint(equalTo: notesPane.trailingAnchor, constant: -12),
            search.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 6)
        ])
        table.rowHeight = 68
        table.setAccessibilityLabel("Notes")
        table.dataSource = self
        table.delegate = self
        table.menuForRow = { [weak self] row in
            guard let self, self.visibleNotes.indices.contains(row) else { return nil }
            return self.onNoteMenu?(self.visibleNotes[row])
        }
        let scroll = setup(table, in: notesPane, below: search)
        centered(emptyNotes, in: notesPane, relativeTo: scroll)
        addRule(to: notesPane)
    }

    private func centered(_ label: NSTextField, in pane: NSView, relativeTo area: NSView) {
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 13)
        label.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: area.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: area.centerYAnchor)
        ])
    }

    private func buildEditor() {
        editorHost.translatesAutoresizingMaskIntoConstraints = false
        editorPane.addSubview(editorHost)
        NSLayoutConstraint.activate([
            editorHost.topAnchor.constraint(equalTo: editorPane.topAnchor),
            editorHost.leadingAnchor.constraint(equalTo: editorPane.leadingAnchor),
            editorHost.trailingAnchor.constraint(equalTo: editorPane.trailingAnchor),
            editorHost.bottomAnchor.constraint(equalTo: editorPane.bottomAnchor)
        ])
        centered(emptyEditor, in: editorPane, relativeTo: editorPane)
    }

    @objc private func togglePane(_ sender: NSButton) {
        let pane = [bookmarkPane, notesPane, editorPane][sender.tag]
        pane.isHidden = sender.state != .on
        panes.needsLayout = true
    }

    @objc private func newBookmark() { onNewBookmark?() }

    @objc private func renameClicked() {
        guard outline.clickedRow >= 0, let id = (outline.item(atRow: outline.clickedRow) as? BookmarkRow)?.id else { return }
        onRenameBookmark?(id)
    }

    private func revealEditor() {
        editorPane.isHidden = false
        toggles[2].state = .on
        panes.needsLayout = true
        contentView?.layoutSubtreeIfNeeded()
    }

    @objc private func newNote() {
        revealEditor()
        if !search.stringValue.isEmpty {
            search.stringValue = ""
            filterNotes(selected: selectedNoteID, notify: false)
        }
        onNew?(selectedBookmarkID)
    }

    @objc private func popOutPressed() { onPopOut?() }

    func refresh(notes: [Note], bookmarks: [Bookmark], selected: UUID?) {
        allNotes = notes
        if lastBookmarks != bookmarks {
            updating = true
            rebuildBookmarks(bookmarks)
            lastBookmarks = bookmarks
            updating = false
        }
        filterNotes(selected: selected, notify: false)
    }

    private func rebuildBookmarks(_ bookmarks: [Bookmark]) {
        let expanded = Set(bookmarkRows.values.filter { outline.isItemExpanded($0) }.compactMap(\.id))
        let previous = Set(bookmarkRows.keys)
        bookmarkRows = Dictionary(uniqueKeysWithValues: bookmarks.map { ($0.id, BookmarkRow($0)) })
        roots = [BookmarkRow()]
        for bookmark in bookmarks.sorted(by: {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }) {
            guard let row = bookmarkRows[bookmark.id] else { continue }
            if let parent = bookmark.parentID.flatMap({ bookmarkRows[$0] }), parent !== row {
                parent.children.append(row)
            } else {
                roots.append(row)
            }
        }
        if let selectedBookmarkID, bookmarkRows[selectedBookmarkID] == nil {
            self.selectedBookmarkID = nil
        }
        outline.reloadData()
        func expand(_ rows: [BookmarkRow]) {
            for row in rows {
                if let id = row.id, expanded.contains(id) || !previous.contains(id) {
                    outline.expandItem(row)
                }
                expand(row.children)
            }
        }
        expand(roots)
        let selection = selectedBookmarkID.flatMap { bookmarkRows[$0] } ?? roots[0]
        let index = outline.row(forItem: selection)
        if index >= 0 { outline.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false) }
        notesHeading.stringValue = selection.bookmark?.name ?? "All Notes"
    }

    private func filterNotes(selected: UUID?, notify: Bool) {
        var scope = Set<UUID>()
        if let selectedBookmarkID, let root = bookmarkRows[selectedBookmarkID] {
            func add(_ row: BookmarkRow) {
                guard let id = row.id, scope.insert(id).inserted else { return }
                row.children.forEach(add)
            }
            add(root)
        }
        let scoped = allNotes.filter { note in
            note.deleted == nil && (selectedBookmarkID == nil || note.bookmarkID.map { scope.contains($0) } == true)
        }.sorted { first, second in
            if first.pinned != second.pinned { return first.pinned }
            return first.modified > second.modified
        }
        let searching = !search.stringValue.allSatisfy(\.isWhitespace)
        let found = find(search.stringValue, scoped)
        visibleNotes = found.filter { searching || !$0.archived }
        emptyNotes.stringValue = searching ? "No matching notes" : found.isEmpty ? "No notes" : "Only archived notes"
        updating = true
        table.reloadData()
        if let selected, let row = visibleNotes.firstIndex(where: { $0.id == selected }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            selectedNoteID = selected
        } else {
            table.deselectAll(nil)
            // The owner may have refused to close an editor after a filter changed.
            selectedNoteID = notify ? nil : selected
        }
        updating = false
        updateEmptyState()
        if notify && selected != nil && selectedNoteID == nil { onSelect?(nil) }
    }

    private func updateEmptyState() {
        emptyNotes.isHidden = !visibleNotes.isEmpty
        emptyEditor.isHidden = selectedNoteID != nil
        popOut.isEnabled = selectedNoteID != nil
    }

    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSSearchField === search else { return }
        filterNotes(selected: selectedNoteID, notify: true)
    }

    // MARK: Bookmark tree

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? BookmarkRow)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? BookmarkRow)?.children ?? roots)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? BookmarkRow)?.children.isEmpty == false
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let row = item as? BookmarkRow else { return nil }
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: row.bookmark?.name ?? "All Notes")
        label.lineBreakMode = .byTruncatingTail
        label.font = .systemFont(ofSize: 13)
        let image = NSImageView(image: NSImage(systemSymbolName: row.id == nil ? "tray.full" : "bookmark.fill",
                                               accessibilityDescription: nil)!)
        image.contentTintColor = row.bookmark?.accent.color ?? .secondaryLabelColor
        image.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(image)
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 3),
            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 16),
            image.heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !updating, outline.selectedRow >= 0,
              let row = outline.item(atRow: outline.selectedRow) as? BookmarkRow else { return }
        selectedBookmarkID = row.id
        notesHeading.stringValue = row.bookmark?.name ?? "All Notes"
        filterNotes(selected: selectedNoteID, notify: true)
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
                     proposedChildIndex index: Int) -> NSDragOperation {
        index == NSOutlineViewDropOnItemIndex && (item as? BookmarkRow)?.id != nil && draggedNote(info) != nil ? .move : []
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let id = (item as? BookmarkRow)?.id, let note = draggedNote(info) else { return false }
        onFile?(note, id)
        return true
    }

    private func draggedNote(_ info: NSDraggingInfo) -> UUID? {
        info.draggingPasteboard.string(forType: Self.noteType).flatMap(UUID.init)
    }

    // MARK: Notes

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard visibleNotes.indices.contains(row) else { return nil }
        let item = NSPasteboardItem()
        item.setString(visibleNotes[row].id.uuidString, forType: Self.noteType)
        return item
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visibleNotes.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard visibleNotes.indices.contains(row) else { return nil }
        let note = visibleNotes[row]
        let cell = NSTableCellView()
        let ribbon = NSBox()
        ribbon.boxType = .custom
        ribbon.borderWidth = 0
        ribbon.fillColor = note.accent.color
        ribbon.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(ribbon)

        let title = NSTextField(labelWithString: note.displayHeading)
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        cell.textField = title
        let filed = note.bookmarkID.flatMap { bookmarkRows[$0]?.bookmark?.name }
        let date = NSTextField(labelWithString: note.modified.formatted(date: .abbreviated, time: .shortened)
            + (filed.map { "  " + $0 } ?? ""))
        date.lineBreakMode = .byTruncatingTail
        date.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        date.textColor = .secondaryLabelColor
        let preview = note.text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let summary = NSTextField(labelWithString: String(preview.prefix(160)))
        summary.font = .systemFont(ofSize: 12)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingTail

        let labels = NSStackView(views: [title, summary, date])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 3
        labels.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(labels)
        NSLayoutConstraint.activate([
            ribbon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 5),
            ribbon.widthAnchor.constraint(equalToConstant: 3),
            ribbon.topAnchor.constraint(equalTo: cell.topAnchor, constant: 9),
            ribbon.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -9),
            labels.leadingAnchor.constraint(equalTo: ribbon.trailingAnchor, constant: 9),
            labels.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            labels.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            title.widthAnchor.constraint(lessThanOrEqualTo: labels.widthAnchor),
            summary.widthAnchor.constraint(lessThanOrEqualTo: labels.widthAnchor),
            date.widthAnchor.constraint(lessThanOrEqualTo: labels.widthAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updating else { return }
        let row = table.selectedRow
        let id = visibleNotes.indices.contains(row) ? visibleNotes[row].id : nil
        guard id != selectedNoteID else { return }
        selectedNoteID = id
        if id != nil { revealEditor() }
        updateEmptyState()
        onSelect?(id)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == .command {
            switch event.charactersIgnoringModifiers {
            case "n": newNote(); return true
            case "w": performClose(nil); return true
            case "f":
                notesPane.isHidden = false
                panes.needsLayout = true
                toggles[1].state = .on
                makeFirstResponder(search)
                return true
            default: break
            }
        }
        if performEdit(event) { return true }
        if let view = firstResponder as? NSView, view.isDescendant(of: editorHost),
           editorShortcut?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { canClose?() ?? true }
    func windowDidBecomeKey(_ notification: Notification) { didFocus?() }
    func windowWillClose(_ notification: Notification) { onClose?() }
}
