import AppKit

/// What a new user sees once: where Flono is, its shortcuts, and the permissions with a way to their settings.
final class Welcome: FloatingPanel {
    var access = CaptureAccess()
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Runs every second while the panel is open, as macOS does not say when a permission changes.
    var check: (() -> Void)?
    var start: (() -> Void)?
    /// After closing without a new note, gives the keyboard back.
    var done: (() -> Void)?
    private(set) var textButton = TabButton(), screenButton = TabButton()
    let noteButton = TabButton()
    private var allowed = [NSTextField]()
    private var timer: Timer?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 400, height: 336))
        title = "Welcome to Flono"
        // Buttons act on the first click, also while System Settings is in front.
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = true
    }

    @discardableResult private func place(_ words: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ x: CGFloat, _ top: CGFloat,
                       _ width: CGFloat) -> NSTextField {
        let label = NSTextField(labelWithString: words)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.frame = CGRect(x: x, y: frame.height - top - size - 6, width: width, height: size + 6)
        surface.addSubview(label)
        return label
    }

    private func line(_ top: CGFloat) {
        let line = NSBox(frame: CGRect(x: 20, y: frame.height - top, width: frame.width - 40, height: 1))
        line.boxType = .separator
        surface.addSubview(line)
    }

    private func set(_ button: TabButton, _ words: String, _ action: Selector, _ top: CGFloat) {
        button.title = words
        button.bezelStyle = .push
        button.target = self
        button.action = action
        button.sizeToFit()
        button.setFrameOrigin(CGPoint(x: frame.width - 20 - button.frame.width, y: frame.height - top - button.frame.height))
        surface.addSubview(button)
    }

    func fill(_ notes: Binding, _ pull: Binding, _ capture: Binding) {
        surface.subviews.filter { $0 !== backdrop }.forEach { $0.removeFromSuperview() }
        place("Flono is in your menu bar", 17, .semibold, .labelColor, 20, 20, 360)
        for (row, (binding, meaning)) in [(notes, "Show or hide notes"), (pull, "Ask your notes"), (capture, "Capture text or a screen area")].enumerated() {
            let top = 58 + CGFloat(row) * 22
            place(binding == .off ? "Menu bar icon" : binding.rawValue, 12, .medium, .labelColor, 20, top, 170)
            place(meaning, 12, .regular, .labelColor, 194, top, 186)
        }
        line(138)
        place("Permissions", 12, .semibold, .secondaryLabelColor, 20, 152, 300)
        place("Accessibility", 13, .medium, .labelColor, 20, 178, 230)
        place("Double Control and capturing text", 11, .regular, .secondaryLabelColor, 20, 197, 230)
        place("Screen Recording", 13, .medium, .labelColor, 20, 226, 230)
        place("Capturing an area. Flono may reopen.", 11, .regular, .secondaryLabelColor, 20, 245, 250)
        line(278)
        set(textButton, "Open Settings", #selector(allowText), 184)
        textButton.setAccessibilityLabel("Open Accessibility settings")
        set(screenButton, "Open Settings", #selector(allowScreen), 232)
        screenButton.setAccessibilityLabel("Open Screen Recording settings")
        set(noteButton, "New Note", #selector(newNote), 292)
        noteButton.keyEquivalent = "\r"
        allowed = [188, 236].map {
            let label = place("Allowed", 13, .regular, .labelColor, 280, $0, 100)
            label.alignment = .right
            return label
        }
        refresh()
    }

    func refresh() {
        for (button, label, isAllowed) in [(textButton, allowed[0], access.trusted()), (screenButton, allowed[1], access.screenAllowed())] {
            button.isHidden = isAllowed
            label.isHidden = !isAllowed
        }
    }

    func show(at frame: CGRect) {
        setFrame(frame, display: true)
        makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(); self?.check?() }
        }
    }

    // Asking puts Flono in the list there, so only the switch is left.
    @objc func allowText() {
        access.askForText()
        moveAside()
        open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc func allowScreen() {
        access.askForScreen()
        moveAside()
        open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    /// The switches in System Settings are on its right side.
    private func moveAside() {
        guard let area = screen?.visibleFrame else { return }
        setFrameOrigin(CGPoint(x: area.minX + 16, y: frame.minY))
    }

    @objc func newNote() {
        close()
        start?()
    }

    func dismiss() {
        close()
        done?()
    }

    override func close() {
        timer?.invalidate()
        orderOutToOtherApp()
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers == "w" { dismiss(); return true }
        return super.performKeyEquivalent(with: event)
    }
}

extension App {
    /// True once, for someone without any notes. Someone who has notes knows Flono.
    func isNewUser() -> Bool {
        guard !defaults.bool(forKey: "welcomed") else { return false }
        // Drafts and deleted notes too.
        guard let notes = try? store.load(), store.unreadable.isEmpty else { return false }
        defaults.set(true, forKey: "welcomed")
        return notes.isEmpty
    }

    /// In the corner below the menu bar icons.
    @objc func showWelcome() {
        let layout = placement, screen = layout.fallback, size = welcome.frame.size
        tint(welcome, background)
        welcome.check = { [weak self] in self?.shortcut.retry() }
        welcome.start = { [weak self] in self?.newNote() }
        welcome.done = { [weak self] in self?.returnFocus() }
        welcome.fill(shortcut.binding, pullShortcut.binding, captureShortcut.binding)
        welcome.show(at: layout.fit(CGRect(x: screen.maxX - size.width - 16, y: screen.maxY - size.height - 16,
                                           width: size.width, height: size.height)))
    }
}
