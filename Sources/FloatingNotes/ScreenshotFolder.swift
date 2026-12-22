import AppKit
import Vision

struct Screenshot: Codable, Equatable {
    struct Line: Codable, Equatable {
        let text: String
        let box: CGRect
        let words: [String: CGRect]
    }
    let id: UUID
    let file: URL
    let modified: Date
    let size: Int
    let lines: [Line]

    static func attributes(_ file: URL) -> (Date, Int)? {
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false,
              let date = info.contentModificationDate, let bytes = info.fileSize else { return nil }
        return (date, bytes)
    }

    var available: Bool {
        guard let (date, bytes) = Self.attributes(URL(fileURLWithPath: file.path)) else { return false }
        return date == modified && bytes == size && file.resolvingSymlinksInPath().path == file.standardizedFileURL.path
    }

    var note: Note {
        Note(id: id, text: lines.map(\.text).joined(separator: "\n"), saved: true, modified: modified, title: file.lastPathComponent)
    }

    static func recognize(_ file: URL) -> Screenshot? {
        guard let (date, bytes) = attributes(file), bytes <= 100_000_000 else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        guard (try? VNImageRequestHandler(url: file).perform([request])) != nil else { return nil }
        let lines = (request.results ?? []).prefix(1000).compactMap { result -> Line? in
            guard let text = result.topCandidates(1).first, text.confidence >= 0.3 else { return nil }
            var boxes = [String: CGRect]()
            let string = text.string
            string.enumerateSubstrings(in: string.startIndex..., options: .byWords) { part, range, _, _ in
                if let part, let box = try? text.boundingBox(for: range) { boxes[part.lowercased()] = box.boundingBox }
            }
            return Line(text: string, box: result.boundingBox, words: boxes)
        }
        let shot = Screenshot(id: UUID(), file: file, modified: date, size: bytes, lines: lines)
        return shot.available ? shot : nil
    }

    func match(_ fact: Fact?) -> CGRect? {
        guard let fact, let line = lines.first(where: { $0.text == fact.line }) else { return nil }
        let boxes = fact.value.lowercased().split { !$0.isLetter && !$0.isNumber }.compactMap { line.words[String($0)] }
        return boxes.isEmpty ? line.box : boxes.reduce(CGRect.null) { $0.union($1) }
    }

    @MainActor func preview(_ fact: Fact?) -> NSImage? {
        guard available, let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2000] as CFDictionary) else { return nil }
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let hit = match(fact).map { $0.applying(CGAffineTransform(scaleX: full.width, y: full.height)) }
        let crop = hit.map { $0.insetBy(dx: -180, dy: -105).intersection(full) } ?? full
        return NSImage(size: crop.size, flipped: false) { _ in
            let context = NSGraphicsContext.current!.cgContext
            context.translateBy(x: -crop.minX, y: -crop.minY)
            context.draw(image, in: full)
            if let hit {
                context.setFillColor(NSColor.systemYellow.withAlphaComponent(0.32).cgColor)
                context.fill(hit.insetBy(dx: -4, dy: -3))
                context.setStrokeColor(NSColor.systemOrange.cgColor)
                context.stroke(hit.insetBy(dx: -4, dy: -3), width: 2)
            }
            return true
        }
    }
}

