import AppKit

final class Panel: FloatingPanel, NSTextViewDelegate, NSTextFieldDelegate, NSWindowDelegate, NSMenuDelegate {
    static let defaultSize = CGSize(width: 400, height: 440)
    static let strip = CGSize(width: 240, height: 44)
    private static let inset: CGFloat = 24

    let editor = Editor()
    let titleField = NSTextField()
    private let sourceLine: NSControl?
    let header = Header()
    private let page = NSView()
    private let scroll = NSScrollView()
    private let stripLabel = NSTextField(labelWithString: "")
    let ribbon = Ribbon()
    let closeButton = QuietButton()
    let listButton = QuietButton()
    /// The next reminder of this note. Click it to change that one.
    let bell = TabButton()
    private let stripDue = NSTextField(labelWithString: "")

    private(set) var note: Note
    private let store: Store
    weak var owner: App?
    private var pendingSuggestion: Task<Void, Never>?
    private var offered: Bookmark?
    private let suggestion = NSButton()
    private let dismiss = NSButton()
    let recordButton = NSButton()
    var recording: Meeting?
    enum CloseChoice { case save, discard, cancel }
    var askBeforeClosing: () -> CloseChoice = {
        let alert = NSAlert()
        alert.messageText = "Save this note?"
        for label in ["Save", "Discard", "Cancel"] { alert.addButton(withTitle: label) }
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .discard
        default: return .cancel
        }
    }
    var askForTags: () -> String = {
        let alert = NSAlert()
        alert.messageText = "New tag"
        for label in ["Add", "Cancel"] { alert.addButton(withTitle: label) }
        let field = AlertField(frame: CGRect(x: 0, y: 0, width: 220, height: 24))
        field.setAccessibilityLabel("Tag")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : ""
    }
    /// Every tag in use, to choose from.
    var knownTags: () -> [String] = { [] }
    /// After a pin, tag or archive change.
    var didFile: (() -> Void)?
    var didFocus: (() -> Void)?
    var didClose: (() -> Void)?
    var openList: (() -> Void)?
    var openCheatSheet: (() -> Void)?
    /// Moves to the search field of the cheat sheet, if that is open.
    var searchCheatSheet: (() -> Bool)?
    var didDelete: ((Note) -> Void)?
    var restore: ((Note) -> Void)?
    /// Asks for the time of a reminder, for the note or for one of its items.
    var askForReminder: ((UUID?) -> Void)?
    var report: ((Error) -> Void)?
    /// Keeps an expanding note on screen.
    var fit: (CGRect) -> CGRect = { $0 }
    var reduceMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var reduceTransparency = { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    private var pending: Timer?
    /// The body keeps its own history, so undo in the title or on a strip cannot reach it.
    private let bodyUndo = UndoManager()
    /// Where a running collapse or expand will end.
    private var destination: CGRect?
    /// Scroll position and selection to hold while the note changes size.
    private var held: (scroll: CGPoint, selection: NSRange)?
    var settledFrame: CGRect { destination ?? frame }
    /// The frame this note has, or would have, when expanded.
    var fullFrame: CGRect { note.collapsed ? anchored(note.fullSize ?? Self.defaultSize) : settledFrame }

    init(_ note: Note, store: Store, frame: CGRect) {
        self.note = note
        sourceLine = note.source?.line()
        self.store = store
        super.init(frame: frame, resizable: true)
        delegate = self
        isMovableByWindowBackground = true
        build()
        layoutPage()
        showCollapsed()
        initialFirstResponder = note.collapsed ? header : editor
        editor.layoutManager?.ensureLayout(for: editor.textContainer!)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: note.scroll))
        scroll.reflectScrolledClipView(scroll.contentView)
        showReminders()
    }

    // MARK: Views

    private func build() {
        let bounds = surface.bounds
        surface.addSubview(page)

        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.font = .systemFont(ofSize: 19, weight: .semibold)
        titleField.textColor = .labelColor
        titleField.placeholderAttributedString = NSAttributedString(string: "Title", attributes: [
            .font: NSFont.systemFont(ofSize: 19, weight: .semibold), .foregroundColor: NSColor.tertiaryLabelColor])
        titleField.cell?.usesSingleLineMode = true
        titleField.cell?.isScrollable = true
        titleField.stringValue = note.title
        titleField.delegate = self
        titleField.setAccessibilityLabel("Title")
        page.addSubview(titleField)
        if let sourceLine { page.addSubview(sourceLine) }

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        editor.autoresizingMask = [.width]
        editor.isVerticallyResizable = true
        editor.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.drawsBackground = false
        editor.allowsUndo = true
        editor.usesFindBar = true
        editor.isIncrementalSearchingEnabled = true
        editor.load(note.text, note.format)
        for placed in note.images {
            // A missing picture keeps its place, so saving the note cannot lose the reference.
            let image = (try? store.image(placed.id)).flatMap { $0.flatMap(NSImage.init(data:)) }
            editor.place(placed.id, image ?? NSImage(systemSymbolName: "photo", accessibilityDescription: nil)!,
                         placed.frame, quietly: true, source: placed.source)
            if image == nil { editor.pictures.last?.setAccessibilityLabel("Missing image") }
        }
        editor.ink.strokes = note.ink
        editor.receiveImage = { [weak self] in self?.addImage($0, at: $1) }
        editor.setSelectedRange(NSRange(location: min(note.cursor, editor.string.utf16.count), length: 0))
        editor.setAccessibilityLabel("Note")
        editor.delegate = self
        scroll.documentView = editor
        page.addSubview(scroll)

        stripLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        stripLabel.textColor = .labelColor
        stripLabel.lineBreakMode = .byTruncatingTail
        stripLabel.frame = CGRect(x: 18, y: bounds.height - 31, width: bounds.width - 70, height: 18)
        stripLabel.autoresizingMask = [.width, .minYMargin]
        surface.addSubview(stripLabel)

        header.frame = CGRect(x: 0, y: bounds.height - Self.strip.height, width: bounds.width, height: Self.strip.height)
        header.autoresizingMask = [.width, .minYMargin]
        header.toggle = { [weak self] in self?.toggleCollapsed() }
        surface.addSubview(header)

        for (button, symbol, label, action, x) in [
            (closeButton, "xmark", "Close", #selector(requestClose), 17),
            (listButton, "list.bullet", "All Notes", #selector(showList), bounds.width - 76),
        ] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
            button.isBordered = false
            button.contentTintColor = .secondaryLabelColor
            button.target = self
            button.action = action
            button.alphaValue = 0
            button.frame = CGRect(x: x, y: bounds.height - 36, width: 24, height: 24)
            surface.addSubview(button)
        }
        stripDue.font = .systemFont(ofSize: 12)
        stripDue.textColor = .secondaryLabelColor
        stripDue.autoresizingMask = [.minXMargin, .minYMargin]
        surface.addSubview(stripDue)
        bell.style("", self, #selector(bellPressed))
        bell.image = NSImage(systemSymbolName: "bell.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
        bell.imagePosition = .imageLeading
        bell.lineBreakMode = .byTruncatingTail
        bell.autoresizingMask = [.maxXMargin, .minYMargin]
        surface.addSubview(bell)
        closeButton.autoresizingMask = [.minYMargin]
        listButton.autoresizingMask = [.minXMargin, .minYMargin]
        listButton.toolTip = "All Notes (\u{2318}K)"
        surface.hover = { [weak self] in
            self?.closeButton.revealed = $0
            self?.listButton.revealed = $0
        }
        surface.contextMenu = { [weak self] in
            guard let self else { return nil }
            let menu = self.colorMenu()
            menu.addItem(.separator())
            self.filingItems().forEach(menu.addItem)
            menu.addItem(.separator())
            menu.addItem(self.deleteItem())
            return menu
        }

        ribbon.frame = CGRect(x: bounds.width - 28 - Ribbon.size.width, y: bounds.height - Ribbon.size.height,
                              width: Ribbon.size.width, height: Ribbon.size.height)
        ribbon.autoresizingMask = [.minXMargin, .minYMargin]
        ribbon.choose = { [weak self] in self?.pickAccent() }
        surface.addSubview(ribbon)
        penBar.ink = editor.ink
        penBar.finish = { [weak self] in self?.toggleDrawing() }
        penBar.isHidden = true
        penBar.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
        surface.addSubview(penBar)
        editor.ink.finish = { [weak self] in self?.toggleDrawing() }
        paintAccent()
        setupTools()
        editor.changeMarks = { [weak self] range, delta, text in
            guard let self else { return }
            for i in self.note.meetings.indices where !self.note.meetings[i].marks.isEmpty {
                self.note.meetings[i].track(range, delta: delta, text: text, at: nil)
            }
            if self.recording != nil {
                self.recording?.track(range, delta: delta, text: text, at: self.owner?.meetings.engine.elapsed)
            }
        }
        editor.playLine = { [weak self] range in
            guard let self else { return }
            for meeting in self.note.meetings.reversed() {
                if let mark = meeting.marks.first(where: { NSLocationInRange($0.offset, range) }) {
                    self.owner?.meetings.play(meeting, in: self, at: mark.seconds)
                    return
                }
            }
        }

        listButton.nextKeyView = ribbon
        ribbon.nextKeyView = closeButton
        closeButton.nextKeyView = bell
        bell.nextKeyView = titleField
        titleField.nextKeyView = editor
    }

    /// Lays out the page at full size, hung from the top-right corner even when the window is only a strip.
    private func layoutPage() {
        let size = note.collapsed ? (note.fullSize ?? Self.defaultSize) : frame.size
        let window = contentView!.bounds.size
        page.autoresizingMask = []
        page.frame = CGRect(x: window.width - size.width, y: window.height - size.height,
                            width: size.width, height: size.height)
        let width = size.width - Self.inset * 2
        titleField.autoresizingMask = [.width, .minYMargin]
        titleField.frame = CGRect(x: Self.inset - 2, y: size.height - 70, width: width + 4, height: 25)
        sourceLine?.autoresizingMask = [.width, .minYMargin]
        sourceLine?.frame = CGRect(x: Self.inset - 2, y: size.height - 91, width: width + 4, height: 20)
        scroll.autoresizingMask = [.width, .height]
        scroll.frame = CGRect(x: Self.inset, y: 16, width: width, height: size.height - 94 - (sourceLine == nil ? 0 : 21))
        editor.frame.size.width = scroll.contentSize.width
        editor.minSize = CGSize(width: 0, height: scroll.contentSize.height)
        editor.sizeToFit()
        editor.setFrameOrigin(.zero)
        // While collapsed the page keeps its size, so the text never reflows and the scroll position holds.
        page.autoresizingMask = note.collapsed ? [.minXMargin, .minYMargin] : [.width, .height]
    }

    private func showCollapsed() {
        let on = note.collapsed
        header.collapsed = on
        page.isHidden = on
        stripLabel.isHidden = !on
        stripDue.isHidden = !on
        bell.isHidden = on || bell.title.isEmpty
        stripLabel.stringValue = current.displayHeading
        page.alphaValue = on ? 0 : 1
        stripLabel.alphaValue = on ? 1 : 0
        stripDue.alphaValue = on ? 1 : 0
        recordButton.isHidden = on
        if on { hideSuggestion() }
        closeButton.isHidden = on
        listButton.isHidden = on
        minSize = on ? CGSize(width: 140, height: Self.strip.height) : CGSize(width: 250, height: 170)
        maxSize = on ? CGSize(width: 480, height: Self.strip.height)
            : CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    }

    private var defaultTint = Tint.pine

    func apply(_ tint: Tint, opacity: Double) {
        defaultTint = tint
        let opaque = reduceTransparency()
        backdrop.color = (note.tint ?? tint).color
        backdrop.opacity = opaque ? 1 : opacity
    }

    /// Shown on right-click.
    func colorMenu() -> NSMenu {
        let menu = NSMenu(title: "Note Color")
        menu.addGrid(Tint.allCases, columns: 6, chosen: note.tint, target: self, action: #selector(chooseColor),
                     swatch: \.swatch)
        menu.addItem(.separator())
        let item = menu.addItem(withTitle: "Use Default", action: #selector(chooseColor), keyEquivalent: "")
        item.state = note.tint == nil ? .on : .off
        item.target = self
        return menu
    }

    @objc func chooseColor(_ sender: NSMenuItem) {
        note.tint = sender.representedObject as? Tint
        backdrop.color = (note.tint ?? defaultTint).color
        changed()
    }

    // Over the text, keep the usual Copy, Paste and spelling items.
    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        let item = NSMenuItem(title: "Note Color", action: nil, keyEquivalent: "")
        item.submenu = colorMenu()
        menu.insertItem(editor.formatItem(), at: 0)
        let draw = NSMenuItem(title: editor.ink.drawing ? "Stop Drawing" : "Draw", action: #selector(toggleDrawing),
                              keyEquivalent: "d")
        draw.keyEquivalentModifierMask = [.command, .shift]
        draw.target = self
        menu.insertItem(draw, at: 1)
        menu.insertItem(item, at: 2)
        menu.insertItem(.separator(), at: 3)
        // The system's Font menu would only be undone again by the note's own formatting.
        menu.items.first { $0.submenu?.items.contains { $0.action == #selector(NSFontManager.orderFrontFontPanel) } == true }
            .map(menu.removeItem)
        menu.addItem(.separator())
        filingItems(on: editor.openItem(at: charIndex)).forEach(menu.addItem)
        menu.addItem(deleteItem())
        return menu
    }

    // MARK: Reminders

    /// On a checklist item the menu offers a reminder for that item, and elsewhere one for the note.
    private func reminderItem(_ target: UUID?) -> NSMenuItem {
        let due = current.due.first { $0.item == target }
        let label = due.map { "Reminder: " + $0.date.menuLabel + ($0.repeats.map { ", " + $0.label } ?? "") } ?? (target == nil ? "Remind Me" : "Remind Me About This Item")
        // A blank note is not kept, so there is nothing to come back to.
        let item = NSMenuItem(title: label + "\u{2026}", action: current.isBlank ? nil : #selector(remindMe), keyEquivalent: "r")
        item.keyEquivalentModifierMask = [.command, .shift]
        item.representedObject = target
        item.target = self
        return item
    }

    @objc func remindMe(_ sender: NSMenuItem) { askForReminder?(sender.representedObject as? UUID) }
    @objc private func bellPressed() { askForReminder?(note.due.first?.item) }

    /// Sets, moves or clears the reminder of the note or of one item. As with a pin, a draft is saved too.
    func setReminder(_ reminder: Reminder?, for item: UUID?) {
        var reminder = reminder
        reminder?.item = item
        if let item, reminder != nil, current.isDone(item) {
            // A checked item opens again at the first round. Without rounds it has to be open to count.
            if let round = reminder?.repeats?.round { reminder?.repeats?.next = round } else { editor.open([item]) }
        }
        file { note in
            let rest = (note.reminders ?? []).filter { $0.item != item } + (reminder.map { [$0] } ?? [])
            note.reminders = rest.isEmpty ? nil : rest
        }
        showReminders()
    }

    /// Ends the current round of the note's own reminder.
    func finishRound() {
        file { note in
            guard let at = note.reminders?.firstIndex(where: { $0.item == nil }) else { return }
            note.reminders?[at].repeats?.finish()
        }
        showReminders()
    }

    /// Opens the boxes of a round that has come, and writes that down.
    func settleReminders() {
        // Changing the text would break off a word that an input method is still composing. Its next write settles.
        guard !editor.hasMarkedText() else { return }
        var settled = current
        settled.settle()
        guard settled.text != editor.string || settled.reminders != note.reminders else { return }
        snapshot()
        store.enqueue(note) { [weak self] error in self?.report?(error) }
    }

    /// Bells on the items, and the next reminder at the top of the note.
    func showReminders() {
        let due = note.due, next = due.first
        editor.reminded = Set(due.compactMap(\.item))
        let late = next.map { $0.date <= .now } ?? false
        bell.title = next.map { (late ? " Overdue, " : " ") + $0.date.menuLabel + ($0.repeats.map { ", " + $0.label } ?? "") } ?? ""
        bell.contentTintColor = late ? .labelColor : .secondaryLabelColor
        bell.toolTip = next?.words
        bell.setAccessibilityLabel(next.map { "Reminder, \($0.words)," + bell.title })
        let top = surface.bounds.height
        placeBell()
        bell.isHidden = note.collapsed || next == nil
        stripDue.stringValue = next?.date.shortLabel() ?? ""
        stripDue.sizeToFit()
        let end = ribbon.frame.minX - 10
        stripDue.setFrameOrigin(CGPoint(x: end - stripDue.frame.width, y: top - 29))
        stripLabel.frame.size.width = (next == nil ? end : stripDue.frame.minX - 8) - stripLabel.frame.minX
    }

    /// Ends before the list button, however narrow the note is.
    private func placeBell() {
        bell.sizeToFit()
        bell.frame = CGRect(x: 44, y: surface.bounds.height - 36,
                            width: max(0, min(bell.frame.width, recordButton.frame.minX - 48)), height: 24)
    }

    func windowDidResize(_ notification: Notification) { placeBell() }

    /// Opens at an item and points it out, if it is still there.
    func jump(toItem item: UUID) {
        if let words = editor.words(of: item) { jump(to: words) }
    }

    // MARK: Filing

    /// Pin, Tags, Remind Me and Archive, for the right-click menus and the menu bar.
    func filingItems(on target: UUID? = nil) -> [NSMenuItem] {
        func item(_ label: String, _ action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: label, action: action, keyEquivalent: "")
            item.target = self
            return item
        }
        let tags = NSMenuItem(title: "Tags", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        for tag in Set(knownTags() + note.tags).sorted() {
            let entry = item("#" + tag, #selector(toggleTag))
            entry.representedObject = tag
            entry.state = note.tags.contains(tag) ? .on : .off
            menu.addItem(entry)
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(item("New Tag\u{2026}", #selector(addTags)))
        tags.submenu = menu
        let history = NSMenuItem(title: "Earlier Versions", action: nil, keyEquivalent: "")
        history.submenu = NSMenu()
        history.submenu?.delegate = self
        return [item(note.pinned ? "Unpin Note" : "Pin Note", #selector(togglePinned)), tags, reminderItem(target),
                item(note.archived ? "Unarchive Note" : "Archive Note", #selector(toggleArchived)), history]
    }

    /// Reads the versions only when their menu opens. A long history of drawings takes a moment.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let shown = current
        for version in (try? store.versions(of: note.id)) ?? [] where !version.reads(like: shown) {
            let item = menu.addItem(withTitle: "", action: #selector(chooseVersion), keyEquivalent: "")
            // The line that differs tells versions apart better than the title they share.
            item.setLabel(version.modified, version.line(changedFrom: shown))
            item.representedObject = version
            item.target = self
        }
        if menu.items.isEmpty { menu.addItem(withTitle: "None Yet", action: nil, keyEquivalent: "") }
    }

    @objc func chooseVersion(_ sender: NSMenuItem) {
        guard canLeave(), let version = sender.representedObject as? Note, flush() else { return }
        restore?(version)
    }

    /// Pins, tags and archive are for finding a note again, so an unsaved note is saved too.
    @discardableResult
    private func file(_ change: (inout Note) -> Void) -> Bool {
        let before = note
        change(&note)
        guard flush(save: true) else { note = before; return false }
        didFile?()
        return true
    }

    @objc func togglePinned() { file { $0.pinned.toggle() } }

    @objc func toggleTag(_ sender: NSMenuItem) {
        guard let tag = sender.representedObject as? String else { return }
        file { if $0.tags.contains(tag) { $0.tags.removeAll { $0 == tag } } else { $0.tags.append(tag) } }
    }

    @objc func addTags() {
        let new = Note.tags(in: askForTags())
        if !new.isEmpty { file { note in for tag in new where !note.tags.contains(tag) { note.tags.append(tag) } } }
    }

    /// Archiving puts the note away. Unarchiving leaves it open.
    @objc func toggleArchived() {
        guard canLeave() else { return }
        if file({ $0.archived.toggle() }), note.archived { close() }
    }

    private func deleteItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Delete Note", action: #selector(deleteNote), keyEquivalent: "")
        item.target = self
        return item
    }

    private func paintAccent() {
        ribbon.accent = note.accent
        editor.accent = note.accent
    }

    func accentMenu() -> NSMenu {
        let menu = NSMenu(title: "Bookmark Color")
        menu.addGrid(Accent.allCases, columns: 5, chosen: note.accent, target: self, action: #selector(chooseAccent),
                     swatch: { .swatch($0.color) })
        return menu
    }

    private func pickAccent() {
        guard let owner else { return }
        let menu = BookmarkMenus.choose(note.bookmarkID, in: owner.bookmarks, assign: assign, save: owner.saveBookmarks)
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: -4), in: ribbon)
    }

    @objc func chooseAccent(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? Accent else { return }
        note.bookmarkID = nil
        note.accent = choice
        paintAccent()
        changed()
    }

    // MARK: Collapsing

    private func anchored(_ size: CGSize) -> CGRect {
        let now = settledFrame
        return CGRect(x: now.maxX - size.width, y: now.maxY - size.height, width: size.width, height: size.height)
    }

    // MARK: Images and drawing

    private let penBar = PenBar()
    private static var pen = (color: Stroke.colors[0], width: Stroke.widths[1])

    /// Stores the picture first, so the note never refers to one that was not written.
    func syncScreenshot(_ updated: Note, id: UUID, image: NSImage) {
        note = updated
        if let placed = updated.images.first(where: { $0.id == id }) {
            editor.place(id, image, placed.frame, quietly: true, source: placed.source)
        } else {
            editor.pictures.first { $0.id == id }?.removeFromSuperview()
        }
        stripLabel.stringValue = updated.displayHeading
    }

    func addImage(_ bytes: Data, at point: CGPoint) {
        guard let image = NSImage(data: bytes), image.size.width > 0, image.size.height > 0 else { return }
        let id = UUID()
        do { try store.saveImage(bytes, as: id) } catch { report?(error); return }
        let width = min(image.size.width, max(120, editor.bounds.width - point.x - 8), 320)
        let frame = CGRect(x: point.x, y: point.y, width: width, height: width * image.size.height / image.size.width)
        editor.place(id, image, frame)
        editor.scrollToVisible(frame)
    }

    @objc func toggleDrawing() {
        let ink = editor.ink
        ink.drawing.toggle()
        if ink.drawing {
            ink.pen = Self.pen
            ink.erasing = false
            penBar.update()
            penBar.setFrameOrigin(CGPoint(x: (surface.bounds.width - penBar.frame.width) / 2, y: 12))
            editor.window?.makeFirstResponder(ink)
        } else {
            Self.pen = ink.pen
            editor.window?.makeFirstResponder(editor)
        }
        penBar.isHidden = !ink.drawing
    }

    @objc func toggleCollapsed() {
        guard owner?.embedded !== self else { return }
        if editor.ink.drawing { toggleDrawing() }
        let collapsing = !note.collapsed
        finishResize()
        held = (scroll.contentView.bounds.origin, editor.selectedRange())
        let target: CGRect
        if collapsing {
            note.fullSize = settledFrame.size
            target = anchored(Self.strip)
        } else {
            target = fit(fullFrame)
        }
        note.collapsed = collapsing
        stripLabel.stringValue = current.displayHeading
        page.autoresizingMask = [.minXMargin, .minYMargin]
        page.isHidden = false
        stripLabel.isHidden = false
        stripDue.isHidden = false
        bell.isHidden = true
        makeFirstResponder(nil)
        header.collapsed = collapsing
        makeFirstResponder(collapsing ? header : editor)
        destination = target
        changed()
        guard isVisible, !reduceMotion() else { return finishResize() }
        NSAnimationContext.runAnimationGroup({
            $0.duration = 0.15
            $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(target, display: true)
            page.animator().alphaValue = collapsing ? 0 : 1
            stripLabel.animator().alphaValue = collapsing ? 1 : 0
            stripDue.animator().alphaValue = collapsing ? 1 : 0
        }, completionHandler: { [weak self] in
            if self?.destination == target { self?.finishResize() }
        })
    }

    /// Ends a running collapse or expand at its final size.
    func finishResize() {
        guard let target = destination else { return }
        destination = nil
        // A zero-length animation replaces the running one, which would otherwise keep moving the window.
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0
            animator().setFrame(target, display: true)
        }
        setFrame(target, display: true)
        if !note.collapsed {
            page.frame = contentView!.bounds
            page.autoresizingMask = [.width, .height]
            // Focusing the editor scrolls to the selection. Put the text back, unless typing has moved on.
            if let held, held.selection == editor.selectedRange() {
                scroll.contentView.scroll(to: held.scroll)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        showCollapsed()
        invalidateShadow()
    }

    /// The note takes keys at once. Only its opacity catches up.
    func reveal() {
        guard !reduceMotion() else { alphaValue = 1; return }
        alphaValue = 0
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.1
            animator().alphaValue = 1
        }
    }

    // MARK: Finding

    /// Puts the cursor after the match, so typing does not replace it, and flashes it.
    func jump(to match: NSRange) {
        finishResize()
        guard match.upperBound <= editor.string.utf16.count else { return }
        editor.setSelectedRange(NSRange(location: match.upperBound, length: 0))
        editor.scrollRangeToVisible(match)
        editor.showFindIndicator(for: match)
    }

    /// Scrolls to an image and outlines it for a moment.
    func jump(toImage id: UUID) {
        finishResize()
        guard let picture = editor.pictures.first(where: { $0.id == id }) else { return }
        editor.scrollToVisible(picture.frame.insetBy(dx: 0, dy: -12))
        picture.pointOut()
    }

    /// The system's find bar, which also handles Escape and Return.
    private func find(_ action: NSTextFinder.Action) {
        if editor.ink.drawing { toggleDrawing() }
        if note.collapsed { toggleCollapsed() }
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        editor.performTextFinderAction(sender)
    }

    // MARK: Editing and saving

    func textDidChange(_ notification: Notification) { edited() }
    func controlTextDidChange(_ notification: Notification) { edited() }

    /// Only new words count as an edit. Recoloring or collapsing must not move a note up the list.
    private func edited() {
        note.modified = Date()
        changed()
        suggestAfterPause()
    }

    func undoManager(for view: NSTextView) -> UndoManager? { bodyUndo }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(insertBacktab) { return owner?.embedded === self ? false : makeFirstResponder(closeButton) }
        guard [#selector(insertNewline), #selector(insertTab), #selector(moveDown)].contains(selector) else { return false }
        editor.window?.makeFirstResponder(editor)
        return true
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // A first line that is a list item starts after its mark.
        let first = editor.mark(in: (editor.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0)))
        let atStart = editor.selectedRange() == NSRange(location: first == nil ? 0 : 2, length: 0)
        guard selector == #selector(insertBacktab) || (selector == #selector(moveUp) && atStart) else { return false }
        editor.window?.makeFirstResponder(titleField)
        return true
    }

    private func changed() {
        // A continuous typing burst must not postpone the first write.
        guard pending?.isValid != true else { return }
        pending = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.snapshot()
                self.showReminders()
                self.store.enqueue(self.note) { [weak self] error in self?.report?(error) }
            }
        }
    }

    /// The note as it looks right now, including edits that have not been written yet.
    var current: Note {
        var value = note
        value.frame = settledFrame
        value.title = titleField.currentEditor()?.string ?? titleField.stringValue
        value.text = editor.string
        value.format = editor.format
        value.images = editor.placed
        value.ink = editor.ink.strokes
        value.cursor = editor.selectedRange().location
        // An open find bar makes the top of the page negative.
        value.scroll = max(0, scroll.contentView.bounds.minY)
        return value
    }

    private func snapshot() {
        pending?.invalidate()
        note = current
        guard !editor.hasMarkedText() else { return }
        note.settle()
        if note.text != editor.string { editor.open(note.format?.items.map(\.id).filter { !note.isDone($0) } ?? []) }
    }

    func flush(save: Bool = false, discard: Bool = false) -> Bool {
        snapshot()
        var value = note
        // An unsaved note holding only spaces or line breaks counts as empty.
        if discard || (save && !note.saved && note.isBlank) { (value.text, value.title, value.images, value.ink) = ("", "", [], []) }
        if save && !value.isBlank { value.saved = true }
        do {
            try store.flush(value)
            note = value
            return true
        } catch {
            report?(error)
            return false
        }
    }

    @objc private func showList() { openList?() }

    @objc func requestClose() {
        if windowShouldClose(self) { close() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard canLeave() else { return false }
        if note.saved { return flush() }
        if current.isBlank { return flush(discard: true) }
        switch askBeforeClosing() {
        case .save: return flush(save: true)
        case .discard: return flush(discard: true)
        case .cancel: return false
        }
    }

    @objc func saveAndExit() {
        if canLeave(), flush(save: true) { close() }
    }

    /// Moves the note to Recently Deleted. If that cannot be written the note stays open.
    @objc func deleteNote() {
        guard canLeave() else { return }
        if !note.saved && current.isBlank { return requestClose() }
        snapshot()
        var value = note
        value.deleted = Date()
        do { try store.flush(value) } catch { report?(error); return }
        close()
        didDelete?(value)
    }

    var isHeld: (UInt16) -> Bool = { CGEventSource.keyState(.combinedSessionState, key: $0) }

    /// Closing at once would send the repeats of a held Command-Delete to the next note, or to the
    /// app underneath, and delete something there. Until the key is up, this note keeps the keyboard.
    private func deleteOnRelease(of key: UInt16) {
        guard isVisible else { return }
        guard isHeld(key) else { return deleteNote() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.deleteOnRelease(of: key) }
    }

    func windowDidBecomeKey(_ notification: Notification) { didFocus?() }

    func windowWillClose(_ notification: Notification) { didClose?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if !note.collapsed, note.source?.handleShortcut(event) == true { return true }
        if performEdit(event) { return true }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "d", !note.collapsed {
            toggleDrawing()
            return true
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "r" {
            let item = reminderItem(firstResponder === editor ? editor.openItem(at: editor.selectedRange().location) : nil)
            if item.action == nil { NSSound.beep() } else { remindMe(item) }
            return true
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "g" {
            find(.previousMatch)
            return true
        }
        guard flags == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "w": requestClose()
        case "s": saveAndExit()
        case "n": (NSApp.delegate as? App)?.newNote()
        case "m": toggleCollapsed()
        case "k": showList()
        case "f" where searchCheatSheet?() == true: break
        case "f": find(.showFindInterface)
        case "g": find(.nextMatch)
        case "/": openCheatSheet?()
        case "b" where firstResponder === editor: editor.toggleStrong()
        case "\r" where firstResponder === editor: editor.toggleChecked()
        case "\u{7f}" where !(firstResponder is NSTextView):
            if !event.isARepeat { deleteOnRelease(of: event.keyCode) }
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

/// A text field with working edit shortcuts inside an alert.
private final class AlertField: NSTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        window?.performEdit(event) == true || super.performKeyEquivalent(with: event)
    }
}

extension NSWindow {
    /// Edit shortcuts normally come from the main menu, which a menu bar app does not have.
    /// They go to the focused editor or picture.
    func performEdit(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // Undo only what can be seen. A strip has no text to show.
        // A picture or the ink on a note undoes with the note's text.
        let view = firstResponder as? NSView
        let history = (view as? NSTextView ?? view?.superview as? Editor)?.undoManager
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            history?.redo()
            return true
        }
        guard flags == .command else { return false }
        func edit(_ action: Selector) { firstResponder?.tryToPerform(action, with: nil) }
        switch event.charactersIgnoringModifiers {
        case "a": edit(#selector(NSText.selectAll))
        case "c":
            if let picture = view as? Picture, let editor = picture.superview as? Editor {
                picture.copy(to: editor.clipboard)
            } else if let textView = view as? NSTextView {
                textView.copy(nil)
            } else {
                edit(#selector(NSText.copy(_:)))
            }
        case "x": edit(#selector(NSText.cut))
        case "v": edit(#selector(NSText.paste))
        case "z": history?.undo()
        default: return false
        }
        return true
    }
}

extension Panel {
    func dock(in host: NSView) {
        makeFirstResponder(nil)
        contentView = nil
        surface.frame = host.bounds
        surface.autoresizingMask = [.width, .height]
        host.addSubview(surface)
        backdrop.isHidden = true
        surface.state = .inactive
        surface.material = .contentBackground
        surface.blendingMode = .withinWindow
        header.isHidden = true
        closeButton.isHidden = true
        listButton.isHidden = true
        placeBell()
    }

    func undock() {
        surface.window?.makeFirstResponder(nil)
        surface.removeFromSuperview()
        contentView = surface
        surface.frame = CGRect(origin: .zero, size: frame.size)
        surface.material = .hudWindow
        surface.state = .active
        surface.blendingMode = .behindWindow
        backdrop.isHidden = false
        header.isHidden = false
        closeButton.isHidden = false
        listButton.isHidden = false
        layoutPage()
        placeBell()
    }

    func libraryKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "d" {
            toggleDrawing()
            return true
        }
        guard flags == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case "s": _ = flush(save: true)
        case "b" where editor.window?.firstResponder === editor: editor.toggleStrong()
        case "\r" where editor.window?.firstResponder === editor: editor.toggleChecked()
        case "/": openCheatSheet?()
        default: return false
        }
        return true
    }

    private func setupTools() {
        recordButton.frame = CGRect(x: listButton.frame.minX - 24, y: listButton.frame.minY, width: 22, height: 24)
        recordButton.target = self
        recordButton.action = #selector(openRecordings)
        recordButton.isBordered = false
        recordButton.autoresizingMask = [.minXMargin, .minYMargin]
        surface.addSubview(recordButton)
        updateRecordingIcon()
        for button in [suggestion, dismiss] {
            button.isHidden = true
            button.target = self
            button.isBordered = false
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.autoresizingMask = [.width, .minYMargin]
            surface.addSubview(button)
        }
        suggestion.lineBreakMode = .byTruncatingTail
        suggestion.action = #selector(acceptSuggestion)
        dismiss.action = #selector(rejectSuggestion)
        dismiss.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Dismiss bookmark suggestion")
        dismiss.autoresizingMask = [.minXMargin, .minYMargin]
    }

    func updateRecordingIcon() {
        let running = recording != nil
        let symbol = running ? "stop.circle.fill" : note.meetings.isEmpty ? "mic" : "waveform.circle"
        let label = running ? "Stop recording" : "Meeting recordings"
        recordButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        recordButton.contentTintColor = running ? .systemRed : .secondaryLabelColor
        recordButton.toolTip = label
    }

    @objc private func openRecordings() { owner?.meetings.open(self) }
    func canLeave() -> Bool { owner?.meetings.canLeave(self) ?? true }

    func saveMeeting(_ meeting: Meeting) -> Bool {
        if let i = note.meetings.firstIndex(where: { $0.id == meeting.id }) {
            note.meetings[i].transcript = meeting.transcript
            note.meetings[i].summary = meeting.summary
        } else {
            note.meetings.append(meeting)
            note.modified = .now
        }
        updateRecordingIcon()
        return flush(save: true)
    }

    func syncBookmark() {
        let item = owner?.bookmarks.first { $0.id == note.bookmarkID }
        if let item { note.accent = item.accent }
        paintAccent()
        ribbon.toolTip = item?.name ?? "Choose bookmark"
        ribbon.setAccessibilityLabel("Bookmark, " + (item?.name ?? "Unassigned"))
        hideSuggestion()
    }

    func assign(_ item: Bookmark?) {
        if let item, owner?.bookmarks.contains(item) != true { return }
        if file({ $0.bookmarkID = item?.id; $0.accent = item?.accent ?? .lime; $0.dismissedBookmark = item == nil }) {
            syncBookmark()
        }
    }

    private func hideSuggestion() {
        pendingSuggestion?.cancel()
        pendingSuggestion = nil
        suggestion.isHidden = true
        dismiss.isHidden = true
        offered = nil
    }

    private func suggestAfterPause() {
        if pendingSuggestion != nil { hideSuggestion() }
        guard let owner, note.bookmarkID == nil, !note.dismissedBookmark, !owner.bookmarks.isEmpty else { return }
        let books = owner.bookmarks
        pendingSuggestion = Task { [weak self, store] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.surface.window?.isVisible == true, !self.note.collapsed else { return }
            let candidate = self.current
            let result = await Task.detached(priority: .utility) {
                Bookmark.suggestion(for: candidate, from: (try? store.load()) ?? [], bookmarks: books)
            }.value
            guard !Task.isCancelled, let result, self.bell.isHidden, !self.note.collapsed else { return }
            self.offered = result
            self.suggestion.title = "Add to " + result.name + "?"
            self.suggestion.frame = CGRect(x: 44, y: self.recordButton.frame.minY, width: max(20, self.recordButton.frame.minX - 70), height: 24)
            self.dismiss.frame = CGRect(x: self.recordButton.frame.minX - 26, y: self.recordButton.frame.minY, width: 22, height: 24)
            self.suggestion.isHidden = false
            self.dismiss.isHidden = false
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self.hideSuggestion() }
        }
    }

    @objc private func acceptSuggestion() { if let offered { assign(offered) } }
    @objc private func rejectSuggestion() {
        note.dismissedBookmark = true
        hideSuggestion()
        changed()
    }
}
