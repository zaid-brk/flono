import AppKit

extension App {
    // Run inside the bundled process to exercise the real launch and termination paths.
    func checkMenu() {
        guard defaults !== UserDefaults.standard else { exit(6) }
        guard let menu = status.menu, let icon = status.button?.image,
              icon.isTemplate, icon.accessibilityDescription == "Flono", icon.size == NSSize(width: 18, height: 18),
              let file = Bundle.main.url(forResource: "Flono", withExtension: "icns"),
              NSImage(contentsOf: file)?.isValid == true,
              NSApp.activationPolicy() == .accessory, panels.isEmpty else { exit(1) }
        menuNeedsUpdate(menu)
        guard let show = menu.item(withTitle: "Show Notes"),
              let quit = menu.item(withTitle: "Quit Flono") else { exit(2) }
        guard let capture = menu.item(withTitle: "Quick Capture") else { exit(9) }
        menu.performActionForItem(at: menu.index(of: capture))
        guard capturing, let window = NSApp.keyWindow, window.title == "Capture" else { exit(10) }
        chooser.cancel()
        guard !capturing, !window.isVisible, panels.isEmpty, (try? store.load()) == [] else { exit(11) }
        print("Quick Capture opened and cancelled without saving")
        menu.performActionForItem(at: menu.index(of: show))
        guard panels.count == 1, let panel = panels.first, panel.isVisible,
              panel.firstResponder === panel.editor, panel.editor.string.isEmpty else { exit(3) }
        panel.editor.insertText("A", replacementRange: NSRange(location: 0, length: 0))
        guard panel.editor.string == "A" else { exit(4) }
        checkFocusReturn(panel)
        print("Quiet launch, status menu, Show Notes, focus, first character and focus return passed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(5) }
        menu.performActionForItem(at: menu.index(of: quit))
    }

    private func checkFocusReturn(_ panel: Panel) {
        let alert = NSAlert()
        RunLoop.main.add(Timer(timeInterval: 0.5, repeats: false) { _ in NSApp.abortModal() }, forMode: .modalPanel)
        _ = alert.runModal()
        alert.window.orderOut(nil)
        toggle()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        guard !panel.isVisible, NSWorkspace.shared.frontmostApplication != .current else { exit(7) }
        toggle()
        guard panel.isVisible, panel.isKeyWindow, panel.firstResponder === panel.editor,
              panel.editor.string == "A" else { exit(8) }
    }
}

extension App {
    /// Only run in the fresh, temporary library created by --qa --smoke-test.
    func previewLibrary() {
        guard defaults !== UserDefaults.standard, CommandLine.arguments.contains("--smoke-test") else { return }
        if CommandLine.arguments.contains("--preview-light") { NSApp.appearance = NSAppearance(named: .aqua) }
        if CommandLine.arguments.contains("--preview-dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        let school = Bookmark(name: "University", accent: .sky)
        let course = Bookmark(name: "CSCE 421", accent: .coral, parentID: school.id)
        let ideas = Bookmark(name: "Project ideas", accent: .mint)
        let meetings = Bookmark(name: "Meetings", accent: .honey)
        saveBookmarks([school, course, ideas, meetings])
        let examples = [
            ("Gradient descent", "A smaller learning rate makes each step shorter.\n\nTry the same starting point with three different rates. Plot the loss after each step.\n\n☐ Compare the curves before Thursday", course),
            ("Lab meeting", "We picked a date for the first demo.", meetings),
            ("Linear regression", "Review the cost function and gradient descent.", course),
            ("Campus map", "Show the quiet study rooms near my next class.", ideas),
            ("Office hours", "Bring the marked-up practice exam.", school)]
        do {
            for (i, example) in examples.enumerated() {
                var note = Note(text: example.1, saved: true, modified: Date().addingTimeInterval(-Double(i * 86400)),
                                title: example.0, accent: example.2.accent, bookmarkID: example.2.id)
                if i == 1 {
                    let recording = Meeting(duration: 5, transcript: "Let's run the first demo on Thursday. I'll book the room.",
                                            summary: "Decisions\nFirst demo on Thursday.\n\nAction items\nBook the room.",
                                            marks: [.init(offset: 0, seconds: 1)])
                    note.meetings = [recording]
                    let url = store.url.deletingLastPathComponent().appending(path: "fixture.caf")
                    let recorder = try MeetingAudioRecorder(url: url)
                    recorder.mix(Array(repeating: 0, count: 80000), at: 0)
                    try recorder.finish()
                    try store.importAudio(recording.id, from: url)
                }
                try store.flush(note)
            }
            showLibrary()
            if CommandLine.arguments.contains("--preview-player"), let lab = try savedNotes().first(where: { !$0.meetings.isEmpty }) {
                library?.onSelect?(lab.id)
                if let panel = embedded { self.meetings.play(lab.meetings[0], in: panel) }
            }
        } catch { show(error) }
    }
}
