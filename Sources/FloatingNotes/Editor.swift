import AppKit

/// What plain text cannot hold. Bullets and boxes are characters in the text itself, so search,
/// copying and builds from before this still work. Positions count UTF-16 units, as AppKit does.
struct Format: Codable, Equatable {
    struct Span: Codable, Equatable { var at, length: Int }
    struct Item: Codable, Equatable { var id: UUID; var at: Int }
    var version = 1
    var bold = [Span]()
    /// Where each heading line starts.
    var headings = [Int]()
    /// Checklist items, by the position of their box.
    var items = [Item]()

    var isEmpty: Bool { bold.isEmpty && headings.isEmpty && items.isEmpty }
}

/// The character that starts a list line. A space follows it.
enum Mark: Character {
    case bullet = "\u{2022}", open = "\u{2610}", done = "\u{2611}"

    var prefix: String { "\(rawValue) " }
    var isBox: Bool { self != .bullet }
}

private extension NSAttributedString.Key {
    static let heading = Self("FlonoHeading"), strong = Self("FlonoStrong"), item = Self("FlonoItem")
}

/// The body of a note. Only the three keys above and the text carry meaning. Fonts, colors and
/// indents are worked out from them after every change, so undo and paste cannot leave stray styles.
final class Editor: NSTextView, NSTextStorageDelegate {
    private static let size: CGFloat = 15, indent: CGFloat = 22
    private let storage = NSTextStorage()
    private var history: UndoManager? { undoManager }
    /// Set while a change of our own runs, which already knows about list marks.
    private var exact = false
    var accent = Accent.lime { didSet { insertionPointColor = accent.color; needsDisplay = true } }

