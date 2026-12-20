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
