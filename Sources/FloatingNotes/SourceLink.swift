import AppKit

extension Note {
    /// Untitled screenshots need a name in the library without changing the text Pull reads.
    var displayHeading: String {
        guard let source, !images.isEmpty, title.isEmpty, text.isEmpty else { return heading }
        return source.label
    }
}

extension CaptureSource {
    var openHint: String { "Option Command Return opens the source" }

    @MainActor
    func line(compact: Bool = false) -> NSControl {
        let dateText = date.formatted(date: .abbreviated, time: .shortened)
        let text = compact ? label : "\(label)  ·  \(dateText)"
        guard link != nil else {
            let field = NSTextField(labelWithString: text)
            field.font = .systemFont(ofSize: 12)
            field.textColor = .secondaryLabelColor
            field.lineBreakMode = .byTruncatingTail
            field.toolTip = detail
            field.setAccessibilityLabel(detail)
            return field
        }
        return SourceLink(self, text)
    }

    @MainActor
    func handleShortcut(_ event: NSEvent) -> Bool {
        guard link != nil, event.charactersIgnoringModifiers == "\r",
              event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command, .option] else { return false }
        if !event.isARepeat { openSource() }
        return true
    }

    @MainActor
    func openSource() {
        guard let link else { return }
        guard let url = Self.destination(link) else { return showOpenError() }
        let workspace = NSWorkspace.shared
        if url.isFileURL, Self.code.contains(url.pathExtension.lowercased()) {
            // A script's default handler may run it even without the executable bit.
            let editors = ["com.microsoft.VSCode", "com.apple.dt.Xcode", "com.todesktop.230313mzl4w4u92",
                           "com.sublimetext.4", "dev.zed.Zed", "com.jetbrains.intellij", "com.jetbrains.pycharm"]
            let original = bundleID.flatMap { editors.contains($0) ? workspace.urlForApplication(withBundleIdentifier: $0) : nil }
            guard let editor = original ?? workspace.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
                return showOpenError()
            }
            workspace.open([url], withApplicationAt: editor, configuration: .init()) { _, error in
                if error != nil { DispatchQueue.main.async { self.showOpenError() } }
            }
        } else if !workspace.open(url) { showOpenError() }
    }

    @MainActor
    private func showOpenError() {
        let alert = NSAlert()
        alert.messageText = "Could not open the source"
        alert.informativeText = detail
        alert.runModal()
    }

    private static let code: Set<String> = [
        "swift", "c", "cpp", "cc", "h", "hpp", "m", "mm", "py", "js", "jsx", "ts", "tsx",
        "json", "java", "go", "rs", "rb", "css", "html", "xml", "yaml", "yml", "toml", "sql"
    ]

    // Check the actual file at click time. A saved path may now lead somewhere else.
    static func destination(_ url: URL) -> URL? {
        guard let url = Self.location(url.absoluteString) else { return nil }
        guard url.isFileURL else { return url }
        guard url.port == nil, !url.path.hasPrefix("//") else { return nil }
        let file = url.resolvingSymlinksInPath()
        let documents = ["pdf", "txt", "md", "rtf", "csv", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
                         "pages", "numbers", "key", "png", "jpeg", "jpg", "heic", "gif", "tiff", "webp"]
        guard documents.contains(file.pathExtension.lowercased()) || code.contains(file.pathExtension.lowercased()),
              !file.pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") }),
              let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isExecutableKey, .isAliasFileKey, .volumeIsLocalKey]),
              info.isRegularFile == true, info.isExecutable == false, info.isAliasFile == false,
              info.volumeIsLocal == true else { return nil }
        return file
    }
}

private final class SourceLink: TabButton {
    let source: CaptureSource

    init(_ source: CaptureSource, _ text: String) {
        self.source = source
        super.init(frame: .zero)
        style(text, self, #selector(openLink))
        alignment = .left
        cell?.lineBreakMode = .byTruncatingTail
        attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor])
        image = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: nil)
        imagePosition = .imageLeading
        imageScaling = .scaleProportionallyDown
        contentTintColor = .secondaryLabelColor
        toolTip = source.detail + "\n" + source.openHint
        setAccessibilityLabel("Open source, " + source.detail)
        setAccessibilityHelp(source.openHint)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    @objc private func openLink() { source.openSource() }
}
