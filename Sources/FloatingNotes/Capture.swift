import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

/// Kept outside the title, text and image words that Pull reads.
struct CaptureSource: Codable, Equatable {
    let app: String?
    let bundleID: String?
    let title: String?
    let link: URL?
    let date: Date

    var label: String {
        if let title { return title }
        if let link, link.isFileURL { return link.lastPathComponent }
        return link?.host ?? app ?? "Capture"
    }
    var detail: String {
        [title, app, link?.absoluteString, date.formatted(date: .abbreviated, time: .shortened)]
            .compactMap { $0 }.joined(separator: "\n")
    }

    static func location(_ address: String?) -> URL? {
        guard let address, !address.isEmpty else { return nil }
        let url = address.hasPrefix("/") && !address.hasPrefix("//") ? URL(fileURLWithPath: address) : URL(string: address)
        guard let url, url.user == nil, url.password == nil else { return nil }
        if url.isFileURL {
            guard (url.host ?? "").isEmpty || url.host == "localhost", url.path.hasPrefix("/") else { return nil }
        } else {
            guard ["https", "http"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false else { return nil }
        }
        return url
    }
}

/// Read only the focused element and its parents. The selection itself may be a link
/// to a different page, so only a web area or document can supply the source URL.
struct FocusedContent {
    var selection: String?
    var title: String?
    var link: URL?
    var secure = false
    var windowFrame: CGRect?

    static func read(pid: pid_t, text: Bool) -> Self {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
            return value
        }
        func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
            guard let item = attribute(node, key), CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
            let next = item as! AXUIElement
            AXUIElementSetMessagingTimeout(next, 0.15)
            return next
        }
        func string(_ node: AXUIElement, _ key: String) -> String? {
            guard let value = attribute(node, key) else { return nil }
            return (value as? URL)?.absoluteString ?? value as? String
        }
        var result = Self()
        let window = element(app, kAXFocusedWindowAttribute)
        if let window {
            result.title = string(window, kAXTitleAttribute)
            result.link = CaptureSource.location(string(window, kAXDocumentAttribute))
            var origin = CGPoint.zero, size = CGSize.zero
            if let point = attribute(window, kAXPositionAttribute), CFGetTypeID(point) == AXValueGetTypeID(),
               let extent = attribute(window, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID(),
               AXValueGetValue(point as! AXValue, .cgPoint, &origin), AXValueGetValue(extent as! AXValue, .cgSize, &size) {
                result.windowFrame = CGRect(origin: origin, size: size)
            }
        }
        guard let focused = element(app, kAXFocusedUIElementAttribute) else { return result }
        if let window, let owner = element(focused, kAXWindowAttribute), !CFEqual(window, owner) { return Self() }
        var node: AXUIElement? = focused
        var web: AXUIElement?
        let deadline = DispatchTime.now() + .milliseconds(350)
        for _ in 0..<20 {
            guard let item = node, DispatchTime.now() < deadline else { break }
            let role = string(item, kAXRoleAttribute)
            if string(item, kAXSubroleAttribute) == kAXSecureTextFieldSubrole || role == kAXSecureTextFieldSubrole {
                return Self(secure: true)
            }
            if role == kAXWindowRole { break }
            if role == "AXWebArea" {
                web = item
                result.link = CaptureSource.location(string(item, kAXURLAttribute)) ?? result.link
                result.title = string(item, kAXTitleAttribute) ?? result.title
            }
            if result.link == nil { result.link = CaptureSource.location(string(item, kAXDocumentAttribute)) }
            node = element(item, kAXParentAttribute)
        }
        if text {
            // An empty selection in a field must not fall back to an old page selection.
            result.selection = string(focused, kAXSelectedTextAttribute)
            if result.selection == nil, let web,
               ![kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(string(focused, kAXRoleAttribute) ?? ""),
               attribute(focused, kAXSelectedTextRangeAttribute) == nil {
                result.selection = string(web, kAXSelectedTextAttribute)
            }
        }
        guard let current = element(app, kAXFocusedUIElementAttribute), CFEqual(current, focused) else { return Self() }
        return result
    }
}

struct CaptureRegion {
    let display: CGDirectDisplayID
    let bounds: CGRect
    let scale: CGFloat

    /// AppKit is bottom up. ScreenCaptureKit uses points from the display's top left.
    init?(rect: CGRect, screen: CGRect, display: CGDirectDisplayID, scale: CGFloat) {
        guard rect.width >= 2, rect.height >= 2, screen.contains(rect), scale > 0 else { return nil }
        self.display = display
        self.scale = scale
        bounds = CGRect(x: rect.minX - screen.minX, y: screen.maxY - rect.maxY,
                        width: rect.width, height: rect.height)
    }

    var pixels: CGSize { CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded()) }

    /// A single frame. No recording session, clipboard or intermediate file.
    func image() async throws -> Data {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let target = content.displays.first(where: { $0.displayID == display }) else {
            throw StorageError(message: "Display disconnected")
        }
        let settings = SCStreamConfiguration()
        settings.sourceRect = bounds
        settings.width = Int(pixels.width)
        settings.height = Int(pixels.height)
        settings.showsCursor = false
        let filter = SCContentFilter(display: target, excludingWindows: [])
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw StorageError(message: "Could not save screenshot")
        }
        return data
    }

    /// Front to back. Do not attach the active tab to a crop of some other window.
    struct Window: Equatable {
        let id: CGWindowID
        let pid: pid_t
        let frame: CGRect
        let title: String?
    }

    func window() -> Window? {
        let screen = CGDisplayBounds(display)
        let area = bounds.offsetBy(dx: screen.minX, dy: screen.minY)
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        for item in info as? [[String: Any]] ?? [] {
            guard let rect = item[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: rect as CFDictionary), frame.intersects(area),
                  (item[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let id = item[kCGWindowNumber as String] as? CGWindowID,
                  let pid = item[kCGWindowOwnerPID as String] as? pid_t else { continue }
            // The Dock and Screenshot keep transparent panels over the whole display.
            if frame == screen, (item[kCGWindowLayer as String] as? Int ?? 0) > 0,
               let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
               ["com.apple.dock", "com.apple.screencaptureui"].contains(bundle) { continue }
            guard frame.contains(area) else { return nil }
            return Window(id: id, pid: pid, frame: frame, title: item[kCGWindowName as String] as? String)
        }
        return nil
    }
}
