import AppKit

/// Shown for a few seconds where a deleted note was. Never takes the keyboard.
final class Toast: FloatingPanel {
    override var canBecomeKey: Bool { false }

    static let seconds = 6.0
    let undoButton = TabButton()
    private var timer: Timer?
    private var undo: (() -> Void)?

    init() {
        super.init(frame: CGRect(origin: .zero, size: Panel.strip))
        // Deleting the last note hides the app to give the keyboard back. This stays.
        canHide = false
        let label = NSTextField(labelWithString: "Note deleted")
        label.font = .systemFont(ofSize: 13)
        label.textColor = .labelColor
        label.sizeToFit()
        label.setFrameOrigin(CGPoint(x: 18, y: (frame.height - label.frame.height) / 2))
        surface.addSubview(label)
        undoButton.style("Undo", self, #selector(undoPressed))
        undoButton.setFrameOrigin(CGPoint(x: frame.width - 12 - undoButton.frame.width,
                                          y: (frame.height - undoButton.frame.height) / 2))
        surface.addSubview(undoButton)
        // Reaching for the button should not be a race.
        surface.hover = { [weak self] in $0 ? self?.timer?.invalidate() : self?.countDown() }
    }

    func show(at frame: CGRect, undo: @escaping () -> Void) {
        self.undo = undo
        setFrame(frame, display: true)
        orderFrontRegardless()
        countDown()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: "Note deleted. Undo Delete is in the Floating Notes menu.",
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
        orderOut(nil)
    }

    @objc func undoPressed() { undo?() }
}
