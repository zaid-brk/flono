import AppKit
import ImageIO

/// Notes containing every word of the query, in the order given. A word like #school looks at tags instead.
func matching(_ notes: [Note], _ query: String, _ pictures: (Note) -> String = { _ in "" }) -> [Note] {
    let words = query.split(whereSeparator: \.isWhitespace)
    return words.reduce(notes) { left, word in
        guard word.first == "#" else {
            return left.filter { $0.title.localizedStandardContains(word) || $0.text.localizedStandardContains(word)
                || pictures($0).localizedStandardContains(word) }
        }
        let tag = word.dropFirst()
        // Half a tag finds notes while typing. Once it is a whole tag, #art must not also show #article.
        let loose: String.CompareOptions = [.anchored, .caseInsensitive, .diacriticInsensitive]
        let whole = { (name: String) in name.compare(tag, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        let exact = notes.contains { $0.tags.contains(where: whole) }
        return left.filter { $0.tags.contains { exact ? whole($0) : tag.isEmpty || $0.range(of: tag, options: loose) != nil } }
    }
}

/// A floating list of notes. Type to filter, arrows to move, Return to open, Escape to go back.
/// It shows the saved notes, only the archived ones, or the recently deleted ones.
/// As Pull it is only a search field until something is typed. Return copies the answer and Command-Return opens the note.
final class NoteTable: NSTableView {
    var menuForRow: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let index = row(at: convert(event.locationInWindow, from: nil))
        return menuForRow?(index)
    }

    /// The pointer moved, or scrolling moved the notes under it. The arrow keys scroll without calling this.
    var hovered: ((Int) -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        point(event.locationInWindow)
    }

    func point(_ location: CGPoint) {
        let place = convert(location, from: nil), index = row(at: place)
        if index >= 0, visibleRect.contains(place) { hovered?(index) }
    }
}

final class NotesList: FloatingPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    enum Kind { case saved, archived, deleted, pull }
    private static let top: CGFloat = 50
    private static let row: CGFloat = 34
    /// With a line of the note under its title, while searching.
    private static let tallRow: CGFloat = 50
    /// With the answer above both, in Pull.
    private static let answerRow: CGFloat = 78
    private static let bottom: CGFloat = 8
    private static let maxRows = 8
    private static let footer: CGFloat = 36
    /// The bookmarks to filter by. After three lines they scroll.
    private static let chipRow: CGFloat = 26, chipRows = 3

    static func fullSize(_ kind: Kind) -> CGSize {
        CGSize(width: kind == .pull ? 440 : 360,
               height: top + row * CGFloat(maxRows) + bottom + (kind == .deleted ? footer : kind == .pull ? 0 : chipRow * CGFloat(chipRows) + 6))
    }

    let filter = NSTextField()
    let table = NoteTable()
    let emptyLabel = NSTextField(labelWithString: "")
    private(set) var chips = [Chip]()
    private let chipScroll = NSScrollView()
    let restoreButton = TabButton(), eraseButton = TabButton(), emptyButton = TabButton()
    private let scroll = NSScrollView(), line = NSBox()
    private var all = [Note]()
    private(set) var rows = [Row]()
    var shown: [Note] { rows.map(\.note) }
    private(set) var kind = Kind.saved
    /// What to point out in the notes shown.
    private(set) var words = [String]()
    /// The words in an image.
    var read: (UUID) -> String? = { _ in nil }
    var preview: (UUID) -> Data? = { _ in nil }
    var bookmarks = [Bookmark]()
    private let thumbnails = NSCache<NSUUID, NSImage>()
    /// Deleted notes are not in the index, so that list looks through its own notes.
    var search: ((String, [Note]) -> (rows: [Row], words: [String]))?
    var trash: Bool { kind == .deleted }
    private var filters: Bool { kind == .saved || kind == .archived }
    var choose: ((Row) -> Void)?
    /// Tests use their own, so they never touch the clipboard.
    var stillCurrent: ((Row) -> Bool)?
    var teach: ((String, Row?, Bool) -> Void)?
    var needsChoice = false
    let addAnswer = TabButton()
    var offerFolder = false
    var folderAction: ((Bool) -> Void)?
    let folderButton = TabButton(), skipButton = TabButton()
    var directPaste = false
    var targetField: PasteTarget?
    var clipboard = NSPasteboard.general
    var cancel: (() -> Void)?
    var deleteNote: ((UUID) -> Void)?

    func contextMenu(for row: Int) -> NSMenu? {
        guard rows.indices.contains(row) else { return nil }
        if kind == .pull {
            guard rows[row].answer != nil else { return nil }
            let menu = NSMenu()
            let item = menu.addItem(withTitle: rows[row].remembered ? "Edit Remembered Phrase…" : "Remember This Answer…",
                                    action: #selector(rememberPressed), keyEquivalent: "")
            item.target = self
            item.representedObject = rows[row]
            return menu
        }
        guard !trash else { return nil }
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "Delete Note", action: #selector(deletePressed), keyEquivalent: "")
        item.target = self
        item.representedObject = rows[row].note.id
        return menu
    }

    @objc private func rememberPressed(_ sender: NSMenuItem) {
        guard let row = sender.representedObject as? Row else { return }
        teach?(filter.stringValue, row, row.remembered)
    }

    @objc private func addPressed() {
        let row = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil
        teach?(filter.stringValue, row?.answer == nil ? nil : row, row?.remembered == true)
    }

    @objc private func deletePressed(_ item: NSMenuItem) {
        if let id = item.representedObject as? UUID { deleteNote?(id) }
    }

    var erase: (([Note]) -> Void)?

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.fullSize(.saved)))
        thumbnails.countLimit = 32
        delegate = self
        build()
    }

    private func build() {
        addAnswer.style("Add an answer", self, #selector(addPressed))
        addAnswer.isHidden = true
        surface.addSubview(addAnswer)
        folderButton.style("Choose screenshots folder…", self, #selector(folderPressed))
        skipButton.style("Skip", self, #selector(folderPressed))
        for button in [folderButton, skipButton] {
            button.isHidden = true
            surface.addSubview(button)
        }
        table.menuForRow = { [weak self] in self?.contextMenu(for: $0) }
        table.hovered = { [weak self] in self?.point(at: $0) }
        let bounds = surface.bounds
        filter.isBordered = false
        filter.drawsBackground = false
        filter.focusRingType = .none
        filter.font = .systemFont(ofSize: 15)
        filter.textColor = .labelColor
        filter.cell?.usesSingleLineMode = true
        filter.cell?.isScrollable = true
        filter.delegate = self
        filter.frame = CGRect(x: 18, y: bounds.height - 33, width: bounds.width - 36, height: 20)
        filter.autoresizingMask = [.minYMargin, .width]
        surface.addSubview(filter)

        line.frame = CGRect(x: 0, y: bounds.height - 45, width: bounds.width, height: 1)
        line.boxType = .separator
        line.autoresizingMask = [.minYMargin, .width]
        surface.addSubview(line)

        chipScroll.drawsBackground = false
        chipScroll.hasVerticalScroller = true
        chipScroll.autohidesScrollers = true
        chipScroll.scrollerStyle = .overlay
        chipScroll.documentView = Upright()
        surface.addSubview(chipScroll)

        table.addTableColumn(NSTableColumn(identifier: .init("note")))
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowHeight = Self.row
        // Typing must keep going to the filter.
        table.refusesFirstResponder = true
        table.allowsEmptySelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.doubleAction = #selector(doubleClicked)
        scroll.documentView = table
        // The notes move a moment after the scroll event, so this waits until they did.
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSScrollView.didLiveScrollNotification, object: scroll)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.frame = CGRect(x: 0, y: Self.bottom, width: bounds.width, height: bounds.height - Self.top - Self.bottom)
        surface.addSubview(scroll)
        table.sizeLastColumnToFit()

        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.frame = CGRect(x: 18, y: Self.bottom + 8, width: bounds.width - 36, height: 18)
        surface.addSubview(emptyLabel)

        restoreButton.style("Restore", self, #selector(restorePressed))
        eraseButton.style("Delete Permanently", self, #selector(erasePressed))
        emptyButton.style("Delete All", self, #selector(emptyPressed))
        restoreButton.setFrameOrigin(CGPoint(x: 12, y: 8))
        eraseButton.setFrameOrigin(CGPoint(x: restoreButton.frame.maxX + 8, y: 8))
        emptyButton.setFrameOrigin(CGPoint(x: bounds.width - 12 - emptyButton.frame.width, y: 8))
        [restoreButton, eraseButton, emptyButton].forEach(surface.addSubview)
        filter.nextKeyView = restoreButton
        restoreButton.nextKeyView = eraseButton
        eraseButton.nextKeyView = emptyButton
        emptyButton.nextKeyView = filter
    }

    func show(_ notes: [Note], _ kind: Kind, at frame: CGRect) {
        all = notes
        self.kind = kind
        let (name, hint, label) = switch kind {
        case .saved: ("Notes", "Find a note", "Saved notes")
        case .archived: ("Archived", "Find an archived note", "Archived notes")
        case .deleted: ("Recently Deleted", "Find a deleted note", "Recently deleted notes")
        case .pull: ("Pull", "Pull from your notes", "Answers")
        }
        title = name
        filter.placeholderAttributedString = NSAttributedString(string: hint, attributes: [
            .font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.secondaryLabelColor])
        filter.setAccessibilityLabel(hint)
        table.setAccessibilityLabel(label)
        filter.stringValue = ""
        setFrame(frame, display: false)
        layChips()
        refresh()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(filter)
        // Hints that there is more below.
        scroll.flashScrollers()
        chipScroll.flashScrollers()
    }

    // MARK: Filtering and moving

    func controlTextDidChange(_ notification: Notification) { refresh() }

    /// The bookmark a note counts under. One that is gone counts as none.
    private func bookmark(of note: Note) -> UUID? { note.bookmarkID.flatMap { id in bookmarks.contains { $0.id == id } ? id : nil } }

    /// One for each bookmark with notes in this list, its own or in bookmarks inside it, in the order of the library.
    private func layChips() {
        // Shift-Tab finds its way back through this.
        defer { filter.nextKeyView = chips.first ?? restoreButton }
        chips.forEach { $0.removeFromSuperview() }
        chips = []
        guard filters, let board = chipScroll.documentView else { return }
        // Archived notes show up here only in a search.
        let used = all.filter { kind != .saved || !$0.archived }.map(bookmark)
        let filed = Set(used.compactMap { $0 })
        for (item, _) in Bookmark.tree(bookmarks) {
            let inside = Bookmark.inside(item.id, bookmarks)
            if !inside.isDisjoint(with: filed) { chips.append(Chip(item.name, item.accent.color, inside)) }
        }
        if !chips.isEmpty, used.contains(nil) { chips.append(Chip("Unassigned", nil, [])) }
        // The first dot lines up with the ribbons below it.
        var x: CGFloat = 10, y: CGFloat = 0
        for (index, chip) in chips.enumerated() {
            if x > 10, x + chip.frame.width > surface.bounds.width - 10 { x = 10; y += Self.chipRow }
            chip.setFrameOrigin(CGPoint(x: x, y: y))
            x = chip.frame.maxX + 4
            chip.target = self
            chip.action = #selector(chipPressed)
            chip.nextKeyView = index + 1 < chips.count ? chips[index + 1] : filter
            board.addSubview(chip)
        }
        board.setFrameSize(CGSize(width: surface.bounds.width, height: chips.isEmpty ? 0 : y + Self.chipRow))
        board.scroll(.zero)
    }

    private var chipSpace: CGFloat {
        guard let last = chips.last else { return 0 }
        return min(last.frame.minY + Self.chipRow, Self.chipRow * CGFloat(Self.chipRows))
    }

    @objc private func chipPressed(_ chip: Chip) {
        for other in chips where other !== chip { other.state = .off }
        refresh()
    }

    /// The highlight follows the pointer. In the other lists, buttons below act on the selected row, and it would
    /// change on the way to them.
    private func point(at row: Int) {
        guard filters, row != table.selectedRow, rows.indices.contains(row) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        pointed = true
    }

    @objc private func scrolled() { table.point(pointer()) }
    /// Tests put the pointer where they need it.
    lazy var pointer: () -> CGPoint = { [unowned self] in mouseLocationOutsideOfEventStream }

    /// The pointer moved the highlight, not a key.
    private var pointed = false

    /// Answers can come a moment after the list opens. A row chosen with the arrow keys stays.
    func searchAgain() {
        if isVisible, !filter.stringValue.isEmpty, table.selectedRow <= 0 || pointed { refresh() }
    }

    @objc private func folderPressed(_ sender: NSButton) {
        offerFolder = false
        refresh()
        folderAction?(sender === skipButton)
    }

    func refreshScreenshots() {
        guard kind == .pull else { return }
        if !isVisible {
            rows.removeAll()
            table.reloadData()
            return
        }
        let id = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].note.id : nil
        refresh()
        if let id, let index = rows.firstIndex(where: { $0.note.id == id }) { select(index) }
    }

    private func refresh() {
        let chosen = chips.first { $0.state == .on }
        let searching = !filter.stringValue.allSatisfy(\.isWhitespace)
        // Before the search, which gives only a few answers.
        let scoped = all.filter { note in
            guard let chosen else { return true }
            return bookmark(of: note).map(chosen.bookmarks.contains) ?? chosen.bookmarks.isEmpty
        }
        let found = trash ? nil : search?(filter.stringValue, scoped)
        words = found?.words ?? []
        table.rowHeight = words.isEmpty && kind != .pull ? Self.row : Self.tallRow
        rows = kind == .pull && !searching ? [] : (found?.rows ?? matching(scoped, filter.stringValue).map { Row(note: $0) })
            .filter { kind != .saved || searching || !$0.note.archived }
        table.reloadData()
        emptyLabel.stringValue = if all.isEmpty {
            switch kind {
            case .saved, .pull: "No saved notes"
            case .archived: "Nothing archived"
            case .deleted: "Nothing deleted"
            }
        } else { searching || chosen != nil ? "No matches" : "Only archived notes" }
        // Pull waits for a question with nothing but its field.
        let offer = kind == .pull && !searching && offerFolder
        folderButton.isHidden = !offer
        skipButton.isHidden = !offer
        folderButton.setFrameOrigin(CGPoint(x: 12, y: 7))
        skipButton.setFrameOrigin(CGPoint(x: frame.width - skipButton.frame.width - 12, y: 7))
        if kind == .pull && searching { emptyLabel.stringValue = "No matches" }
        let waits = kind == .pull && !searching
        emptyLabel.isHidden = !shown.isEmpty || waits
        line.isHidden = waits
        scroll.isHidden = shown.isEmpty
        let buttons = trash && !all.isEmpty
        [restoreButton, eraseButton, emptyButton].forEach { $0.isHidden = !buttons }
        [restoreButton, eraseButton].forEach { $0.isEnabled = !shown.isEmpty }
        let teaching = kind == .pull && searching && teach != nil
        addAnswer.isHidden = !teaching
        if teaching { updateTeaching(rows.first) }
        let below = Self.bottom + (buttons || teaching ? Self.footer : 0)
        let tall = min(max(rows.map(height).reduce(0, +), Self.row), Self.row * CGFloat(Self.maxRows))
        let height = waits ? (offer ? 84 : 46) : Self.top + (chips.isEmpty ? 0 : chipSpace + 4) + tall + below
        setFrame(CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), display: true)
        scroll.frame = CGRect(x: 0, y: below, width: frame.width, height: tall)
        chipScroll.isHidden = chips.isEmpty
        chipScroll.frame = CGRect(x: 0, y: height - Self.top - chipSpace, width: frame.width, height: chipSpace)
        emptyLabel.setFrameOrigin(CGPoint(x: 18, y: below + 8))
        invalidateShadow()
        if !shown.isEmpty { select(0) } else if !waits { announce(emptyLabel.stringValue) }
    }

    private func updateTeaching(_ row: Row?) {
        guard !addAnswer.isHidden else { return }
        let title = row?.remembered == true ? "Edit remembered phrase…" : row?.answer == nil ? "Add an answer…" : "Remember this answer…"
        addAnswer.style((needsChoice ? "Choose again · " : "") + title, self, #selector(addPressed))
        addAnswer.setFrameOrigin(CGPoint(x: 12, y: 9))
    }

    private func select(_ row: Int) {
        guard shown.indices.contains(row) else { return }
        pointed = false
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        updateTeaching(rows[row])
        announce(describe(rows[row]))
    }

    /// Focus stays in the filter, so VoiceOver would not otherwise hear which note is selected.
    private func announce(_ words: String) {
        NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
            .announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(moveUp): select(table.selectedRow - 1)
        case #selector(moveDown): select(table.selectedRow + 1)
        case #selector(insertNewline):
            // Only an answer can be copied, never a line that is only close.
            if kind != .pull { pick(table.selectedRow) }
            else if directPaste, targetField != nil {
                guard validSelection(), let answer = rows[table.selectedRow].answer else { NSSound.beep(); return true }
                if targetField?.paste(answer) == true { cancel?() }
                else {
                    let selected = table.selectedRow
                    targetField = nil
                    table.reloadData()
                    select(max(0, selected))
                    announce("Field unavailable. Press Return again to copy.")
                }
            } else if directPaste, let key = NSApp.currentEvent, key.type == .keyDown, key.isARepeat {
                // Return is still held from a paste that failed. Copying takes a new press.
            } else if !copyAnswer() { NSSound.beep() }
        case #selector(cancelOperation): cancel?()
        case #selector(insertTab):
            if let first = chips.first { makeFirstResponder(first) }
            else if !addAnswer.isHidden { makeFirstResponder(addAnswer) }
            else if !folderButton.isHidden { makeFirstResponder(folderButton) }
            else if trash, !restoreButton.isHidden { makeFirstResponder(shown.isEmpty ? emptyButton : restoreButton) }
        case #selector(insertBacktab):
            if let last = chips.last { makeFirstResponder(last) }
            else if trash, !emptyButton.isHidden { makeFirstResponder(emptyButton) }
        default: return false
        }
        return true
    }

    // A single click on a deleted note only selects it, so the buttons have something to act on.
    @objc private func clicked() { if !trash { pick(table.clickedRow) } }
    @objc private func doubleClicked() { if trash { pick(table.clickedRow) } }

    @objc private func restorePressed() { pick(table.selectedRow) }
    @objc private func erasePressed() {
        if shown.indices.contains(table.selectedRow) { erase?([shown[table.selectedRow]]) }
    }
    /// Empties everything, including what the filter hides.
    @objc private func emptyPressed() { erase?(all) }

    // Escape while a button has focus.
    override func cancelOperation(_ sender: Any?) { cancel?() }

    private func pick(_ row: Int) {
        guard rows.indices.contains(row) else { return }
        if stillCurrent?(rows[row]) == false { refresh(); return }
        choose?(rows[row])
    }

    /// Copies the answer in the selected row and goes back, ready to paste.
    private var returnAction: String {
        guard directPaste else { return "↩ Copy" }
        return targetField != nil ? "↩ Paste" : "No field · ↩ Copy"
    }

    private func validSelection() -> Bool {
        guard rows.indices.contains(table.selectedRow) else { return false }
        if rows[table.selectedRow].screenshot?.available == false || stillCurrent?(rows[table.selectedRow]) == false { refresh(); return false }
        return true
    }

    private func copyAnswer() -> Bool {
        guard !trash, validSelection(),
              let answer = rows[table.selectedRow].answer else { return false }
        clipboard.clearContents()
        clipboard.setString(answer, forType: .string)
        announce("Copied")
        cancel?()
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           ["k", "w"].contains(event.charactersIgnoringModifiers) {
            cancel?()
            return true
        }
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers == "c",
           // Text selected in the filter comes first.
           filter.currentEditor()?.selectedRange.length ?? 0 == 0, copyAnswer() { return true }
        if kind == .pull, rows.indices.contains(table.selectedRow),
           captureSource(rows[table.selectedRow])?.handleShortcut(event) == true { return true }
        if kind == .pull, event.charactersIgnoringModifiers == "\r",
           event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            pick(table.selectedRow)
            return true
        }
        return performEdit(event) || super.performKeyEquivalent(with: event)
    }

    // Clicking anywhere else puts the list away.
    func windowDidResignKey(_ notification: Notification) {
        targetField = nil
        orderOut(nil)
    }

    // MARK: Rows

    private static let day: DateFormatter = {
        let format = DateFormatter()
        format.dateStyle = .medium
        format.doesRelativeDateFormatting = true
        return format
    }()

    private func detail(_ note: Note) -> String {
        if let days = note.daysLeft() { return days == 1 ? "1 day left" : "\(days) days left" }
        let date = note.modified, calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        // The formatter says Yesterday. The year matters only for older notes.
        if calendar.isDateInYesterday(date) || !calendar.isDate(date, equalTo: .now, toGranularity: .year) {
            return Self.day.string(from: date)
        }
        return date.formatted(.dateTime.day().month())
    }

    private func captureSource(_ row: Row) -> CaptureSource? {
        if let index = row.fact?.image, row.note.images.indices.contains(index) {
            return row.note.images[index].source ?? row.note.source
        }
        if row.fact == nil, let match = picture(of: words, in: row.note, read) {
            return row.note.images.first { $0.id == match.id }?.source ?? row.note.source
        }
        return row.note.source
    }

    /// The name of a note's bookmark. Pull has no room for it.
    private func filed(_ note: Note) -> String? {
        kind == .pull ? nil : bookmarks.first { $0.id == note.bookmarkID }?.name
    }

    private func describe(_ row: Row) -> String {
        let note = row.note
        var sourceInfo = [String]()
        if kind == .pull, let source = captureSource(row) {
            sourceInfo.append(source.detail)
            if source.link != nil { sourceInfo.append(source.openHint) }
        }
        // The answer is what was asked for, so it is heard first.
        return ((row.answer.map { [$0] } ?? []) + [note.displayHeading, filed(note).map { "Bookmark " + $0 } ?? note.accent.rawValue] + (note.pinned ? ["Pinned"] : []) + (note.archived ? ["Archived"] : [])
            + note.tags.map { "tag " + $0 } + [detail(note)] + sourceInfo
            + (row.answer != nil && kind != .pull ? ["Command C copies it"] : words.isEmpty ? []
                : [row.fact.map { excerpt(of: $0, isClosest: row.isClosest).line } ?? excerpt(of: note, words, read)].compactMap { $0 })
            + (kind != .pull ? [] : [row.answer == nil ? "Command Return opens it" : "\(returnAction), Command Return opens it"])).joined(separator: ", ")
    }

    private func height(_ row: Row) -> CGFloat {
        guard kind == .pull else { return table.rowHeight }
        return (row.answer != nil ? Self.answerRow : table.rowHeight) + (captureSource(row) == nil ? 0 : 20)
    }

    private func thumbnail(for row: Row) -> NSImageView? {
        let note = row.note
        let id: UUID
        if let fact = row.fact {
            guard let index = fact.image, note.images.indices.contains(index) else { return nil }
            id = note.images[index].id
        } else {
            guard let match = picture(of: words, in: note, read) else { return nil }
            id = match.id
        }
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        if let cached = thumbnails.object(forKey: id as NSUUID) {
            view.image = cached
        } else {
            guard let data = preview(id) else { return nil }
            // Each result owns its view. A late decode cannot overwrite a different match.
            DispatchQueue.global(qos: .userInitiated).async { [weak view, weak self] in
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                kCGImageSourceThumbnailMaxPixelSize: 160,
                                                kCGImageSourceShouldCacheImmediately: true]
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return }
                DispatchQueue.main.async { [weak view, weak self] in
                    guard let view else { return }
                    let image = NSImage(cgImage: thumbnail, size: .zero)
                    self?.thumbnails.setObject(image, forKey: id as NSUUID)
                    view.image = image
                }
            }
        }
        return view
    }

    private func markScreenshot(_ cell: NSTableCellView, start: inout CGFloat, height: CGFloat) {
        let icon = NSImageView(image: NSImage(systemSymbolName: "photo", accessibilityDescription: "Screenshot")!)
        icon.frame = CGRect(x: start, y: height / 2 - 9, width: 18, height: 18)
        cell.addSubview(icon)
        start += 24
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { height(rows[row]) }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ListRow() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let note = rows[row].note, isClosest = rows[row].isClosest, fact = rows[row].fact.map { excerpt(of: $0, isClosest: isClosest) }
        let line = fact?.line ?? (self.words.isEmpty ? nil : excerpt(of: note, self.words, read)), tall = height(rows[row])
        let cell = NSTableCellView(frame: CGRect(x: 0, y: 0, width: frame.width, height: tall))
        let source = kind == .pull ? captureSource(rows[row]) : nil
        var start: CGFloat = 36
        if source != nil, let image = thumbnail(for: rows[row]) {
            image.frame = CGRect(x: start, y: 8, width: 64, height: tall - 16)
            image.setAccessibilityElement(false)
            cell.addSubview(image)
            start = image.frame.maxX + 10
        }
        if let field = source?.line(compact: true) {
            field.frame = CGRect(x: start, y: 24, width: min(field.intrinsicContentSize.width + 4, cell.bounds.width - start - 18), height: 20)
            cell.addSubview(field)
        }
        if rows[row].screenshot != nil {
            markScreenshot(cell, start: &start, height: tall)
        }
        // The title and what sits beside it move up to make room for the line below.
        let middle = line == nil && kind != .pull ? tall / 2 : Self.tallRow - 16 + (source == nil ? 0 : 20)
        let mark = NSImageView(image: note.accent.bookmark)
        mark.frame = CGRect(x: 18, y: middle - 8, width: 8, height: 16)
        let date = NSTextField(labelWithString: detail(note))
        date.font = .systemFont(ofSize: 12)
        date.textColor = .secondaryLabelColor
        date.sizeToFit()
        date.setFrameOrigin(CGPoint(x: cell.bounds.width - 18 - date.frame.width, y: middle - date.frame.height / 2))
        var left = date.frame.minX, parts: [NSControl] = [mark, date]
        for (on, symbol) in [(note.archived, "archivebox"), (note.pinned, "pin.fill")] where on {
            let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!
                .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))!)
            icon.contentTintColor = .secondaryLabelColor
            icon.frame = CGRect(x: left - 20, y: middle - 10, width: 16, height: 20)
            left = icon.frame.minX
            parts.append(icon)
        }
        let screenshot = source != nil && !note.images.isEmpty && note.title.isEmpty && note.text.isEmpty
        let heading = screenshot ? (source?.app.map { "Screenshot from " + $0 } ?? "Screenshot") : note.displayHeading
        let words = NSMutableAttributedString(string: (rows[row].remembered ? "Remembered · " : "") + heading, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor])
        words.append(NSAttributedString(string: note.tags.map { "  #" + $0 }.joined(), attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]))
        // Styled text takes its line breaking from the text, not the label.
        let cut = NSMutableParagraphStyle()
        cut.lineBreakMode = .byTruncatingTail
        words.addAttribute(.paragraphStyle, value: cut, range: NSRange(location: 0, length: words.length))
        let name = NSTextField(labelWithAttributedString: words)
        parts.append(name)
        if let filed = filed(note) {
            let label = NSTextField(labelWithString: filed)
            label.font = .systemFont(ofSize: 12)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            label.sizeToFit()
            // The title goes first. A long bookmark name gets what is left, and always enough to recognize it.
            let room = left - 22 - start - ceil(name.intrinsicContentSize.width) - 4
            label.setFrameSize(CGSize(width: min(label.frame.width, max(room, 70)), height: label.frame.height))
            label.setFrameOrigin(CGPoint(x: left - 10 - label.frame.width, y: middle - label.frame.height / 2))
            left = label.frame.minX
            parts.append(label)
        }
        let height = name.intrinsicContentSize.height
        name.frame = CGRect(x: start, y: middle - height / 2, width: left - 12 - start, height: height)
        /// What the selected row can do, at the right end of a line.
        func hint(_ label: String, at middle: CGFloat) -> CGFloat {
            let key = NSTextField(labelWithString: label)
            key.font = .systemFont(ofSize: 12)
            key.textColor = .secondaryLabelColor
            key.sizeToFit()
            key.setFrameOrigin(CGPoint(x: cell.bounds.width - 18 - key.frame.width, y: middle - key.frame.height / 2))
            key.identifier = ListRow.key
            key.isHidden = tableView.selectedRow != row
            parts.append(key)
            return key.frame.minX - 12
        }
        var end = cell.bounds.width - 18
        if kind == .pull {
            end = hint("\u{2318}\u{21A9} Open", at: 16)
            if let answer = rows[row].answer {
                let value = NSTextField(labelWithString: answer)
                value.font = .systemFont(ofSize: 17, weight: .semibold)
                value.lineBreakMode = .byTruncatingMiddle
                let height = value.intrinsicContentSize.height
                value.frame = CGRect(x: start, y: tall - 20 - height / 2, width: hint(returnAction, at: tall - 20) - start, height: height)
                parts.append(value)
            }
        } else if fact?.answer != nil { end = hint("\u{2318}C", at: 16) }
        if let line {
            let styled = NSMutableAttributedString(string: line, attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: cut])
            for range in fact?.answer.map({ [$0] }) ?? matches(of: self.words, in: line) where range.upperBound <= styled.length {
                styled.addAttributes([.font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                                      .foregroundColor: NSColor.labelColor], range: range)
            }
            let passage = NSTextField(labelWithAttributedString: styled)
            let height = passage.intrinsicContentSize.height
            passage.frame = CGRect(x: start, y: 16 - height / 2, width: end - start, height: height)
            parts.append(passage)
        }
        // The row reads as one phrase.
        for part in parts {
            part.cell?.setAccessibilityElement(false)
            cell.addSubview(part)
        }
        cell.setAccessibilityElement(true)
        cell.setAccessibilityRole(.staticText)
        cell.setAccessibilityLabel(describe(rows[row]))
        return cell
    }
}

/// A quiet selection that stays the same whether or not the table has focus.
private final class ListRow: NSTableRowView {
    static let key = NSUserInterfaceItemIdentifier("key")

    override var isSelected: Bool {
        didSet { subviews.flatMap(\.subviews).filter { $0.identifier == Self.key }.forEach { $0.isHidden = !isSelected } }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 8, yRadius: 8).fill()
    }
}
