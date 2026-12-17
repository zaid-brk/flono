import AppKit

@MainActor
final class App: NSObject, NSApplicationDelegate {
    let shortcut = Shortcut()
    var status: NSStatusItem!
    var store: Store!
    var panels = [Panel]()
    weak var lastFocused: Panel?
    var previous: CGRect?
    var started = false
    var defaults = UserDefaults.standard
    var background: Tint {
        Tint(rawValue: defaults.string(forKey: "backgroundTint") ?? "") ?? .pine
    }

    @objc func chooseTint(_ sender: NSMenuItem) {
        guard let choice = Tint(rawValue: sender.title) else { return }
        defaults.set(choice.rawValue, forKey: "backgroundTint")
        panels.forEach { $0.apply(choice) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let testing = CommandLine.arguments.contains("--qa")
            var root = URL.applicationSupportDirectory.appending(path: "FloatingNotes")
            if testing {
                let name = Bundle.main.bundleIdentifier == "com.zaidbrk.FloatingNotes.preview"
                    ? "FloatingNotes-Preview" : "FloatingNotes-QA"
                root = FileManager.default.temporaryDirectory.appending(path: name)
            }
            #if DEBUG
            if CommandLine.arguments.contains("--smoke-test") {
                root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                DispatchQueue.main.async { self.checkMenu() }
            }
            #endif
            store = try Store(url: root.appending(path: "notes.sqlite"))
            status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            status.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Floating Notes")
            status.button?.toolTip = "Floating Notes"
            status.menu = NSMenu()
            status.menu?.delegate = self
            if testing { toggle() }
            let choice = Binding(rawValue: defaults.string(forKey: "shortcut") ?? "") ?? .control
            if !CommandLine.arguments.contains("--smoke-test") { configure(choice) }
        } catch {
            show(error)
            NSApp.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) { shortcut.stop() }

    private func configure(_ choice: Binding) {
        do {
            try shortcut.start(choice) { [weak self] in
                if NSApp.modalWindow == nil { self?.toggle() }
            }
            defaults.set(choice.rawValue, forKey: "shortcut")
        } catch { show(error) }
    }

    @objc func chooseShortcut(_ item: NSMenuItem) {
        if let choice = Binding(rawValue: item.title) { configure(choice) }
    }

    func show(_ error: Error) { NSAlert(error: error).runModal() }

    @objc func toggle() {
        if panels.contains(where: { $0.isVisible }) {
            guard panels.allSatisfy({ $0.flush() }) else { return }
            let order = NSApp.orderedWindows.compactMap { $0 as? Panel }
            if order.count == panels.count { panels = order.reversed() }
            panels.forEach { $0.orderOut(nil) }
            return
        }
        if restoreGroup(), panels.isEmpty { open(Note()) }
    }

    private func restoreGroup() -> Bool {
        if !started {
            do {
                let drafts = try store.load().filter { !$0.saved }
                started = true
                for note in drafts.reversed() { open(note) }
            } catch { show(error); return false }
        }

        for panel in panels {
            panel.setFrame(fit(panel.frame), display: true)
            panel.orderFrontRegardless()
        }
        panels.last?.makeKeyAndOrderFront(nil)
        return true
    }

    func fit(_ rect: CGRect) -> CGRect {
        guard let screen = NSScreen.screens.max(by: { overlap($0, rect) < overlap($1, rect) }),
              let target = overlap(screen, rect) > 0 ? screen : NSScreen.main else { return rect }
        let area = target.visibleFrame
        let width = min(rect.width, area.width), height = min(rect.height, area.height)
        return CGRect(x: max(area.minX, min(rect.minX, area.maxX-width)),
                      y: max(area.minY, min(rect.minY, area.maxY-height)), width: width, height: height)
    }

    private func overlap(_ screen: NSScreen, _ rect: CGRect) -> CGFloat {
        let part = screen.visibleFrame.intersection(rect)
        return part.isNull ? 0 : part.width * part.height
    }

    @objc func newNote() {
        guard panels.contains(where: { $0.isVisible }) || restoreGroup() else { return }
        open(Note())
    }

    func open(_ note: Note) {
        if let panel = panels.first(where: { $0.note.id == note.id }) {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let center = NSScreen.main?.visibleFrame ?? .zero
        let initial = CGRect(x: center.midX-200, y: center.midY-220, width: 400, height: 440)
        let frame = note.frame ?? panels.last?.frame.offsetBy(dx: 24, dy: -24) ?? previous ?? initial
        let panel = Panel(note, store: store, frame: fit(frame))
        panel.apply(background)
        panel.didFocus = { [weak self, weak panel] in self?.lastFocused = panel }
        panel.report = { [weak self] in self?.show($0) }
        panel.didClose = { [weak self, weak panel] in
            self?.previous = panel?.frame
            self?.panels.removeAll { $0 === panel }
        }
        panels.append(panel)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(panel.editor)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        for panel in panels {
            panel.setFrame(fit(panel.frame), display: true)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        panels.allSatisfy { $0.flush() } ? .terminateNow : .terminateCancel
    }
}

extension App: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ label: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let entry = menu.addItem(withTitle: label, action: action, keyEquivalent: key)
            entry.target = self
            return entry
        }
        _ = item(panels.contains(where: { $0.isVisible }) ? "Hide Notes" : "Show Notes", #selector(toggle))
        _ = item("New Note", #selector(newNote), key: "n")
        let current = panels.first(where: { $0.isKeyWindow }) ?? lastFocused
        if let current, current.isVisible, panels.contains(current) {
            let save = item("Save and Exit", #selector(Panel.saveAndExit), key: "s")
            save.target = current
        }
        let colors = NSMenu()
        for choice in Tint.allCases {
            let entry = colors.addItem(withTitle: choice.rawValue, action: #selector(chooseTint), keyEquivalent: "")
            entry.target = self
            entry.state = background == choice ? .on : .off
            let swatch = NSImage(size: NSSize(width: 14, height: 14))
            swatch.lockFocus()
            choice.color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 1, y: 1, width: 12, height: 12)).fill()
            swatch.unlockFocus()
            entry.image = swatch
        }
        menu.addItem(withTitle: "Background Tint", action: nil, keyEquivalent: "").submenu = colors
        let shortcuts = NSMenu()
        for choice in Binding.allCases {
            let entry = shortcuts.addItem(withTitle: choice.rawValue, action: #selector(chooseShortcut), keyEquivalent: "")
            entry.target = self
            entry.state = shortcut.binding == choice ? .on : .off
        }
        menu.addItem(withTitle: "Shortcut", action: nil, keyEquivalent: "").submenu = shortcuts
        if shortcut.needsPermission {
            menu.addItem(withTitle: "Double Control needs Accessibility. Choose a shortcut above.", action: nil, keyEquivalent: "")
        }
        do {
            for note in try store.load().filter({ $0.saved }) {
                let name = String(note.text.split(separator: "\n").first?.prefix(40) ?? "")
                item(name.isEmpty ? "Untitled" : name, #selector(reopen)).representedObject = note
            }
        } catch { show(error) }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Floating Notes", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
    }

    @objc func reopen(_ sender: NSMenuItem) {
        guard panels.contains(where: { $0.isVisible }) || restoreGroup() else { return }
        if let note = sender.representedObject as? Note { open(note) }
    }
}

@main
enum Launcher {
    @MainActor static func main() {
        let app = NSApplication.shared
        let coordinator = App()
        app.setActivationPolicy(.accessory)
        app.delegate = coordinator
        withExtendedLifetime(coordinator) { app.run() }
    }
}
