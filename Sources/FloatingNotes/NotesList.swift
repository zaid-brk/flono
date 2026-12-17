import AppKit

/// Notes containing every word of the query, in the order given.
func matching(_ notes: [Note], _ query: String) -> [Note] {
    let words = query.split(whereSeparator: \.isWhitespace)
    return notes.filter { note in
        words.allSatisfy { note.title.localizedStandardContains($0) || note.text.localizedStandardContains($0) }
    }
}

/// The floating list of saved notes. Type to filter, arrows to move, Return to open, Escape to go back.
final class NotesList: NSPanel, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    override var canBecomeKey: Bool { true }

    private static let top: CGFloat = 50
    private static let row: CGFloat = 34
    private static let bottom: CGFloat = 8
    private static let maxRows = 8
    static let fullSize = CGSize(width: 360, height: top + row * CGFloat(maxRows) + bottom)

    let filter = NSTextField()
    let table = NSTableView()
    let emptyLabel = NSTextField(labelWithString: "")
    let backdrop = Backdrop()
    private let scroll = NSScrollView()
    private var all = [Note]()
    private(set) var shown = [Note]()
    var choose: ((Note) -> Void)?
    var cancel: (() -> Void)?

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: Self.fullSize), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "Notes"
        isReleasedWhenClosed = false
        delegate = self
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        build()
    }

    private func build() {
        let bounds = CGRect(origin: .zero, size: frame.size)
        let surface = Surface(frame: bounds)
        contentView = surface
        backdrop.frame = bounds
        backdrop.autoresizingMask = [.width, .height]
        surface.addSubview(backdrop)

        filter.isBordered = false
        filter.drawsBackground = false
        filter.focusRingType = .none
        filter.font = .systemFont(ofSize: 15)
        filter.textColor = .labelColor
        filter.placeholderAttributedString = NSAttributedString(string: "Find a note", attributes: [
            .font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.secondaryLabelColor])
        filter.cell?.usesSingleLineMode = true
        filter.cell?.isScrollable = true
        filter.delegate = self
        filter.setAccessibilityLabel("Find a note")
        filter.frame = CGRect(x: 18, y: bounds.height - 33, width: bounds.width - 36, height: 20)
        filter.autoresizingMask = [.minYMargin]
        surface.addSubview(filter)

        let line = NSBox(frame: CGRect(x: 0, y: bounds.height - 45, width: bounds.width, height: 1))
        line.boxType = .separator
        line.autoresizingMask = [.minYMargin]
        surface.addSubview(line)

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
        table.setAccessibilityLabel("Saved notes")
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.frame = CGRect(x: 0, y: Self.bottom, width: bounds.width, height: bounds.height - Self.top - Self.bottom)
        scroll.autoresizingMask = [.height]
        surface.addSubview(scroll)
        table.sizeLastColumnToFit()

        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.frame = CGRect(x: 18, y: Self.bottom + 8, width: bounds.width - 36, height: 18)
        surface.addSubview(emptyLabel)
    }

    func show(_ notes: [Note], at frame: CGRect) {
        all = notes
        filter.stringValue = ""
        setFrame(frame, display: false)
        refresh()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(filter)
        // Hints that there is more below.
        scroll.flashScrollers()
    }

    // MARK: Filtering and moving

    func controlTextDidChange(_ notification: Notification) { refresh() }

    private func refresh() {
        shown = matching(all, filter.stringValue)
        table.reloadData()
        emptyLabel.stringValue = all.isEmpty ? "No saved notes" : "No matches"
        emptyLabel.isHidden = !shown.isEmpty
        scroll.isHidden = shown.isEmpty
        let height = Self.top + Self.row * CGFloat(min(max(shown.count, 1), Self.maxRows)) + Self.bottom
        setFrame(CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), display: true)
        invalidateShadow()
        if shown.isEmpty { announce(emptyLabel.stringValue) } else { select(0) }
    }

    private func select(_ row: Int) {
        guard shown.indices.contains(row) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        announce(describe(shown[row]))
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
        case #selector(insertNewline): pick(table.selectedRow)
        case #selector(cancelOperation): cancel?()
        case #selector(insertTab), #selector(insertBacktab): break
        default: return false
        }
        return true
    }

    @objc private func clicked() { pick(table.clickedRow) }

    private func pick(_ row: Int) {
        if shown.indices.contains(row) { choose?(shown[row]) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           ["k", "w"].contains(event.charactersIgnoringModifiers) {
            cancel?()
            return true
        }
        return performEdit(event) || super.performKeyEquivalent(with: event)
    }

    // Clicking anywhere else puts the list away.
    func windowDidResignKey(_ notification: Notification) { orderOut(nil) }

    // MARK: Rows

    private static let day: DateFormatter = {
        let format = DateFormatter()
        format.dateStyle = .medium
        format.doesRelativeDateFormatting = true
        return format
    }()

    private func edited(_ note: Note) -> String {
        let date = note.modified, calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        // The formatter says Yesterday. The year matters only for older notes.
        if calendar.isDateInYesterday(date) || !calendar.isDate(date, equalTo: .now, toGranularity: .year) {
            return Self.day.string(from: date)
        }
        return date.formatted(.dateTime.day().month())
    }

    private func describe(_ note: Note) -> String {
        [note.heading, note.accent.rawValue, edited(note)].joined(separator: ", ")
    }

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ListRow() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let note = shown[row]
        let cell = NSTableCellView(frame: CGRect(x: 0, y: 0, width: Self.fullSize.width, height: Self.row))
        let mark = NSImageView(image: note.accent.bookmark)
        mark.frame = CGRect(x: 18, y: 9, width: 8, height: 16)
        let date = NSTextField(labelWithString: edited(note))
        date.font = .systemFont(ofSize: 12)
        date.textColor = .secondaryLabelColor
        date.sizeToFit()
        date.setFrameOrigin(CGPoint(x: cell.bounds.width - 18 - date.frame.width, y: (Self.row - date.frame.height) / 2))
        let name = NSTextField(labelWithString: note.heading)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.textColor = .labelColor
        name.lineBreakMode = .byTruncatingTail
        let height = name.intrinsicContentSize.height
        name.frame = CGRect(x: 36, y: (Self.row - height) / 2, width: date.frame.minX - 12 - 36, height: height)
        // The row reads as one phrase.
        for part in [mark, name, date] as [NSControl] {
            part.cell?.setAccessibilityElement(false)
            cell.addSubview(part)
        }
        cell.setAccessibilityElement(true)
        cell.setAccessibilityRole(.staticText)
        cell.setAccessibilityLabel(describe(note))
        return cell
    }
}

/// A quiet selection that stays the same whether or not the table has focus.
private final class ListRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 8, yRadius: 8).fill()
    }
}