@MainActor final class ScreenshotFolder {
    private struct Cache: Codable, Equatable {
        let root: URL
        var paused: Bool
        var files: [Screenshot]
        /// Every read gets a new id, so equal ids mean equal words without comparing them all.
        static func == (a: Cache, b: Cache) -> Bool {
            a.root == b.root && a.paused == b.paused && a.files.map(\.id) == b.files.map(\.id)
        }
    }
    private struct Stamp: Equatable { let modified: Date, size: Int }
    private let location: URL
    private var cache: Cache?
    /// The index as it is on disk.
    private var written: Cache?
    /// Images that could not be read, as they were then. Not stored, so each launch tries them once more.
    private var failed = [URL: Stamp]()
    private var generation = UUID()
    private var timer: Timer?
    private var scanning = false
    /// The folder could not be reached. Its files are kept for when it is back, as a new read would give them new ids.
    private var away = false
    private(set) var status = ""
    var changed: (() -> Void)?
    var recognize: @Sendable (URL) -> Screenshot? = { Screenshot.recognize($0) }
    /// Runs between listing the folder and checking its files. For tests.
    var listed: @Sendable () -> Void = {}
    var root: URL? { cache?.root }
    var paused: Bool { cache?.paused == true }
    var files: [Screenshot] { paused || away ? [] : cache?.files ?? [] }
    init(directory: URL) {
        location = directory.appendingPathComponent("ScreenshotIndex.json")
        if let bytes = try? Data(contentsOf: location) {
            cache = try? JSONDecoder().decode(Cache.self, from: bytes)
            written = cache
            if paused { status = "Paused" }
        }
    }
    private func persist() {
        if cache != nil, cache == written { return }
        do {
            if let cache { try JSONEncoder().encode(cache).write(to: location, options: .atomic) }
            else if FileManager.default.fileExists(atPath: location.path) { try FileManager.default.removeItem(at: location) }
            written = cache
        } catch { status = "Could not update screenshot index" }
    }
    func connect(_ url: URL) {
        stop()
        cache = Cache(root: url.resolvingSymlinksInPath(), paused: false, files: [])
        failed = [:]
        away = false
        persist()
        start()
    }
    func results(_ query: String, reader: Reader) -> [Row] {
        let all = files
        guard !all.isEmpty else { return [] }
        let pages = all.map { ($0.id, Page(title: $0.file.lastPathComponent, text: $0.note.text, images: [])) }
        let hits = reader.pull(query, from: pages, limit: 12)
        let byIndex = Dictionary(hits.map { ($0.note, $0) }, uniquingKeysWith: { first, _ in first })
        return all.enumerated().compactMap { index, shot in shot.result(query, candidate: byIndex[index]) }
    }

    func disconnect() {
        stop()
        cache = nil
        status = ""
        persist()
        changed?()
    }
    func stop() {
        timer?.invalidate()
        generation = UUID()
        scanning = false
    }
    func togglePause() {
        stop()
        cache?.paused.toggle()
        status = paused ? "Paused" : ""
        persist()
        changed?()
        start()
    }
    func start() {
        guard root != nil, !paused else { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scan() }
        }
        scan()
    }
    private func unavailable() {
        status = "Folder unavailable"
        guard !away else { return }
        away = true
        changed?()
    }
    func scan() {
        guard let root, !paused, !scanning else { return }
        scanning = true
        let token = generation, old = cache?.files ?? [], recognize = recognize, listed = listed
        status = "Checking screenshots"
        Task { [weak self] in
            let scanned = await Task.detached(priority: .utility) {
                try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
                    .compactMap { url -> (URL, Stamp)? in
                        guard ["png", "jpg", "jpeg", "heic"].contains(url.pathExtension.lowercased()),
                              let (date, bytes) = Screenshot.attributes(url) else { return nil }
                        let file = url.resolvingSymlinksInPath()
                        guard file.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path else { return nil }
                        return (file, Stamp(modified: date, size: bytes))
                    }
            }.value
            guard let self, token == generation else { return }
            defer { if token == generation { scanning = false } }
            guard let scanned else { return unavailable() }
            let urls = scanned.map(\.0), paths = Set(urls)
            let keep = await Task.detached(priority: .utility) {
                listed()
                let keep = old.filter { paths.contains($0.file) && $0.available }
                // Files also look gone when the whole folder went after it was listed.
                return FileManager.default.isReadableFile(atPath: root.path) ? keep : nil
            }.value
            guard token == generation else { return }
            guard let keep else { return unavailable() }
            let known = Set(keep.map(\.file))
            cache?.files = keep
            let returned = away
            away = false
            if returned || old.count != keep.count { changed?() }
            // Stamps come from the listing, before the read, so a file that changes during it is tried again.
            let stamps = Dictionary(scanned, uniquingKeysWith: { first, _ in first })
            failed = failed.filter { stamps[$0.key] == $0.value }
            let pending = urls.filter { !known.contains($0) && self.failed[$0] == nil }
            var done = urls.count - pending.count
            for url in pending {
                status = "Reading \(done + 1) of \(urls.count)"
                let shot = await Task.detached(priority: .utility) { recognize(url) }.value
                guard token == generation else { return }
                done += 1
                if let shot {
                    cache?.files.append(shot)
                    changed?()
                    if done % 20 == 0 { persist() }
                } else if FileManager.default.fileExists(atPath: url.path) { failed[url] = stamps[url] }
            }
            status = "\(files.count) screenshots" + (files.count < urls.count ? " · \(urls.count - files.count) unreadable" : "")
            persist()
        }
    }
}

