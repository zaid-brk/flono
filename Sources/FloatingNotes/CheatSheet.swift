import AppKit

/// Every shortcut in one place. Never takes the keyboard, so it can stay open next to a note while typing.
final class CheatSheet: FloatingPanel {
    override var canBecomeKey: Bool { false }

    static let groups: [(String, [(String, String)])] = [
        ("Format as you type", [
            ("# and a space", "Heading"),
            ("- or * and a space", "Bulleted list"),
            ("[] or [ ] and a space", "Checklist"),
            ("[x] and a space", "Checked item"),
            ("Return on an empty item", "End the list"),
            ("Backspace at the start", "Back to ordinary text"),
            ("\u{2318}Z right after", "Keep what you typed"),
        ]),
        ("Text", [
            ("\u{2318}B", "Bold"),
            ("\u{2318}F", "Find in this note"),
            ("\u{2318}G, \u{21E7}\u{2318}G", "Next, previous match"),
            ("\u{2318}Return", "Check or uncheck an item"),
            ("\u{2318}Z, \u{21E7}\u{2318}Z", "Undo, redo"),
            ("\u{2318}A, \u{2318}C, \u{2318}X, \u{2318}V", "Select all, copy, cut, paste"),
            ("Return or Tab in the title", "Go to the text"),
            ("\u{21E7}Tab, or \u{2191} at the very start", "Back to the title"),
            ("Tab, then Return or Space", "Close, list, bookmark, expand"),
            ("Right-click", "Format, colors, tags and more"),
        ]),
        ("Images and drawing", [
            ("\u{2318}V or drag in", "Add an image"),
            ("Drag it, or its corner", "Move or resize"),
            ("Click it, then Delete", "Remove it"),
            ("\u{21E7}\u{2318}D", "Draw, and again to stop"),
            ("Esc", "Stop drawing"),
        ]),
        ("Notes", [
            ("\u{2318}N", "New note"),
            ("\u{2318}S", "Save and close"),
            ("\u{2318}W", "Close"),
            ("\u{2318}M or double-click the top", "Collapse or expand"),
            ("\u{21E7}\u{2318}R", "Remind me, or about this item"),
            ("\u{2318}Delete, outside the text", "Delete note"),
            ("Click the bookmark", "Bookmark color"),
        ]),
        ("All Notes", [
            ("\u{2318}K", "Open the list"),
            ("Type any words", "Search titles and text"),
            ("\u{2191} \u{2193} and Return", "Pick a note"),
            ("#school", "Only notes with that tag"),
            ("Click a dot", "Only that bookmark color"),
            ("Esc or \u{2318}W", "Back to the note"),
        ]),
        ("Anywhere", [
            ("", "Show or hide notes"),
            ("Services, New Flono Note", "Capture selected text"),
            ("\u{2318}/ in a note", "This cheat sheet"),
        ]),
    ]

    let closeButton = TabButton()
    private let toggleKeys = CheatSheet.label("", .labelColor, .medium)
    /// Scrolls when the screen is too short for the whole sheet.
    private let scroll = NSScrollView()
    private let list = NSView()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 400, height: 100))
        title = "Cheat Sheet"
        var y: CGFloat = 18
        func place(_ view: NSView, _ x: CGFloat, _ width: CGFloat) {
            view.frame = CGRect(x: x, y: y, width: width, height: 18)
            list.addSubview(view)
        }
        for (name, rows) in Self.groups.reversed() {
            for (keys, meaning) in rows.reversed() {
                let left = keys.isEmpty ? toggleKeys : Self.label(keys, .labelColor, .medium)
                place(left, 20, 184)
                place(Self.label(meaning, .labelColor, .regular), 208, 176)
                y += 20
            }
            y += 3
            place(Self.label(name, .secondaryLabelColor, .semibold), 20, 300)
            y += 30
        }
        setContentSize(CGSize(width: 400, height: y - 2))
        list.frame = surface.bounds
        scroll.frame = surface.bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        surface.addSubview(scroll)
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        closeButton.isBordered = false
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(dismiss)
        closeButton.frame = CGRect(x: frame.width - 36, y: frame.height - 36, width: 24, height: 24)
        closeButton.autoresizingMask = [.minXMargin, .minYMargin]
        surface.addSubview(closeButton)
        isMovableByWindowBackground = true
    }

    private static func label(_ words: String, _ color: NSColor, _ weight: NSFont.Weight) -> NSTextField {
        let label = NSTextField(labelWithString: words)
        label.font = .systemFont(ofSize: 12, weight: weight)
        label.textColor = color
        return label
    }

    func show(_ binding: Binding, at frame: CGRect) {
        toggleKeys.stringValue = binding == .off ? "Menu bar icon" : binding.rawValue
        setFrame(frame, display: true)
        list.scrollToVisible(CGRect(x: 0, y: list.bounds.maxY - 1, width: 1, height: 1))
        orderFrontRegardless()
    }

    @objc func dismiss() { orderOut(nil) }
}
