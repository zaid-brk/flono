import AppKit

/// Every shortcut in one place. It takes the keyboard only for searching, so it can stay open next to a note
/// while typing.
final class CheatSheet: FloatingPanel, NSTextFieldDelegate {
    static let groups: [(String, [(String, String)])] = [
        ("Format as you type", [
            ("# and a space", "Heading"),
            ("- or * and a space", "Bulleted list"),
            ("[] or [ ] and a space", "Checklist"),
            ("[x] and a space", "Checked item"),
            ("Tab, \u{21E7}Tab in a list", "Move an item in or out"),
            ("Return on an empty item", "Move out, or end the list"),
            ("Backspace at the start", "Move out, or ordinary text"),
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
            ("\u{21E7}Tab (not nested), or \u{2191} at the start", "Back to the title"),
            ("Tab, then Return or Space", "Close, list, bookmark, expand"),
            ("Right-click", "Format, colors, tags and more"),
        ]),
        ("Images and drawing", [
            ("\u{2318}V or drag in", "Add an image"),
            ("Drag it, or its corner", "Move or resize"),
            ("Click it, then ⌘C", "Copy the image"),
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
            ("Click the bookmark", "Choose a bookmark"),
        ]),
        ("Library", [
            ("Menu bar", "Open Library"),
            ("⌘N in the library", "New note in this bookmark"),
            ("⌘F in the library", "Search notes"),
            ("⌘W in the library", "Save and close"),
            ("Click the ribbon", "Choose or edit bookmarks"),
            ("Drag a note to a bookmark", "File it there"),
            ("Double-click a bookmark", "Rename it"),
            ("Right-click", "File a note, edit a bookmark"),
        ]),
        ("All Notes", [
            ("\u{2318}K", "Open the list"),
            ("Type any words", "Search, or ask for a fact"),
            ("\u{2318}C on an answer", "Copy it"),
            ("\u{2191} \u{2193} and Return", "Pick a note"),
            ("#school", "Only notes with that tag"),
            ("Click a dot", "Only that bookmark color"),
            ("Esc or \u{2318}W", "Back to the note"),
        ]),
        ("Pull", [
            ("pull", "Ask your notes from any app"),
            ("Return", "Copy, or paste with Direct Paste"),
            ("⌘C", "Copy the selected answer"),
            ("Right-click", "Remember an answer or edit its phrase"),
            ("No match", "Add an answer"),
            ("Screenshots menu", "Choose or disconnect a folder"),
            ("\u{2318}Return", "Open the note or preview the screenshot"),
            ("Esc", "Back to where you were"),
        ]),
        ("Quick Capture", [
            ("T", "Save selected text"),
            ("Drag, or A then drag", "Save a screen area"),
            ("Esc or right-click", "Cancel capture"),
            ("⌥⌘Return", "Open original source"),
        ]),
        ("Anywhere", [
            ("", "Show or hide notes"),
            ("capture", "Open Quick Capture"),
            ("Services, New Flono Note", "Capture selected text"),
            ("\u{2318}/ in a note", "This cheat sheet"),
            ("\u{2318}F while it is open", "Find a shortcut"),
            ("Esc while searching", "Leave shortcut search"),
            ("⌘W or ⌘/ in the sheet", "Close cheat sheet"),
        ]),
    ]

    private static let top: CGFloat = 46

    /// From the top down, so the list hangs from the top when it is short.
    private final class Rows: NSView { override var isFlipped: Bool { true } }

