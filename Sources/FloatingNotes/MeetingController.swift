import AppKit
import AVFoundation

extension App {
    @objc func stopMeeting() { meetings.stop() }
}

@MainActor
final class MeetingController: NSObject {
    unowned let app: App
    let engine = MeetingEngine()
    lazy var player = MeetingPlayer()
    private(set) weak var active: Panel?
    private var file: URL?
    private var stopping = false
    private var processing = Set<UUID>()
    private var liveWindow: NSPanel?
    private let liveText = NSTextView()
    private var clock: Timer?

    init(app: App) { self.app = app }

    func canLeave(_ panel: Panel) -> Bool {
        guard panel === active else { return true }
        app.show(StorageError(message: "Stop the recording before closing this note."))
        return false
    }

    func canReplaceLibrary() -> Bool {
        if let active { return canLeave(active) }
        return true
    }

    func open(_ panel: Panel) {
        if panel === active { stop(); return }
        let menu = NSMenu()
        func entry(_ title: String, _ action: Selector, _ value: Any) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = value
        }
        if active == nil { entry("Record Meeting…", #selector(configure), panel) }
        else { entry("Stop Recording", #selector(stop), panel) }
        if !panel.note.meetings.isEmpty { menu.addItem(.separator()) }
        for meeting in panel.note.meetings.reversed() {
            let date = meeting.date.formatted(date: .abbreviated, time: .standard)
            let state = processing.contains(meeting.id) ? "Processing" : Self.time(meeting.duration)
            entry("\(date)   \(state)", #selector(viewRecording), [panel.note.id, meeting.id])
        }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: -4), in: panel.recordButton)
    }

    @objc private func viewRecording(_ sender: NSMenuItem) {
        guard let ids = sender.representedObject as? [UUID], ids.count == 2,
              let panel = app.panels.first(where: { $0.note.id == ids[0] }),
              let meeting = panel.note.meetings.first(where: { $0.id == ids[1] }) else { return }
        play(meeting, in: panel)
    }

    func play(_ meeting: Meeting, in panel: Panel, at seconds: TimeInterval? = nil) {
        guard active == nil else { return }
        let id = panel.note.id
        player.retry = { [weak self] recording in
            guard let self, !self.processing.contains(recording) else { return }
            let note = self.app.panels.first { $0.note.id == id }?.current ?? (try? self.app.store.savedNote(id))
            guard let value = note?.meetings.first(where: { $0.id == recording }) else { return }
            self.process(value, noteID: id)
        }
        player.show(meeting, store: app.store, from: seconds)
    }

    @objc private func configure(_ sender: NSMenuItem) {
        guard active == nil, let panel = sender.representedObject as? Panel else { return }
        let alert = NSAlert()
        alert.messageText = "Record meeting"
        alert.informativeText = "Get everyone's permission first. Computer audio includes other apps. Audio and English transcripts stay on this Mac."
        let input = NSPopUpButton()
        input.addItems(withTitles: ["Microphone", "Computer audio", "Microphone and computer audio"])
        let live = NSButton(checkboxWithTitle: "Show live transcript", target: nil, action: nil)
        let options = NSStackView(views: [input, live])
        options.orientation = .vertical
        options.alignment = .leading
        options.frame = CGRect(x: 0, y: 0, width: 290, height: 58)
        alert.accessoryView = options
        alert.addButton(withTitle: "Start Recording")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn,
              let mode = MeetingEngine.Input(rawValue: input.indexOfSelectedItem) else { return }
        start(panel, input: mode, live: live.state == .on)
    }

    private func start(_ panel: Panel, input: MeetingEngine.Input, live: Bool) {
        guard active == nil else { return }
        player.stopPlayback()
        active = panel
        let url = app.store.url.deletingLastPathComponent().appending(path: "Meeting-\(UUID().uuidString).caf")
        file = url
        Task {
            do {
                try await engine.start(url: url, input: input, live: live) { [weak self] text in
                    guard let self, self.active != nil else { return }
                    self.liveText.string = text
                    self.liveText.scrollToEndOfDocument(nil)
                }
                panel.recording = Meeting()
                panel.updateRecordingIcon()
                if live { showLive() }
                tick()
                clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tick() }
                }
            } catch {
                active = nil
                file = nil
                try? FileManager.default.removeItem(at: url)
                app.show(error)
            }
        }
    }

