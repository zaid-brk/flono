import AppKit

/// Shown for a few seconds where a deleted note was. Never takes the keyboard.
final class Toast: FloatingPanel {
    override var canBecomeKey: Bool { false }

    static let seconds = 6.0
    let undoButton = TabButton()
    let changeButton = TabButton()
    private var change: (() -> Void)?
    private let label = NSTextField(labelWithString: "")
    private var timer: Timer?
    private var undo: (() -> Void)?

    init() {
        super.init(frame: CGRect(origin: .zero, size: Panel.strip))
        // Deleting the last note hides the app to give the keyboard back. This stays.
        canHide = false
        label.stringValue = "Note deleted"
        label.font = .systemFont(ofSize: 13)
        label.textColor = .labelColor
        label.sizeToFit()
        label.setFrameOrigin(CGPoint(x: 18, y: (frame.height - label.frame.height) / 2))
        surface.addSubview(label)
        undoButton.style("Undo", self, #selector(undoPressed))
        undoButton.setFrameOrigin(CGPoint(x: frame.width - 12 - undoButton.frame.width,
                                          y: (frame.height - undoButton.frame.height) / 2))
        surface.addSubview(undoButton)
        changeButton.style("Change", self, #selector(changePressed))
        changeButton.isHidden = true
        surface.addSubview(changeButton)
        // Reaching for the button should not be a race.
        surface.hover = { [weak self] in $0 ? self?.timer?.invalidate() : self?.countDown() }
    }

    func show(at frame: CGRect, undo: @escaping () -> Void) {
        show("Note deleted", at: frame, button: "Undo", action: undo)
    }

    func show(_ message: String, at frame: CGRect, button: String? = nil, change: (() -> Void)? = nil, action: (() -> Void)? = nil) {
        undo = action
        label.stringValue = message
        undoButton.isHidden = button == nil
        undoButton.style(button ?? "", self, #selector(undoPressed))
        undoButton.setFrameOrigin(CGPoint(x: frame.width - 12 - undoButton.frame.width, y: (frame.height - 24) / 2))
        self.change = change
        changeButton.isHidden = change == nil
        changeButton.setFrameOrigin(CGPoint(x: undoButton.frame.minX - changeButton.frame.width - 4, y: (frame.height - 24) / 2))
        label.lineBreakMode = .byTruncatingTail
        label.frame.size.width = (button == nil ? frame.width - 16 : (change == nil ? undoButton : changeButton).frame.minX - 4) - label.frame.minX
        setFrame(frame, display: true)
        orderFrontRegardless()
        countDown()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: button == "Undo" ? "Note deleted. Undo Delete is in the Flono menu." : message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func countDown() {
        timer?.invalidate()
        guard isVisible else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    func dismiss() {
        timer?.invalidate()
        undo = nil
        change = nil
        orderOut(nil)
    }

    @objc func changePressed() {
        timer?.invalidate()
        change?()
        countDown()
    }

    @objc func undoPressed() { undo?() }
}