    init() {
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        storage.delegate = self
        // Bold and headings need rich text. Pasting and dragging still bring plain text only.
        isRichText = true
        usesFontPanel = false
        font = .systemFont(ofSize: Self.size)
        textColor = .labelColor
        defaultParagraphStyle = Self.paragraph()
        typingAttributes[.paragraphStyle] = Self.paragraph()
        ink.frame = bounds
        ink.autoresizingMask = [.width, .height]
        addSubview(ink)
        ink.added = { [weak self] stroke in
            guard let self else { return }
            setInk(ink.strokes + [stroke])
        }
        ink.erased = { [weak self] index in
            guard let self else { return }
            var strokes = ink.strokes
            strokes.remove(at: index)
            setInk(strokes)
        }
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    // MARK: Images and drawing

    let ink = Ink()
    /// Hands over image bytes being pasted or dropped, and where they go on the page.
    var receiveImage: ((Data, CGPoint) -> Void)?

    var pictures: [Picture] { subviews.compactMap { $0 as? Picture } }
    var placed: [Placed] { pictures.map { Placed(id: $0.id, frame: $0.frame, source: $0.source) } }

    // The text view lists only its text to VoiceOver. The pictures on it are reachable too.
    override func accessibilityChildren() -> [Any]? { (super.accessibilityChildren() ?? []) + pictures }

    /// Tells the note something changed, as typing does.
    private func changedCanvas() {
        setFrameSize(frame.size)
        delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: self))
    }

    // The page grows to hold everything on it.
    override func setFrameSize(_ size: NSSize) {
        let bottom = pictures.map(\.frame.maxY).max() ?? 0
        let lines = ink.strokes.flatMap(\.points).map(\.y).max() ?? 0
        super.setFrameSize(CGSize(width: size.width, height: max(size.height, bottom + 24, lines + 24)))
        // The scroll view placed the page for the shorter height the text asked for, which can leave it
        // scrolled above its top.
        if let clip = superview as? NSClipView, clip.bounds.minY < 0 {
            clip.scroll(to: CGPoint(x: clip.bounds.minX, y: 0))
            enclosingScrollView?.reflectScrolledClipView(clip)
        }
    }

    /// Quietly when opening a note, which is not an edit and cannot be undone.
    func place(_ id: UUID, _ image: NSImage, _ frame: CGRect, quietly: Bool = false, source: CaptureSource? = nil) {
        let picture = Picture(id, image)
        picture.source = source
        picture.frame = frame
        picture.changed = { [weak self, weak picture] old, _ in
            guard let self, let picture else { return }
            self.undoManager?.registerUndo(withTarget: self) { $0.move(picture, to: old) }
            self.changedCanvas()
        }
        picture.remove = { [weak self, weak picture] in if let picture { self?.take(picture) } }
        addSubview(picture, positioned: .below, relativeTo: ink)
        if quietly { return setFrameSize(self.frame.size) }
        undoManager?.registerUndo(withTarget: self) { [weak picture] in if let picture { $0.take(picture) } }
        changedCanvas()
    }

    private func move(_ picture: Picture, to frame: CGRect) {
        let old = picture.frame
        picture.frame = frame
        undoManager?.registerUndo(withTarget: self) { $0.move(picture, to: old) }
        changedCanvas()
    }

    private func take(_ picture: Picture) {
        picture.removeFromSuperview()
        window?.makeFirstResponder(self)
        // The same view comes back, so older undo steps that move it still apply.
        undoManager?.registerUndo(withTarget: self) { $0.restore(picture) }
        changedCanvas()
    }

    private func restore(_ picture: Picture) {
        addSubview(picture, positioned: .below, relativeTo: ink)
        undoManager?.registerUndo(withTarget: self) { $0.take(picture) }
        changedCanvas()
    }

    func setInk(_ strokes: [Stroke]) {
        let old = ink.strokes
        ink.strokes = strokes
        undoManager?.registerUndo(withTarget: self) { $0.setInk(old) }
        changedCanvas()
    }

    /// Image bytes on a pasteboard, unless it also holds text, as a copied table does.
    static func imageBytes(on board: NSPasteboard) -> Data? {
        if let file = (board.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: ["public.image"]]) as? [URL])?.first {
            return try? Data(contentsOf: file)
        }
        guard board.string(forType: .string) == nil else { return nil }
        if let png = board.data(forType: .png) { return png }
        return board.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    }

    /// Tests use their own, so they never touch the clipboard.
    var clipboard = NSPasteboard.general

    override func copy(_ sender: Any?) {
        let range = selectedRange()
        guard range.length > 0, range.upperBound <= text.length else { return }
        clipboard.clearContents()
        clipboard.setString(text.substring(with: range), forType: .string)
    }

    override func paste(_ sender: Any?) {
        guard let bytes = Self.imageBytes(on: clipboard) else {
            guard clipboard != .general else { return super.paste(sender) }
            return insertText(clipboard.string(forType: .string) ?? "", replacementRange: selectedRange())
        }
        // Just below the line with the cursor.
        var line = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        line = window.map { convert($0.convertFromScreen(line), from: nil) } ?? .zero
        receiveImage?(bytes, CGPoint(x: textContainerOrigin.x, y: max(0, line.maxY + 4)))
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL, .png, .tiff]
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.imageBytes(on: sender.draggingPasteboard) == nil ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.imageBytes(on: sender.draggingPasteboard) == nil ? super.draggingUpdated(sender) : .copy
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        Self.imageBytes(on: sender.draggingPasteboard) != nil || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let bytes = Self.imageBytes(on: sender.draggingPasteboard) else { return super.performDragOperation(sender) }
        receiveImage?(bytes, convert(sender.draggingLocation, from: nil))
        return true
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    // MARK: Loading and storing

    func load(_ text: String, _ format: Format?) {
        let value = NSMutableAttributedString(string: text)
        let all = NSRange(location: 0, length: value.length)
        for span in format?.bold ?? [] {
            if let range = all.intersection(NSRange(location: span.at, length: span.length)) {
                value.addAttribute(.strong, value: true, range: range)
            }
        }
        for at in format?.headings ?? [] where all.contains(at) {
            value.addAttribute(.heading, value: true, range: NSRange(location: at, length: 1))
        }
        for item in format?.items ?? [] where all.contains(item.at) {
            value.addAttribute(.item, value: item.id.uuidString, range: NSRange(location: item.at, length: 1))
        }
        storage.setAttributedString(value)
        restyle()
    }

    /// Nothing for plain text, so such notes are stored as they always were.
    var format: Format? {
        var found = Format()
        let all = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(.strong, in: all) { value, range, _ in
            if value != nil { found.bold.append(.init(at: range.location, length: range.length)) }
        }
        for line in lines(in: all) where line.length > 0 {
            if storage.attribute(.heading, at: line.location, effectiveRange: nil) != nil {
                found.headings.append(line.location)
            }
            if let id = storage.attribute(.item, at: line.location, effectiveRange: nil) as? String {
                found.items.append(.init(id: UUID(uuidString: id) ?? UUID(), at: line.location))
            }
        }
        return found.isEmpty ? nil : found
    }

    // MARK: Lines

    private var text: NSString { storage.string as NSString }

    private func line(at location: Int) -> NSRange {
        text.paragraphRange(for: NSRange(location: location, length: 0))
    }

    /// Every line the range touches. A range ending right after a line break does not touch the next line.
    private func lines(in range: NSRange) -> [NSRange] {
        var found = [line(at: range.location)]
        while let last = found.last, last.upperBound < range.upperBound, last.length > 0 {
            found.append(line(at: last.upperBound))
        }
        return found
    }

    func mark(in line: NSRange) -> Mark? {
        guard line.length > 1, text.character(at: line.location + 1) == 32,
              let first = Unicode.Scalar(text.character(at: line.location)) else { return nil }
        return Mark(rawValue: Character(first))
    }

    private func isHeading(_ line: NSRange) -> Bool {
        if line.length == 0 { return typingAttributes[.heading] != nil }
        return storage.attribute(.heading, at: line.location, effectiveRange: nil) != nil
    }

    // MARK: Looks

    private static func paragraph(indent: CGFloat = 0, before: CGFloat = 0, after: CGFloat = 0) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.headIndent = indent
        style.tailIndent = -after
        style.paragraphSpacingBefore = before
        return style
    }

    private static func font(heading: Bool, strong: Bool) -> NSFont {
        .systemFont(ofSize: heading ? 18 : size, weight: heading ? .bold : strong ? .semibold : .regular)
    }

    /// What has changed since the last styling. Styling during an edit would move the cursor to the end of the line.
    private var dirty: NSRange?
    var changeMarks: ((NSRange, Int, NSString) -> Void)?
    var playLine: ((NSRange) -> Void)?

    func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions,
                     range: NSRange, changeInLength delta: Int) {
        guard !styling else { return }
        if mask.contains(.editedCharacters) { changeMarks?(range, delta, storage.string as NSString) }
        dirty = dirty.map { NSUnionRange($0, range) } ?? range
    }

    private var styling = false

    private func restyle() {
        guard let dirty else { return }
        let start = min(dirty.location, storage.length)
        let range = NSRange(location: start, length: min(dirty.upperBound, storage.length) - start)
        styling = true
        storage.beginEditing()
        for line in lines(in: range) where line.length > 0 { style(line) }
        storage.endEditing()
        styling = false
        self.dirty = nil
    }

    override func didChangeText() {
        restyle()
        // A bell moves with the end of its line, past the part the text system redraws.
        if !reminded.isEmpty { needsDisplay = true }
        super.didChangeText()
    }

    private func style(_ line: NSRange) {
        let mark = mark(in: line), heading = mark == nil && isHeading(line)
        for key in [.strikethroughStyle, .kern, .heading] as [NSAttributedString.Key] {
            storage.removeAttribute(key, range: line)
        }
        storage.enumerateAttribute(.strong, in: line) { strong, range, _ in
            storage.addAttribute(.font, value: Self.font(heading: heading, strong: strong != nil), range: range)
        }
        let start = storage.attribute(.item, at: line.location, effectiveRange: nil)
        storage.removeAttribute(.item, range: line)
        storage.addAttributes([.foregroundColor: NSColor.labelColor, .paragraphStyle: Self.paragraph(
            indent: mark == nil ? 0 : Self.indent, before: heading ? 6 : 0,
            after: mark?.isBox == true && (start as? String).flatMap(UUID.init).map(reminded.contains) == true ? 18 : 0)], range: line)
        if heading { storage.addAttribute(.heading, value: true, range: line) }
        guard let mark else { return }
        // Small enough that the sign's own font cannot make the line taller. The real one is drawn over it.
        let font = NSFont.systemFont(ofSize: 11)
        let sign = NSRange(location: line.location, length: 1), both = NSRange(location: line.location, length: 2)
        let width = (mark.prefix as NSString).size(withAttributes: [.font: font]).width
        storage.addAttribute(.font, value: font, range: both)
        storage.addAttribute(.kern, value: Self.indent - width, range: NSRange(location: line.location + 1, length: 1))
        storage.addAttribute(.foregroundColor, value: NSColor.clear, range: sign)
        guard mark.isBox else { return }
        storage.addAttribute(.item, value: start ?? UUID().uuidString, range: sign)
        guard mark == .done, line.length > 2 else { return }
        storage.addAttributes([.foregroundColor: NSColor.secondaryLabelColor,
                               .strikethroughStyle: NSUnderlineStyle.single.rawValue],
                              range: NSRange(location: line.location + 2, length: line.length - 2))
    }

    // MARK: Reminders

    /// Items to draw a bell after.
    var reminded = Set<UUID>() {
        didSet {
            guard reminded != oldValue else { return }
            // Lines with a bell leave room for it.
            dirty = NSRange(location: 0, length: storage.length)
            restyle()
            needsDisplay = true
        }
    }

    private func item(of line: NSRange) -> UUID? {
        guard line.length > 0 else { return nil }
        return (storage.attribute(.item, at: line.location, effectiveRange: nil) as? String).flatMap(UUID.init)
    }

    /// The item on the line at this position, if it is unchecked or will be again.
    func openItem(at location: Int) -> UUID? {
        let line = line(at: min(location, storage.length)), item = item(of: line)
        return mark(in: line) == .open || item.map(reminded.contains) == true ? item : nil
    }

    /// Unchecks items for a new round. Nobody typed this, so it is neither an edit nor something to undo.
    func open(_ items: [UUID]) {
        let items = Set(items), selection = selectedRange()
        for item in format?.items ?? [] where items.contains(item.id) && mark(in: line(at: item.at)) == .done {
            storage.replaceCharacters(in: NSRange(location: item.at, length: 1), with: String(Mark.open.rawValue))
        }
        guard dirty != nil else { return }
        restyle()
        setSelectedRange(selection)
        needsDisplay = true
    }

    /// The words of an item.
    func words(of item: UUID) -> NSRange? {
        guard let at = format?.items.first(where: { $0.id == item })?.at else { return nil }
        let line = line(at: at), words = text.substring(with: line).trimmingCharacters(in: .newlines)
        return NSRange(location: at + 2, length: max(0, words.utf16.count - 2))
    }

    private func drawBell(after line: NSRange) {
        guard let id = item(of: line), reminded.contains(id), let layoutManager else { return }
        let end = text.substring(with: line).trimmingCharacters(in: .newlines).utf16.count
        let glyph = layoutManager.glyphIndexForCharacter(at: line.location + end - 1)
        let row = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        let box = CGRect(x: textContainerOrigin.x + row.maxX + 5, y: textContainerOrigin.y + row.minY + (row.height - 3 - 11) / 2,
                         width: 11, height: 11)
        NSImage(systemSymbolName: "bell.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .regular).applying(.init(paletteColors: [.secondaryLabelColor])))?
            .draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: Boxes

    /// Where a line's bullet or box goes.
    private func place(of line: NSRange) -> CGRect? {
        guard mark(in: line) != nil, let layoutManager else { return nil }
        let glyph = layoutManager.glyphIndexForCharacter(at: line.location)
        let row = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let x = row.minX + layoutManager.location(forGlyphAt: glyph).x
        let height = row.height - 3
        return CGRect(x: textContainerOrigin.x + x, y: textContainerOrigin.y + row.minY + (height - 15) / 2,
                      width: 15, height: 15)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let layoutManager, let textContainer, storage.length > 0 else { return }
        let glyphs = layoutManager.glyphRange(forBoundingRect: dirtyRect, in: textContainer)
        for line in lines(in: layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)) {
            if mark(in: line)?.isBox == true { drawBell(after: line) }
            guard let box = place(of: line), box.intersects(dirtyRect) else { continue }
            let done = mark(in: line) == .done
            if mark(in: line) == .bullet {
                NSColor.labelColor.setFill()
                NSBezierPath(ovalIn: box.insetBy(dx: 5, dy: 5)).fill()
                continue
            }
            let colors: [NSColor] = done ? [.textBackgroundColor, accent.color] : [.secondaryLabelColor]
            NSImage(systemSymbolName: done ? "checkmark.square.fill" : "square", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 14, weight: .regular).applying(.init(paletteColors: colors)))?
                .draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    /// The line whose box is under the pointer.
    private func boxLine(_ event: NSEvent) -> NSRange? {
        guard storage.length > 0 else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let line = line(at: min(characterIndexForInsertion(at: point), storage.length))
        guard mark(in: line)?.isBox == true, let box = place(of: line) else { return nil }
        return box.insetBy(dx: -4, dy: -4).contains(point) ? line : nil
    }

    override func mouseDown(with event: NSEvent) {
        if let line = boxLine(event) { check([line]); return }
        super.mouseDown(with: event)
        if event.clickCount == 1, selectedRange().length == 0, storage.length > 0 {
            playLine?(line(at: min(selectedRange().location, storage.length)))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if boxLine(event) == nil { super.mouseMoved(with: event) } else { NSCursor.pointingHand.set() }
    }

    private func check(_ lines: [NSRange]) {
        let boxes = lines.filter { mark(in: $0)?.isBox == true }
        let mark = boxes.allSatisfy { mark(in: $0) == .done } ? Mark.open : .done
        let selection = selectedRange()
        for line in boxes { replace(NSRange(location: line.location, length: 1), with: String(mark.rawValue)) }
        setSelectedRange(selection)
    }

    /// Checks or unchecks the selected items.
    @objc func toggleChecked() { check(lines(in: selectedRange())) }

    // MARK: Changing format

    private func replace(_ range: NSRange, with string: String) {
        exact = true
        defer { exact = false }
        guard shouldChangeText(in: range, replacementString: string) else { return }
        storage.replaceCharacters(in: range, with: string)
        didChangeText()
    }

    private func set(_ key: NSAttributedString.Key, _ on: Bool, in range: NSRange) {
        guard range.length > 0, shouldChangeText(in: range, replacementString: nil) else { return }
        if on { storage.addAttribute(key, value: true, range: range) } else { storage.removeAttribute(key, range: range) }
        didChangeText()
    }

    @objc func toggleStrong() {
        let range = selectedRange()
        var on = typingAttributes[.strong] == nil
        if range.length > 0 {
            on = false
            storage.enumerateAttribute(.strong, in: range) { value, _, _ in if value == nil { on = true } }
            set(.strong, on, in: range)
        }
        typingAttributes[.strong] = on ? true : nil
        typingAttributes[.font] = Self.font(heading: typingAttributes[.heading] != nil, strong: on)
    }

    @objc func toggleHeading() {
        let on = !lines(in: selectedRange()).allSatisfy(isHeading)
        if on { setMark(nil) }
        lines(in: selectedRange()).forEach { set(.heading, on, in: $0) }
        typeHeading(on)
    }

    private func typeHeading(_ on: Bool) {
        typingAttributes[.heading] = on ? true : nil
        typingAttributes[.font] = Self.font(heading: on, strong: typingAttributes[.strong] != nil)
    }

    @objc func toggleBullets() { toggle { $0 == .bullet } to: { .bullet } }
    @objc func toggleChecklist() { toggle { $0?.isBox == true } to: { .open } }

    private func toggle(_ matches: (Mark?) -> Bool, to mark: () -> Mark) {
        setMark(lines(in: selectedRange()).allSatisfy { matches(self.mark(in: $0)) } ? nil : mark())
    }

    /// Gives every selected line this mark in place of the one it has.
    private func setMark(_ mark: Mark?) {
        var start = selectedRange().location, end = selectedRange().upperBound
        // Last line first, so the earlier positions stay right.
        for line in lines(in: selectedRange()).reversed() {
            let old = self.mark(in: line)
            if old == mark || (old?.isBox == true && mark?.isBox == true) { continue }
            let gone = old == nil ? 0 : 2, new = mark == nil ? 0 : 2
            replace(NSRange(location: line.location, length: gone), with: mark?.prefix ?? "")
            func moved(_ place: Int) -> Int {
                place < line.location ? place : max(place - gone, line.location) + new
            }
            if start != end, start == line.location { end = moved(end) } else { (start, end) = (moved(start), moved(end)) }
        }
        setSelectedRange(NSRange(location: start, length: end - start))
        if mark != nil { typeHeading(false) }
    }

    // MARK: Typing

    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        if string as? String == " " { convertTyped() }
    }

    /// Turns "# ", "- " and "[] " at the start of a line into the real thing.
    private func convertTyped() {
        let caret = selectedRange().location, line = line(at: caret)
        let typed = NSRange(location: line.location, length: caret - line.location)
        guard typed.length > 0, typed.length < 7 else { return }
        let mark: Mark?
        switch text.substring(with: typed).lowercased() {
        case "# ": mark = nil
        case "- ", "* ": mark = .bullet
        // The list of bullets may have started first.
        case "[] ", "[ ] ", "\u{2022} [] ", "\u{2022} [ ] ": mark = .open
        case "[x] ", "\u{2022} [x] ": mark = .done
        default: return
        }
        // A step of its own, so Undo brings back what was typed.
        breakUndoCoalescing()
        if let history, history.groupingLevel == 1, !history.isUndoing {
            history.endUndoGrouping()
            history.beginUndoGrouping()
        }
        history?.registerUndo(withTarget: self) { $0.setSelectedRange(NSRange(location: caret, length: 0)) }
        replace(typed, with: mark?.prefix ?? "")
        setSelectedRange(NSRange(location: typed.location + (mark == nil ? 0 : 2), length: 0))
        if mark == nil { set(.heading, true, in: self.line(at: typed.location)) }
        typeHeading(mark == nil)
    }

    override func insertNewline(_ sender: Any?) {
        let range = selectedRange(), line = line(at: range.location)
        if let mark = mark(in: line), range.location >= line.location + 2 {
            let words = text.substring(with: line).dropFirst(2)
            // Return on an empty item ends the list.
            if range.length == 0, words.allSatisfy(\.isNewline) { return setMark(nil) }
            typingAttributes[.item] = nil
            // At the start of the words, the new empty item goes above, so this item keeps its identity.
            if range == NSRange(location: line.location + 2, length: 0) {
                super.insertText((mark.isBox ? Mark.open : mark).prefix + "\n",
                                 replacementRange: NSRange(location: line.location, length: 0))
                // It took on the attributes of the box it was put in front of, identity included.
                storage.removeAttribute(.item, range: NSRange(location: line.location, length: 1))
                return restyle()
            }
            return super.insertText("\n" + (mark.isBox ? Mark.open : mark).prefix, replacementRange: range)
        }
        let heading = isHeading(line)
        super.insertNewline(sender)
        // What follows a heading is ordinary text, unless the heading was split in two.
        let next = self.line(at: selectedRange().location)
        guard heading, text.substring(with: next).allSatisfy(\.isNewline) else { return }
        set(.heading, false, in: next)
        typeHeading(false)
    }

    /// At the start of a list item or heading, the first press turns it into ordinary text.
    override func deleteBackward(_ sender: Any?) {
        let range = selectedRange(), line = line(at: range.location)
        if range.length == 0, range.location == line.location + 2, mark(in: line) != nil { return setMark(nil) }
        if range == NSRange(location: line.location, length: 0), isHeading(line) {
            set(.heading, false, in: line)
            return typeHeading(false)
        }
        super.deleteBackward(sender)
    }

    /// A change may not split a mark from its line. Joining a list line to the one above removes its mark,
    /// which would be stray in the middle of a line, and a change starting inside a mark takes all of it.
    override func shouldChangeText(in range: NSRange, replacementString string: String?) -> Bool {
        guard !exact, let string, history?.isUndoing != true, history?.isRedoing != true else {
            return super.shouldChangeText(in: range, replacementString: string)
        }
        let first = line(at: range.location)
        let start = mark(in: first) != nil && range.location == first.location + 1 ? first.location : range.location
        var end = range.upperBound
        let last = line(at: end), inside = end - last.location
        let clean = inside == 0 && (string.last?.isNewline == true || (string.isEmpty && first.location == start))
        if range.length > 0 || start != range.location, inside < 2, !clean, mark(in: last) != nil {
            end = last.location + 2
        }
        guard start != range.location || end != range.upperBound else {
            return super.shouldChangeText(in: range, replacementString: string)
        }
        replace(NSRange(location: start, length: end - start), with: string)
        setSelectedRange(NSRange(location: start + string.utf16.count, length: 0))
        return false
    }

    /// The cursor cannot sit in front of a bullet or box. Moving left from the first letter goes to the line above.
    /// A selection never starts between a mark and its space, which an input method could otherwise split.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        guard !exact, ranges.count == 1, let range = ranges.first?.rangeValue, range.upperBound <= storage.length else {
            return super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        }
        if range.length > 0 {
            let line = line(at: range.location), old = selectedRange()
            var start = range.location
            // Growing to the left takes the whole mark. Shrinking to the right leaves all of it.
            if mark(in: line) != nil, start == line.location + 1 {
                start = old.location == line.location && old.upperBound == range.upperBound ? line.location + 2 : line.location
            }
            let fixed = NSRange(location: start, length: range.upperBound - start)
            return super.setSelectedRanges([NSValue(range: fixed)], affinity: affinity, stillSelecting: stillSelecting)
        }
        let line = line(at: range.location), first = line.location + 2
        guard range.location < first, mark(in: line) != nil else {
            return super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        }
        let back = selectedRange() == NSRange(location: first, length: 0) && range.location == first - 1
        let place = back && line.location > 0 ? line.location - 1 : first
        super.setSelectedRanges([NSValue(range: NSRange(location: place, length: 0))], affinity: affinity,
                                stillSelecting: stillSelecting)
    }

    // MARK: Menu

    func formatItem() -> NSMenuItem {
        let menu = NSMenu(), picked = lines(in: selectedRange())
        func add(_ title: String, _ action: Selector, _ on: Bool, _ key: String = "") {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            item.state = on ? .on : .off
        }
        let at = selectedRange()
        add("Bold", #selector(toggleStrong), at.length > 0
            ? storage.attribute(.strong, at: at.location, effectiveRange: nil) != nil : typingAttributes[.strong] != nil, "b")
        add("Heading", #selector(toggleHeading), picked.allSatisfy(isHeading))
        add("Bulleted List", #selector(toggleBullets), picked.allSatisfy { mark(in: $0) == .bullet })
        add("Checklist", #selector(toggleChecklist), picked.allSatisfy { mark(in: $0)?.isBox == true })
        if picked.contains(where: { mark(in: $0)?.isBox == true }) {
            add("Checked", #selector(toggleChecked), picked.allSatisfy { mark(in: $0) == .done }, "\r")
        }
        let item = NSMenuItem(title: "Format", action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}