extension Screenshot {
    func result(_ query: String, candidate: Fact?) -> Row? {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        let page = note
        var fact = candidate
        let terms = Set(words.map(String.init))
        let eligible = terms.subtracting(["room", "seat", "seats"]).allSatisfy {
            (page.text + " " + page.title).localizedCaseInsensitiveContains($0)
        }
        let pattern: String?
        switch terms {
        case _ where eligible && terms.contains("room"):
            pattern = #"\broom\s*:?\s*([a-z]{2,8}\s+\d{2,4}[a-z]?)\b"#
        case _ where eligible && !terms.isDisjoint(with: ["seats", "seat"]):
            pattern = #"\b(section\s+\w+[ ,]+row\s+\w+[ ,]+seat\s+\w+)\b"#
        default: pattern = nil
        }
        if let pattern, let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
            var start = 0
            for line in lines {
                let text = line.text as NSString
                if let hit = regex.firstMatch(in: line.text, range: NSRange(location: 0, length: text.length)) {
                    let range = hit.range(at: 1)
                    fact = Fact(value: text.substring(with: range), line: line.text, range: range, start: start, note: 0, image: nil, isAnswer: true)
                    break
                }
                start += text.length + 1
            }
        }
        guard fact?.isAnswer == true || !matching([page], query).isEmpty, available else { return nil }
        return Row(note: page, fact: fact, screenshot: self)
    }
}

extension App {
    func screenshotSettings() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector?) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        if let root = screenshots.root {
            add(root.path, nil)
            add(screenshots.status, nil)
            add(screenshots.paused ? "Resume" : "Pause", #selector(pauseFolder))
            if !screenshots.paused { add("Rescan", #selector(scanFolder)) }
            add("Disconnect", #selector(disconnectFolder))
        } else { add("Choose Screenshots Folder…", #selector(chooseFolder)) }
        return menu
    }

    @objc func chooseFolder() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Pull stores filenames, dates, recognized text and text positions locally. Only images directly in this folder are indexed. Disconnect to remove the index and its remembered answers."
        panel.prompt = "Index Screenshots"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        screenshots.connect(url)
    }

    @objc private func pauseFolder() { screenshots.togglePause() }
    @objc private func scanFolder() { screenshots.scan() }
    @objc func disconnectFolder() {
        do { try answers.forgetScreenshots() } catch { return show(error) }
        screenshots.disconnect()
        if !screenshots.status.isEmpty { notice(screenshots.status) }
    }

    func previewScreenshot(_ shot: Screenshot, _ fact: Fact?) {
        guard let image = shot.preview(fact) else { notice("Screenshot unavailable"); return }
        list.orderOutToOtherApp()
        let alert = NSAlert()
        alert.messageText = shot.file.lastPathComponent
        alert.informativeText = shot.modified.formatted()
        let view = NSImageView(frame: CGRect(x: 0, y: 0, width: 460, height: 210))
        view.imageScaling = .scaleProportionallyUpOrDown
        view.image = image
        view.setAccessibilityLabel(fact?.line ?? "Screenshot")
        alert.accessoryView = view
        alert.addButton(withTitle: "Done")
        alert.addButton(withTitle: "Open Original")
        NSApp.activate()
        if alert.runModal() == .alertSecondButtonReturn {
            guard shot.available, NSWorkspace.shared.open(shot.file) else { notice("Screenshot unavailable"); return }
        }
    }
}