    private func showLive() {
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
                             styleMask: [.titled, .resizable, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Live transcript"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.hidesOnDeactivate = false
        let scroll = NSScrollView(frame: window.contentView!.bounds)
        scroll.hasVerticalScroller = true
        liveText.frame = scroll.bounds
        liveText.autoresizingMask = [.width]
        liveText.textContainer?.widthTracksTextView = true
        liveText.isEditable = false
        liveText.textContainerInset = NSSize(width: 12, height: 12)
        liveText.font = .systemFont(ofSize: 15)
        liveText.string = engine.liveAvailable ? "Listening for English speech…" : "On-device English transcription is unavailable. Recording continues."
        scroll.documentView = liveText
        window.contentView = scroll
        window.center()
        window.orderFrontRegardless()
        liveWindow = window
    }

    private static func time(_ seconds: TimeInterval) -> String {
        let value = Int(max(0, seconds))
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    private func tick() {
        app.status?.button?.title = " ● " + Self.time(engine.elapsed)
    }

    @objc func stop() {
        guard let panel = active, panel.recording != nil, let file, !stopping else { return }
        stopping = true
        clock?.invalidate()
        liveWindow?.close()
        liveWindow = nil
        app.status?.button?.title = " Saving"
        Task {
            defer {
                active = nil
                self.file = nil
                stopping = false
                panel.recording = nil
                panel.updateRecordingIcon()
                app.status?.button?.title = ""
                liveText.string = ""
            }
            var errorOnStop: Error?
            do { try await engine.stop() } catch { errorOnStop = error }
            do {
                let audio = try AVAudioFile(forReading: file)
                guard audio.length > 0 else { throw errorOnStop ?? MeetingEngineError.invalidAudio }
                let id = panel.recording!.id
                let store = app.store!
                try await Task.detached(priority: .userInitiated) { try store.importAudio(id, from: file) }.value
                var meeting = panel.recording!
                meeting.duration = Double(audio.length) / audio.processingFormat.sampleRate
                guard panel.saveMeeting(meeting) else { throw StorageError(message: "Could not attach audio to the note.") }
                if let errorOnStop { app.show(errorOnStop) }
                try? FileManager.default.removeItem(at: file)
                process(meeting, noteID: panel.note.id)
            } catch {
                app.show(StorageError(message: error.localizedDescription + "\nRecording recovery path: " + file.path))
            }
        }
    }

    private func process(_ meeting: Meeting, noteID: UUID) {
        guard processing.insert(meeting.id).inserted else { return }
        let store = app.store!
        let audio = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".caf")
        Task {
            defer {
                processing.remove(meeting.id)
                try? FileManager.default.removeItem(at: audio)
            }
            var finished = meeting
            do {
                if finished.transcript.isEmpty {
                    try await Task.detached(priority: .utility) { try store.exportAudio(meeting.id, to: audio) }.value
                    finished.transcript = try await engine.transcribe(url: audio)
                    guard try persist(finished, noteID: noteID, store: store) else { return }
                }
                finished.summary = try await engine.summarize(finished.transcript)
                _ = try persist(finished, noteID: noteID, store: store)
            } catch {
                if app.store === store { app.show(error) }
            }
        }
    }

    private func persist(_ meeting: Meeting, noteID: UUID, store: Store) throws -> Bool {
        guard app.store === store else { return false }
        if let panel = app.panels.first(where: { $0.note.id == noteID }) {
            guard panel.note.meetings.contains(where: { $0.id == meeting.id }) else { return false }
            guard panel.saveMeeting(meeting) else { return false }
            player.updateIfVisible(meeting)
            return true
        }
        guard var note = try store.savedNote(noteID), let i = note.meetings.firstIndex(where: { $0.id == meeting.id }) else { return false }
        note.meetings[i].transcript = meeting.transcript
        note.meetings[i].summary = meeting.summary
        try store.flush(note)
        player.updateIfVisible(meeting)
        return true
    }
}