    let closeButton = TabButton()
    let filter = NSTextField()
    /// The meanings shown, from the top.
    private(set) var shown = [String]()
    /// After the search or the sheet is closed, gives the keyboard back.
    var done: (() -> Void)?
    private var toggleKeys = "", pullKeys = "", captureKeys = ""
    /// Scrolls when the screen is too short for the whole sheet.
    private let scroll = NSScrollView()
    private let list = Rows()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 400, height: 100))
        title = "Cheat Sheet"
        // Only a click in the search field takes the keyboard.
        becomesKeyOnlyIfNeeded = true
        fill()
        setContentSize(CGSize(width: 400, height: Self.top + list.frame.height))
        scroll.frame = CGRect(x: 0, y: 0, width: 400, height: frame.height - Self.top)
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        surface.addSubview(scroll)
        filter.isBordered = false
        filter.drawsBackground = false
        filter.focusRingType = .none
        filter.font = .systemFont(ofSize: 15)
        filter.textColor = .labelColor
        filter.placeholderAttributedString = NSAttributedString(string: "Find a shortcut (\u{2318}F)", attributes: [
            .font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.secondaryLabelColor])
        filter.setAccessibilityLabel("Find a shortcut")
        filter.cell?.usesSingleLineMode = true
        filter.cell?.isScrollable = true
        filter.delegate = self
        filter.frame = CGRect(x: 18, y: frame.height - 33, width: frame.width - 66, height: 20)
        filter.autoresizingMask = [.width, .minYMargin]
        surface.addSubview(filter)
        let line = NSBox(frame: CGRect(x: 0, y: frame.height - 45, width: frame.width, height: 1))
        line.boxType = .separator
        line.autoresizingMask = [.width, .minYMargin]
        surface.addSubview(line)
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        closeButton.isBordered = false
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(dismiss)
        closeButton.frame = CGRect(x: frame.width - 36, y: frame.height - 35, width: 24, height: 24)
        closeButton.autoresizingMask = [.minXMargin, .minYMargin]
        surface.addSubview(closeButton)
        isMovableByWindowBackground = true
    }

    // MARK: Searching

    /// Spells out the signs, so that typing command or cmd finds them.
    private static func spelled(_ words: String) -> [String] {
        var words = words.lowercased()
        for (sign, name) in [("⌥", "option alt"), ("⌃", "control ctrl"), ("\u{2318}", "command cmd"), ("\u{21E7}", "shift"), ("\u{2191}", "up arrow"), ("\u{2193}", "down arrow")] {
            words = words.replacingOccurrences(of: sign, with: " \(name) ")
        }
        // A row that says Esc is found by the whole word too.
        return words.split { !$0.isLetter && !$0.isNumber }.map {
            switch $0 {
            case "esc": "escape"
            case "ctrl": "control"
            case "alt": "option"
            case "cmd": "command"
            default: String($0)
            }
        }
    }

    /// Every word typed has to start a word of the row or of its heading. Signs such as # are looked up as typed.
    static func matches(_ query: String, _ row: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces), wanted = spelled(query)
        if wanted.isEmpty { return query.isEmpty || row.contains(query) }
        let words = spelled(row)
        return wanted.allSatisfy { word in words.contains { $0.hasPrefix(word) } }
    }

    private func fill() {
        list.subviews.forEach { $0.removeFromSuperview() }
        shown = []
        var y: CGFloat = 12
        func place(_ words: String, _ color: NSColor, _ weight: NSFont.Weight, _ x: CGFloat, _ width: CGFloat) {
            let label = Self.label(words, color, weight)
            label.frame = CGRect(x: x, y: y, width: width, height: 18)
            list.addSubview(label)
        }
        let shortcuts = ["": toggleKeys, "pull": pullKeys, "capture": captureKeys]
        for (name, all) in Self.groups {
            let rows = all.map { (shortcuts[$0.0] ?? $0.0, $0.1) }
                .filter { Self.matches(filter.stringValue, "\($0.0) \($0.1) \(name)") }
            guard !rows.isEmpty else { continue }
            place(name, .secondaryLabelColor, .semibold, 20, 300)
            y += 23
            for (keys, meaning) in rows {
                place(keys, .labelColor, .medium, 20, 184)
                place(meaning, .labelColor, .regular, 208, 176)
                shown.append(meaning)
                y += 20
            }
            y += 10
        }
        if shown.isEmpty { place("No matches", .secondaryLabelColor, .regular, 20, 300) }
        list.setFrameSize(CGSize(width: 400, height: shown.isEmpty ? 40 : y + 4))
        list.scroll(.zero)
    }

    func controlTextDidChange(_ notification: Notification) {
        fill()
        NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
            .announcement: shown.count == 1 ? "1 shortcut" : "\(shown.count) shortcuts",
            .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func find() {
        makeKeyAndOrderFront(nil)
        makeFirstResponder(filter)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation) else { return false }
        stopSearching()
        return true
    }

    /// The sheet stays open with every row, next to the note.
    private func stopSearching() {
        makeFirstResponder(nil)
        filter.stringValue = ""
        fill()
        done?()
        // With no note to go back to, only leaving the screen for a moment lets go of the keyboard.
        if isKeyWindow {
            orderOut(nil)
            orderFrontRegardless()
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            switch event.charactersIgnoringModifiers {
            case "f": find(); return true
            case "w", "/": dismiss(); return true
            default: break
            }
        }
        return performEdit(event) || super.performKeyEquivalent(with: event)
    }

    private static func label(_ words: String, _ color: NSColor, _ weight: NSFont.Weight) -> NSTextField {
        let label = NSTextField(labelWithString: words)
        label.font = .systemFont(ofSize: 12, weight: weight)
        label.textColor = color
        return label
    }

    func show(_ binding: Binding, _ pull: Binding, _ capture: Binding = .off, at frame: CGRect) {
        toggleKeys = binding == .off ? "Menu bar icon" : binding.rawValue
        captureKeys = capture == .off ? "Menu bar icon" : capture.rawValue
        pullKeys = pull == .off ? "Menu bar icon" : pull.rawValue
        filter.stringValue = ""
        fill()
        setFrame(frame, display: true)
        orderFrontRegardless()
    }

    @objc func dismiss() {
        // First, or macOS picks the next window with the keyboard itself.
        if isKeyWindow { done?() }
        orderOut(nil)
    }
}
