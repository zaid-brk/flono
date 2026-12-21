import AppKit
import Carbon.HIToolbox

/// Keep only the original field identity and selection range. Never read its contents.
struct PasteTarget {
    let insert: (String) -> Bool

    func paste(_ value: String) -> Bool {
        guard !value.isEmpty, value.rangeOfCharacter(from: .controlCharacters) == nil,
              value.rangeOfCharacter(from: .newlines) == nil else { return false }
        return insert(value)
    }

    static func supports(_ bundle: String, role: String, subrole: String?) -> Bool {
        let terminals = ["terminal", "iterm", "ghostty", "wezterm", "alacritty", "kitty", "warp", "hyper", "tabby", "rio.terminal", "termius", "vscode", "cursor", "zed", "jetbrains"]
        return !terminals.contains(where: { bundle.lowercased().contains($0) })
            && bundle != "com.todesktop.230313mzl4w4u92" // Cursor
            && [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
            && subrole != kAXSecureTextFieldSubrole
    }

    /// Chrome was observed to report success for AXSelectedText without changing the field.
    /// Brave, Edge and Arc are assumed to do the same because they share Chromium.
    static func needsMenuPaste(_ bundle: String) -> Bool {
        ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser"].contains(bundle)
    }

    @MainActor static func focused() -> Self? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication, app != .current,
              let bundle = app.bundleIdentifier else { return nil }
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.15)
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
            return result
        }
        func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
            guard let value = attribute(node, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            let item = value as! AXUIElement
            AXUIElementSetMessagingTimeout(item, 0.15)
            return item
        }
        guard let window = element(root, kAXFocusedWindowAttribute),
              let field = element(root, kAXFocusedUIElementAttribute) else { return nil }
        func selection() -> CFRange? {
            var writable = DarwinBoolean(false), range = CFRange()
            guard let role = attribute(field, kAXRoleAttribute) as? String,
                  supports(bundle, role: role, subrole: attribute(field, kAXSubroleAttribute) as? String),
                  let owner = element(field, kAXWindowAttribute), CFEqual(window, owner),
                  AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &writable) == .success,
                  writable.boolValue, let value = attribute(field, kAXSelectedTextRangeAttribute),
                  CFGetTypeID(value) == AXValueGetTypeID(),
                  AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0 else { return nil }
            return range
        }
        guard let original = selection() else { return nil }
        func unchanged() -> Bool {
            guard !app.isTerminated, AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
                  NSWorkspace.shared.frontmostApplication == app,
                  let current = element(root, kAXFocusedWindowAttribute), CFEqual(window, current),
                  let active = element(root, kAXFocusedUIElementAttribute), CFEqual(field, active),
                  let range = selection(), range.location == original.location, range.length == original.length,
                  NSWorkspace.shared.frontmostApplication == app else { return false }
            return true
        }
        return Self { text in
            guard unchanged() else { return false }
            // Invoke the browser's own Paste menu action only for a focused web form control.
            if needsMenuPaste(bundle) {
                var web = false, parent = field
                for _ in 0..<24 {
                    guard let next = element(parent, kAXParentAttribute) else { break }
                    if attribute(next, kAXRoleAttribute) as? String == "AXWebArea" { web = true; break }
                    parent = next
                }
                guard web, let bar = element(root, kAXMenuBarAttribute) else { return false }
                @MainActor func children(_ node: AXUIElement) -> [AXUIElement] {
                    attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
                }
                for menu in children(bar) {
                    guard let submenu = children(menu).first else { continue }
                    for item in children(submenu) where (attribute(item, kAXMenuItemCmdCharAttribute) as? String)?.lowercased() == "v"
                        && attribute(item, kAXMenuItemCmdModifiersAttribute) as? Int == 0 {
                        guard attribute(item, kAXEnabledAttribute) as? Bool == true else { return false }
                        return PasteHandoff.perform(text, board: .general) {
                            unchanged() && AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                        }
                    }
                }
                return false
            }
            return AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString) == .success
        }
    }
}

extension App {
    @objc func toggleDirectPaste() {
        let enabled = !defaults.bool(forKey: "directPaste")
        defaults.set(enabled, forKey: "directPaste")
        if enabled && !AXIsProcessTrusted() { CaptureAccess().askForText() }
    }
}

@MainActor enum PasteHandoff {
    private static var pending: (id: UUID, restore: () -> Void)?

    static func finish() {
        pending?.restore()
        pending = nil
    }

    static func perform(_ text: String, board: NSPasteboard, paste: () -> Bool) -> Bool {
        finish()
        let version = board.changeCount
        guard let items = board.pasteboardItems else { return false }
        var saved = [NSPasteboardItem]()
        for item in items {
            let copy = NSPasteboardItem()
            for type in item.types {
                guard !type.rawValue.localizedCaseInsensitiveContains("concealed"),
                      let data = item.data(forType: type), copy.setData(data, forType: type) else { return false }
            }
            saved.append(copy)
        }
        guard version == board.changeCount else { return false }
        board.clearContents()
        let wrote = board.setString(text, forType: .string)
        let temporary = board.changeCount
        let restore = {
            guard board.changeCount == temporary else { return }
            board.clearContents()
            if !saved.isEmpty { board.writeObjects(saved) }
        }
        guard wrote, paste() else { restore(); return false }
        let id = UUID()
        pending = (id, restore)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if pending?.id == id { finish() }
        }
        return true
    }
}
