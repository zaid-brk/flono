import AppKit
import AVFoundation

@MainActor
final class MeetingPlayer: NSWindow, NSWindowDelegate {
    var retry: ((UUID) -> Void)?
    private var meetingID: UUID?
    private var request = UUID()
    private var file: URL?
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private let playButton = NSButton()
    private let seek = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let elapsed = NSTextField(labelWithString: "0:00")
    private let total = NSTextField(labelWithString: "0:00")
    private let marks = NSPopUpButton()
    private let status = NSTextField(labelWithString: "")
    private let retryButton = NSButton(title: "Retry Processing", target: nil, action: nil)
    private let find = NSButton()
    private let tabs = NSTabView()
    private let transcript = NSTextView()
    private let summary = NSTextView()

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 600, height: 480),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        title = "Meeting"
        minSize = CGSize(width: 520, height: 320)
        isReleasedWhenClosed = false
        delegate = self
        center()

        playButton.bezelStyle = .rounded
        playButton.imagePosition = .imageOnly
        playButton.target = self
        playButton.action = #selector(togglePlayback)
        seek.target = self
        seek.action = #selector(scrub)
        seek.isContinuous = true
        seek.setAccessibilityLabel("Playback Position")
        for label in [elapsed, total] {
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            label.setContentHuggingPriority(.required, for: .horizontal)
        }
        elapsed.setAccessibilityLabel("Elapsed Time")
        total.setAccessibilityLabel("Duration")
        marks.target = self
        marks.action = #selector(seekMark)
        marks.setAccessibilityLabel("Marked Times")
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        retryButton.target = self
        retryButton.action = #selector(retryProcessing)
        find.bezelStyle = .rounded
        find.imagePosition = .imageOnly
        find.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Find")
        find.setAccessibilityLabel("Find in Text")
        find.toolTip = "Find in Text (Command-F)"
        find.target = self
        find.action = #selector(showFind)
        tabs.addTabViewItem(page("Transcript", text: transcript))
        tabs.addTabViewItem(page("Summary draft", text: summary))

        let controls = NSStackView(views: [playButton, elapsed, seek, total])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 10
        let footer = NSStackView(views: [status, find, marks, retryButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controls.setContentHuggingPriority(.required, for: .vertical)
        footer.setContentHuggingPriority(.required, for: .vertical)
        tabs.setContentHuggingPriority(.defaultLow, for: .vertical)
        let separator = NSBox()
        separator.boxType = .separator
        let stack = NSStackView(views: [controls, separator, tabs, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(stack)
        contentView = view
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor), stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            controls.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            separator.widthAnchor.constraint(equalTo: controls.widthAnchor), tabs.widthAnchor.constraint(equalTo: controls.widthAnchor),
            footer.widthAnchor.constraint(equalTo: controls.widthAnchor), playButton.widthAnchor.constraint(equalToConstant: 40),
            elapsed.widthAnchor.constraint(greaterThanOrEqualToConstant: 46), total.widthAnchor.constraint(greaterThanOrEqualToConstant: 46)
        ])
        refresh()
    }

    private func page(_ title: String, text: NSTextView) -> NSTabViewItem {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.font = .systemFont(ofSize: 14)
        text.textColor = .labelColor
        text.textContainerInset = CGSize(width: 14, height: 12)
        text.minSize = .zero
        text.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.containerSize = CGSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        text.frame = scroll.contentView.bounds
        text.usesFindBar = true
        text.setAccessibilityLabel(title)
        scroll.documentView = text
        let item = NSTabViewItem(identifier: title)
        item.label = title
        item.view = scroll
        return item
    }

    func updateIfVisible(_ meeting: Meeting) {
        guard isVisible, meetingID == meeting.id else { return }
        updateText(meeting)
    }

    private func updateText(_ meeting: Meeting) {
        if transcript.string != meeting.transcript { transcript.string = meeting.transcript }
        if summary.string != meeting.summary { summary.string = meeting.summary }
        retryButton.isHidden = !meeting.transcript.isEmpty && !meeting.summary.isEmpty
    }

    func show(_ meeting: Meeting, store: Store, from seconds: TimeInterval? = nil) {
        updateText(meeting)
        marks.removeAllItems()
        marks.addItem(withTitle: "Marked Times")
        for time in Set(meeting.marks.map(\.seconds)).sorted() where time.isFinite && time >= 0 {
            marks.addItem(withTitle: Self.time(time))
            marks.lastItem?.representedObject = time
        }
        marks.isHidden = marks.numberOfItems == 1
        if meetingID != meeting.id || seconds != nil { tabs.selectTabViewItem(at: 0) }
        makeKeyAndOrderFront(nil)
        if meetingID == meeting.id, let player {
            if let seconds {
                player.currentTime = max(0, min(seconds, player.duration))
                player.play()
                refresh()
            }
            return
        }
        stopPlayback()
        meetingID = meeting.id
        total.stringValue = Self.time(meeting.duration)
        status.stringValue = "Loading Recording…"
        let token = request
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try store.exportAudio(meeting.id, to: url) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request == token else { try? FileManager.default.removeItem(at: url); return }
                do {
                    try result.get()
                    let audio = try AVAudioPlayer(contentsOf: url)
                    self.file = url
                    self.player = audio
                    audio.prepareToPlay()
                    if let seconds {
                        audio.currentTime = max(0, min(seconds, audio.duration))
                        audio.play()
                    }
                    self.timer = Timer.scheduledTimer(timeInterval: 0.2, target: self, selector: #selector(self.refresh), userInfo: nil, repeats: true)
                    self.status.stringValue = ""
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    self.status.stringValue = "Recording unavailable"
                }
                self.refresh()
            }
        }
    }

    func stopPlayback() {
        request = UUID()
        meetingID = nil
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
        refresh()
    }

    @objc private func togglePlayback() {
        guard let player else { return }
        if player.isPlaying { player.pause() }
        else {
            if player.currentTime >= player.duration { player.currentTime = 0 }
            player.play()
        }
        refresh()
    }

    @objc private func scrub() {
        player?.currentTime = seek.doubleValue
        refresh()
    }

    @objc private func seekMark() {
        defer { marks.selectItem(at: 0) }
        guard let player, let time = marks.selectedItem?.representedObject as? Double else { return }
        player.currentTime = min(time, player.duration)
        player.play()
        refresh()
    }

    @objc private func retryProcessing() {
        if let meetingID { retry?(meetingID) }
    }

    @objc private func refresh() {
        let playing = player?.isPlaying == true
        let label = playing ? "Pause" : "Play"
        playButton.image = NSImage(systemSymbolName: playing ? "pause.fill" : "play.fill", accessibilityDescription: label)
        playButton.setAccessibilityLabel(label)
        playButton.isEnabled = player != nil
        seek.isEnabled = player != nil
        marks.isEnabled = player != nil
        seek.maxValue = max(1, player?.duration ?? 0)
        seek.doubleValue = player?.currentTime ?? 0
        elapsed.stringValue = Self.time(seek.doubleValue)
        if let player { total.stringValue = Self.time(player.duration) }
    }

    private static func time(_ seconds: TimeInterval) -> String {
        let value = seconds.isFinite ? max(0, Int(seconds)) : 0
        if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) }
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    @objc private func showFind() {
        let text = tabs.selectedTabViewItem === tabs.tabViewItem(at: 0) ? transcript : summary
        makeFirstResponder(text)
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        text.performTextFinderAction(item)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == .command, event.charactersIgnoringModifiers == "f" {
            showFind()
            return true
        }
        return performEdit(event) || super.performKeyEquivalent(with: event)
    }

    func windowWillClose(_ notification: Notification) { stopPlayback() }
}
