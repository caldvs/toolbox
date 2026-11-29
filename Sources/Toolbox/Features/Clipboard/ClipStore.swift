import AppKit
import Combine

/// Clipboard history, newest first. Persists to ~/Library/Application Support/Stash.
final class ClipStore: ObservableObject {
    @Published private(set) var clips: [Clip] = []

    private let settings: ClipboardSettings
    private let dir: URL
    private let imagesDir: URL
    private let richDir: URL
    private var historyFile: URL { dir.appendingPathComponent("history.json") }
    private var cancellables = Set<AnyCancellable>()

    static let defaultDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Stash", isDirectory: true)

    /// `dir`: the self-tests pass a temp folder so they never touch the real history.
    init(settings: ClipboardSettings, dir: URL = ClipStore.defaultDir) {
        self.settings = settings
        self.dir = dir
        imagesDir = dir.appendingPathComponent("images", isDirectory: true)
        richDir = dir.appendingPathComponent("rich", isDirectory: true)
        for d in [dir, imagesDir, richDir] {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        load()
        prune()

        // Re-apply limits when the user changes them.
        settings.$historyLimit.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.trim(); self?.save() }
        }.store(in: &cancellables)
        settings.$forgetAfterDays.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.prune() }
        }.store(in: &cancellables)
    }

    // MARK: Files

    func imageURL(_ clip: Clip) -> URL { imagesDir.appendingPathComponent("\(clip.id.uuidString).png") }
    func richURL(_ clip: Clip) -> URL { richDir.appendingPathComponent("\(clip.id.uuidString).rtf") }

    func image(for clip: Clip) -> NSImage? {
        guard clip.kind == .image else { return nil }
        return NSImage(contentsOf: imageURL(clip))
    }

    private let thumbnails = NSCache<NSUUID, NSImage>()

    /// The image, loaded once and kept in memory, for small previews in lists.
    func thumbnail(for clip: Clip) -> NSImage? {
        if let cached = thumbnails.object(forKey: clip.id as NSUUID) { return cached }
        guard let image = image(for: clip) else { return nil }
        thumbnails.setObject(image, forKey: clip.id as NSUUID)
        return image
    }

    private func removeFiles(for clip: Clip) {
        try? FileManager.default.removeItem(at: imageURL(clip))
        try? FileManager.default.removeItem(at: richURL(clip))
    }

    // MARK: Adding

    /// `linkTitle`: set when the copy was a titled link; `text` is then its URL.
    func addText(_ text: String, rtf: Data?, source: NSRunningApplication?, linkTitle: String? = nil) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        // Copying something already in history moves it back to the top.
        if let i = clips.firstIndex(where: { $0.kind != .image && $0.text == text }) {
            var existing = clips.remove(at: i)
            if let linkTitle { existing.linkTitle = linkTitle }
            existing.copiedAt = Date()
            existing.sourceApp = source?.localizedName ?? existing.sourceApp
            existing.sourceBundleID = source?.bundleIdentifier ?? existing.sourceBundleID
            clips.insert(existing, at: 0)
            save()
            return
        }

        var clip = Clip(kind: linkTitle == nil ? Classifier.kind(for: text) : .link, text: text)
        clip.linkTitle = linkTitle
        clip.sourceApp = source?.localizedName
        clip.sourceBundleID = source?.bundleIdentifier
        clip.byteSize = text.utf8.count
        if let rtf, rtf.count < 2_000_000, (try? rtf.write(to: richURL(clip))) != nil {
            clip.hasRichText = true
        }
        clips.insert(clip, at: 0)
        trim()
        save()
    }

    func addImage(png: Data, width: Int, height: Int, source: NSRunningApplication?) {
        if let top = clips.first, top.kind == .image, top.byteSize == png.count,
           (try? Data(contentsOf: imageURL(top))) == png {
            return
        }
        var clip = Clip(kind: .image, text: "")
        clip.imageWidth = width
        clip.imageHeight = height
        clip.byteSize = png.count
        clip.sourceApp = source?.localizedName
        clip.sourceBundleID = source?.bundleIdentifier
        guard (try? png.write(to: imageURL(clip))) != nil else { return }
        clips.insert(clip, at: 0)
        trim()
        save()
    }

    // MARK: Editing

    func delete(_ id: UUID) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        removeFiles(for: clips.remove(at: i))
        save()
    }

    func togglePin(_ id: UUID) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        clips[i].pinned.toggle()
        save()
    }

    func moveToTop(_ id: UUID) {
        guard let i = clips.firstIndex(where: { $0.id == id }), i > 0 else { return }
        var clip = clips.remove(at: i)
        clip.copiedAt = Date()
        clips.insert(clip, at: 0)
        save()
    }

    /// Removes everything except pinned clips.
    func clear() {
        for clip in clips where !clip.pinned { removeFiles(for: clip) }
        clips.removeAll { !$0.pinned }
        save()
    }

    // MARK: Limits

    /// Keeps at most `historyLimit` unpinned clips. Pinned clips are never trimmed.
    private func trim() {
        var unpinned = 0
        var kept: [Clip] = []
        for clip in clips {
            if clip.pinned { kept.append(clip); continue }
            unpinned += 1
            if unpinned <= settings.historyLimit { kept.append(clip) } else { removeFiles(for: clip) }
        }
        clips = kept
    }

    /// Forgets unpinned clips older than `forgetAfterDays`.
    func prune() {
        let days = settings.forgetAfterDays
        guard days > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        let expired = clips.filter { !$0.pinned && $0.copiedAt < cutoff }
        guard !expired.isEmpty else { return }
        expired.forEach(removeFiles)
        clips.removeAll { !$0.pinned && $0.copiedAt < cutoff }
        save()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: historyFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        clips = (try? decoder.decode([Clip].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(clips) else { return }
        try? data.write(to: historyFile, options: .atomic)
    }
}
