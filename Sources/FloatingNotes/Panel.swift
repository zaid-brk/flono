import AppKit

final class Panel: NSPanel, NSTextViewDelegate, NSWindowDelegate {
    override var canBecomeKey: Bool { true }
    let editor = NSTextView()
    private let tint = NSView()

    func apply(_ choice: Tint) {
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        tint.layer?.backgroundColor = choice.color.withAlphaComponent(opaque ? 1 : 0.62).cgColor
    }
    private(set) var note: Note
    private let store: Store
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
    var didFocus: (() -> Void)?
    var didClose: (() -> Void)?
    var report: ((Error) -> Void)?
    private var pending: Timer?

    init(_ note: Note, store: Store, frame: CGRect) {
        self.note = note
        self.store = store
        super.init(contentRect: frame, styleMask: [.borderless, .resizable, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        delegate = self
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        minSize = NSSize(width: 250, height: 170)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        let surface = NSVisualEffectView(frame: CGRect(origin: .zero, size: frame.size))
        surface.material = .hudWindow
        surface.state = .active
        surface.blendingMode = .behindWindow
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 16
        surface.layer?.masksToBounds = true
        contentView = surface

        // Tint only the backdrop so text and controls keep their full contrast.
        tint.frame = surface.bounds
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        surface.addSubview(tint)

        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")!,
                             target: self, action: #selector(requestClose))
        close.frame = CGRect(x: 10, y: frame.height - 32, width: 24, height: 24)
        close.autoresizingMask = [.minYMargin]
        close.isBordered = false
        surface.addSubview(close)

        let accent = NSColor(srgbRed: 0.79, green: 0.96, blue: 0.39, alpha: 1)
        let ribbon = CAShapeLayer()
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 0, y: 26), CGPoint(x: 12, y: 26),
                                CGPoint(x: 12, y: 0), CGPoint(x: 6, y: 4), .zero])
        path.closeSubpath()
        ribbon.path = path
        ribbon.fillColor = accent.cgColor
        let badge = NSView(frame: CGRect(x: frame.width-42, y: frame.height-26, width: 12, height: 26))
        badge.wantsLayer = true
        badge.layer?.addSublayer(ribbon)
        badge.autoresizingMask = [.minXMargin, .minYMargin]
        surface.addSubview(badge)

        let scroll = NSScrollView(frame: CGRect(x: 20, y: 18, width: frame.width-40, height: frame.height-58))
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        editor.frame = CGRect(origin: .zero, size: scroll.contentSize)
        editor.autoresizingMask = [.width]
        editor.isVerticallyResizable = true
        editor.textContainer?.widthTracksTextView = true
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.font = .systemFont(ofSize: 15)
        editor.textColor = .white
        editor.insertionPointColor = accent
        editor.string = note.text
        editor.setSelectedRange(NSRange(location: min(note.cursor, editor.string.utf16.count), length: 0))
        scroll.documentView = editor
        surface.addSubview(scroll)
        editor.delegate = self
        initialFirstResponder = editor
    }

    func textDidChange(_ notification: Notification) {
        note.modified = Date()
        // A continuous typing burst must not postpone the first write.
        guard pending?.isValid != true else { return }
        pending = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.snapshot()
                self.store.enqueue(self.note) { [weak self] error in self?.report?(error) }
            }
        }
    }

    private func snapshot() {
        pending?.invalidate()
        note.frame = frame
        note.text = editor.string
        note.cursor = editor.selectedRange().location
    }

    // An unsaved note holding only spaces or line breaks counts as empty.
    private var isBlankDraft: Bool {
        !note.saved && editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func flush(save: Bool = false, discard: Bool = false) -> Bool {
        snapshot()
        var value = note
        if discard || (save && isBlankDraft) { value.text = "" }
        if save && !value.text.isEmpty { value.saved = true }
        do {
            try store.flush(value)
            note = value
            return true
        } catch {
            report?(error)
            return false
        }
    }

    @objc func requestClose() {
        if windowShouldClose(self) { close() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if note.saved { return flush() }
        if isBlankDraft { return flush(discard: true) }
        switch askBeforeClosing() {
        case .save: return flush(save: true)
        case .discard: return flush(discard: true)
        case .cancel: return false
        }
    }

    @objc func saveAndExit() {
        if flush(save: true) { close() }
    }

    func windowDidBecomeKey(_ notification: Notification) { didFocus?() }

    func windowWillClose(_ notification: Notification) { didClose?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "w": requestClose()
            case "s": saveAndExit()
            case "n": (NSApp.delegate as? App)?.newNote()
            case "a": editor.selectAll(nil)
            case "c": editor.copy(nil)
            case "x": editor.cut(nil)
            case "v": editor.paste(nil)
            case "z": editor.undoManager?.undo()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
