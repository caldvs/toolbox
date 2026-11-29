import AppKit
import ImageIO
import SwiftUI

/// Recent screenshots, kept handy in the notch.
///
/// Watches the folder macOS saves screenshots to (and our own stash folder). A file counts as a
/// screenshot when it carries the `kMDItemIsScreenCapture` attribute macOS adds. Screenshots older
/// than the stash time drop out of the list; ones in our stash folder are then filed into
/// ~/Pictures/Screenshots. Nothing is ever deleted unless you press delete.
final class ScreenshotsFeature: Feature {
    struct Shot: Identifiable, Equatable {
        let url: URL
        let created: Date
        var id: URL { url }
    }

    @Published private(set) var shots: [Shot] = []
    @Published private(set) var pinned: Set<String> {
        didSet { if !NotchModel.rendering { UserDefaults.standard.set(Array(pinned), forKey: "stashPinned") } }
    }
    @Published var hovered: URL?
    @Published var copied: URL?

    private let settings: AppSettings
    private var ticker: Timer?
    /// Watches the stash and the macOS screenshot folder, so new captures show up straight away.
    private var watchers: [FolderWatcher] = []
    private var watchedPaths: [String] = []
    /// How often expired screenshots are moved out of the stash. New ones don't wait for this.
    static let expiryCheckInterval: TimeInterval = 5 * 60
    private let launched = Date()

    static let stashDir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Notchkit/Stash", isDirectory: true)  // kept from the working name so existing screenshots stay
    static let archiveDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Pictures/Screenshots", isDirectory: true)
    /// Where "Keep Desktop clean" points macOS. Not the stash: with the bottom-right preview on, macOS
    /// saves through a sandboxed helper that can't write inside ~/Library and falls back to the Desktop.
    /// Recent screenshots here still show in the notch; older ones simply stay put.
    static var saveDir: URL { archiveDir }

    init(settings: AppSettings) {
        self.settings = settings
        pinned = Set(UserDefaults.standard.stringArray(forKey: "stashPinned") ?? [])
        super.init(id: "screenshots", name: "Screenshots", symbol: "camera.viewfinder",
                   tint: Color(red: 0.05, green: 0.45, blue: 0.56),
                   summary: "Your latest screenshots, kept handy and off your Desktop")
    }


    override var closedBehaviour: String { "Pops up on capture" }

    override func start() {
        try? FileManager.default.createDirectory(at: Self.stashDir, withIntermediateDirectories: true)
        // Earlier builds pointed macOS at the stash folder, which breaks once the capture preview is on.
        if settings.keepDesktopClean,
           Self.systemLocation().standardizedFileURL.path == Self.stashDir.standardizedFileURL.path {
            try? FileManager.default.createDirectory(at: Self.saveDir, withIntermediateDirectories: true)
            Self.writeScreenshotLocation(Self.saveDir.path)
        }
        scan()
        let t = Timer(timeInterval: Self.expiryCheckInterval, repeats: true) { [weak self] _ in self?.scan() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    override func content() -> AnyView { AnyView(StashOpenView(stash: self)) }
    override func settingsView() -> AnyView? { AnyView(StashSettingsView(stash: self, settings: settings)) }

    // MARK: Watching

    /// Where macOS currently saves screenshots (`defaults read com.apple.screencapture location`).
    static func systemLocation() -> URL {
        let domain = "com.apple.screencapture" as CFString
        CFPreferencesAppSynchronize(domain)
        if let path = CFPreferencesCopyAppValue("location" as CFString, domain) as? String, !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "gif"]

    private static func isScreenshot(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) >= 0
    }

    /// Re-points the folder watchers when the macOS screenshot folder changes.
    private func watchFolders(_ dirs: [URL]) {
        let paths = dirs.map(\.path)
        guard paths != watchedPaths else { return }
        watchedPaths = paths
        watchers = dirs.compactMap { FolderWatcher(url: $0) { [weak self] in self?.folderChanged() } }
    }

    private var pendingScan: DispatchWorkItem?

    /// A file was added, renamed or removed. macOS writes a screenshot in a few steps, so wait a moment.
    private func folderChanged() {
        pendingScan?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.scan() }
        pendingScan = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// `--snapshot` only: show these files as the tab's screenshots without scanning or watching folders.
    func showForSnapshot(_ items: [(URL, Date)]) {
        shots = items.map { Shot(url: $0.0, created: $0.1) }
    }

    private func scan() {
        let fm = FileManager.default
        let window = TimeInterval(max(1, settings.stashMinutes) * 60)
        let now = Date()
        let stashPath = Self.stashDir.standardizedFileURL.path

        var dirs = [Self.stashDir.standardizedFileURL]
        let system = Self.systemLocation().standardizedFileURL
        if system.path != stashPath { dirs.append(system) }
        // macOS sometimes saves to the Desktop anyway (its capture helper falls back there), so
        // always watch it: new screenshots there are moved into the stash with Keep Desktop clean
        // on, or shown where they are with it off.
        let desktop = Self.desktopDir.standardizedFileURL
        if !dirs.contains(where: { $0.path == desktop.path }) { dirs.append(desktop) }
        watchFolders(dirs)

        if settings.keepDesktopClean {
            let recentOnDesktop = Self.screenshots(in: desktop).filter { now.timeIntervalSince($0.created) < window }
            for shot in recentOnDesktop {
                let target = Self.uniqueDestination(for: shot.url, in: Self.stashDir)
                if (try? fm.moveItem(at: shot.url, to: target)) != nil, pinned.contains(shot.url.path) {
                    pinned.remove(shot.url.path)
                    pinned.insert(target.path)
                }
            }
            if !recentOnDesktop.isEmpty { refreshDesktopCount() }
        }

        let sorted = Self.sort(dirs: dirs, stash: Self.stashDir, pinned: pinned, window: window, now: now)
        sorted.expired.forEach(archive)
        let found = sorted.shown

        let known = Set(shots.map(\.url))
        let fresh = found.filter { !known.contains($0.url) && $0.created > launched }
        if found != shots { shots = found }
        if let newest = fresh.first { host?.post(captureEvent(newest)) }
    }

    /// What a scan does with each image in `dirs`: show it (a screenshot newer than `window`, or pinned;
    /// anything in the stash counts as a screenshot) or, for an old unpinned file in the stash, file it
    /// away. Old screenshots elsewhere and other images are left alone. Newest first.
    static func sort(dirs: [URL], stash: URL, pinned: Set<String>, window: TimeInterval,
                     now: Date) -> (shown: [Shot], expired: [URL]) {
        let stashPath = stash.standardizedFileURL.path
        var shown: [Shot] = [], expired: [URL] = []
        for dir in dirs {
            let inStash = dir.standardizedFileURL.path == stashPath
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]) else { continue }
            for url in urls where imageExtensions.contains(url.pathExtension.lowercased()) {
                let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                if pinned.contains(url.path) || now.timeIntervalSince(created) < window {
                    if inStash || isScreenshot(url) { shown.append(Shot(url: url, created: created)) }
                } else if inStash {
                    expired.append(url)
                }
            }
        }
        shown.sort { $0.created > $1.created }
        return (shown, expired)
    }

    private func archive(_ url: URL) {
        try? FileManager.default.createDirectory(at: Self.archiveDir, withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: url, to: Self.uniqueDestination(for: url, in: Self.archiveDir))
    }

    /// `dir/<name>`, or `dir/<name> 2.png`, `3`… if that's taken.
    static func uniqueDestination(for url: URL, in dir: URL) -> URL {
        let fm = FileManager.default
        var target = dir.appendingPathComponent(url.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: target.path) {
            let base = url.deletingPathExtension().lastPathComponent
            target = dir.appendingPathComponent("\(base) \(n).\(url.pathExtension)")
            n += 1
        }
        return target
    }

    // MARK: Moving screenshots off the Desktop

    static let desktopDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)

    @Published private(set) var desktopCount = 0
    @Published private(set) var moveResult: String?

    /// Screenshot images directly inside `dir`, with their creation dates.
    static func screenshots(in dir: URL) -> [(url: URL, created: Date)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey],
                                                                 options: [.skipsHiddenFiles])) ?? []
        return urls
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) && isScreenshot($0) }
            .map { ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
    }

    /// Moves every screenshot out of `source`: ones newer than `window` into `recentDir` (so they
    /// stay in the stash), older ones into `archiveDir`. Other files are left alone; nothing is deleted.
    static func moveScreenshots(from source: URL, recentTo recentDir: URL, olderTo archiveDir: URL,
                                window: TimeInterval, now: Date = Date()) -> [(from: URL, to: URL)] {
        let fm = FileManager.default
        try? fm.createDirectory(at: recentDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: archiveDir, withIntermediateDirectories: true)
        var moved: [(from: URL, to: URL)] = []
        for shot in screenshots(in: source) {
            let dir = now.timeIntervalSince(shot.created) < window ? recentDir : archiveDir
            let target = uniqueDestination(for: shot.url, in: dir)
            if (try? fm.moveItem(at: shot.url, to: target)) != nil { moved.append((shot.url, target)) }
        }
        return moved
    }

    func refreshDesktopCount() {
        desktopCount = Self.screenshots(in: Self.desktopDir).count
    }

    func moveDesktopScreenshots() {
        let moved = Self.moveScreenshots(from: Self.desktopDir, recentTo: Self.stashDir, olderTo: Self.archiveDir,
                                         window: TimeInterval(max(1, settings.stashMinutes) * 60))
        // Keep pins pointing at the files' new homes.
        for move in moved where pinned.contains(move.from.path) {
            pinned.remove(move.from.path)
            pinned.insert(move.to.path)
        }

        let recent = moved.filter { $0.to.deletingLastPathComponent().path == Self.stashDir.path }.count
        let older = moved.count - recent
        switch moved.count {
        case 0: moveResult = "No screenshots to move."
        default: moveResult = "Moved \(moved.count): \(recent) kept in the notch, \(older) to ~/Pictures/Screenshots."
        }
        refreshDesktopCount()
        scan()
    }

    private func captureEvent(_ shot: Shot) -> NotchEvent {
        NotchEvent(
            left: AnyView(HStack(spacing: 10) {
                ShotThumb(url: shot.url)
                    .frame(width: 46, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary, lineWidth: 1.5))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Captured").font(.system(size: 13, weight: .semibold))
                    Text("Kept in the notch").font(.system(size: 11)).foregroundStyle(.primary.opacity(0.6))
                }
            }),
            right: AnyView(CountBadge(count: shots.count))
        )
    }

    // MARK: Actions

    func copy(_ shot: Shot) {
        let pb = NSPasteboard.general
        pb.clearContents()
        var objects: [NSPasteboardWriting] = [shot.url as NSURL]
        if let image = NSImage(contentsOf: shot.url) { objects.insert(image, at: 0) }
        pb.writeObjects(objects)
        copied = shot.url
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.copied == shot.url { self?.copied = nil }
        }
    }

    func reveal(_ shot: Shot) { NSWorkspace.shared.activateFileViewerSelecting([shot.url]) }

    func togglePin(_ shot: Shot) {
        if pinned.contains(shot.url.path) { pinned.remove(shot.url.path) } else { pinned.insert(shot.url.path) }
    }

    func isPinned(_ shot: Shot) -> Bool { pinned.contains(shot.url.path) }

    func delete(_ shot: Shot) {
        NSWorkspace.shared.recycle([shot.url]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.scan() }
        }
    }

    /// Points macOS screenshots at our stash folder (on) or back where they were (off).
    func setKeepDesktopClean(_ on: Bool) {
        let defaults = UserDefaults.standard
        if on {
            let current = Self.systemLocation().standardizedFileURL
            let ours = [Self.stashDir, Self.saveDir].map { $0.standardizedFileURL.path }
            if !ours.contains(current.path) {
                defaults.set(current.path, forKey: "previousScreenshotLocation")
            }
            try? FileManager.default.createDirectory(at: Self.saveDir, withIntermediateDirectories: true)
            Self.writeScreenshotLocation(Self.saveDir.path)
        } else {
            let previous = defaults.string(forKey: "previousScreenshotLocation")
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path
            Self.writeScreenshotLocation(previous)
        }
        settings.keepDesktopClean = on
    }

    /// macOS's floating preview in the bottom-right after a capture (`com.apple.screencapture show-thumbnail`).
    /// Missing means on, which is the macOS default.
    @Published private(set) var showsPreview: Bool = ScreenshotsFeature.systemShowsPreview()

    static func systemShowsPreview() -> Bool {
        let value = CFPreferencesCopyAppValue("show-thumbnail" as CFString, "com.apple.screencapture" as CFString)
        return (value as? Bool) ?? (value as? NSNumber)?.boolValue ?? true
    }

    func setShowsPreview(_ on: Bool) {
        Self.run("/usr/bin/defaults", ["write", "com.apple.screencapture", "show-thumbnail", "-bool", on ? "true" : "false"])
        Self.run("/usr/bin/killall", ["SystemUIServer"])
        showsPreview = on
    }

    private static func writeScreenshotLocation(_ path: String) {
        run("/usr/bin/defaults", ["write", "com.apple.screencapture", "location", path])
        run("/usr/bin/killall", ["SystemUIServer"])
    }

    private static func run(_ tool: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try? p.run()
        p.waitUntilExit()
    }
}

// MARK: - Views

enum ThumbCache {
    private static var cache: [URL: NSImage] = [:]

    static func image(for url: URL) -> NSImage? {
        if let hit = cache[url] { return hit }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 360,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cg, size: .zero)
        cache[url] = image
        return image
    }
}

private struct ShotThumb: View {
    let url: URL
    var body: some View {
        if let image = ThumbCache.image(for: url) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
        } else {
            Rectangle().fill(Color.primary.opacity(0.1))
        }
    }
}

private struct CountBadge: View {
    let count: Int
    var body: some View {
        Text("\(count)")
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 7)
            .frame(minWidth: 22, minHeight: 22)
            .foregroundStyle(Color.white)
            .background(Capsule().fill(Color.notchAccent))
            .accessibilityLabel("\(count) screenshots kept")
    }
}

private struct StashOpenView: View {
    @ObservedObject var stash: ScreenshotsFeature

    var body: some View {
        if stash.shots.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "camera.viewfinder").font(.system(size: 22)).foregroundStyle(.primary.opacity(0.5))
                Text("No screenshots yet").font(.system(size: 13, weight: .medium))
                Text("Press ⇧⌘4 and they'll show up here").font(.system(size: 11)).foregroundStyle(.primary.opacity(0.55))
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(stash.shots.prefix(4).enumerated()), id: \.element.id) { index, shot in
                        ShotCard(shot: shot, newest: index == 0, stash: stash)
                    }
                    Spacer(minLength: 0)
                }
                HStack {
                    Text("Drag into any app  ·  Click to copy")
                    Spacer()
                    Text("\(stash.shots.count) kept")
                }
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.5))
            }
            .padding(.top, 3)  // room for the newest card's outline
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

private struct ShotCard: View {
    let shot: ScreenshotsFeature.Shot
    let newest: Bool
    @ObservedObject var stash: ScreenshotsFeature

    // Four cards and their gaps fill the open notch's 624 pt content width exactly.
    private let width: CGFloat = 145
    private let height: CGFloat = 91

    var body: some View {
        let hovering = stash.hovered == shot.url
        let pinned = stash.isPinned(shot)

        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                ShotThumb(url: shot.url)
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 9))

                if hovering {
                    RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.45))
                    VStack {
                        Spacer()
                        HStack(spacing: 4) {
                            action("folder", "Show in Finder") { stash.reveal(shot) }
                            action(pinned ? "pin.slash" : "pin", pinned ? "Unpin" : "Pin so it never expires") { stash.togglePin(shot) }
                            action("trash", "Move to Trash") { stash.delete(shot) }
                        }
                        .padding(.bottom, 6)
                    }
                }
                if stash.copied == shot.url {
                    Text("Copied")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .foregroundStyle(Color.white)
                        .background(Capsule().fill(Color.notchAccent))
                }
            }
            .frame(width: width, height: height)
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(newest ? Color.notchAccent : Color.clear, lineWidth: 2)
                    .padding(-3)
            )
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { stash.hovered = shot.url } else if stash.hovered == shot.url { stash.hovered = nil }
            }
            .onTapGesture { stash.copy(shot) }
            .onDrag { NSItemProvider(contentsOf: shot.url) ?? NSItemProvider() }

            HStack(spacing: 4) {
                Text(shot.created.ageText).foregroundStyle(.primary.opacity(0.85))
                Spacer(minLength: 0)
                if pinned { Image(systemName: "pin.fill").foregroundStyle(.primary.opacity(0.6)) }
            }
            .font(.system(size: 11, weight: .medium))
        }
        .frame(width: width)
    }

    private func action(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 24, height: 24)
                .foregroundStyle(Color.white)
                .background(Circle().fill(Color.black.opacity(0.7)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct StashSettingsView: View {
    @ObservedObject var stash: ScreenshotsFeature
    @ObservedObject var settings: AppSettings

    private var windowText: String {
        switch settings.stashMinutes {
        case 1440: return "the last day"
        case 60: return "the last hour"
        default: return "the last \(settings.stashMinutes) minutes"
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Keep Desktop clean", isOn: Binding(
                    get: { settings.keepDesktopClean },
                    set: { stash.setKeepDesktopClean($0) }
                ))
                Text("Saves new screenshots to ~/Pictures/Screenshots instead of your Desktop. The last hour's show in the notch. Turning it off puts them back where they were.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle("Show the preview after a capture", isOn: Binding(
                    get: { stash.showsPreview },
                    set: { stash.setShowsPreview($0) }
                ))
                Text("The macOS thumbnail in the bottom-right corner. While it's showing you can click it to mark up or drag it somewhere else; once it slides away the screenshot is saved and appears in the notch.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Screenshots already on your Desktop") {
                LabeledContent("On your Desktop now", value: "\(stash.desktopCount)")
                Button("Move all screenshots off the Desktop") { stash.moveDesktopScreenshots() }
                    .disabled(stash.desktopCount == 0)
                Text("Ones from \(windowText) stay in the notch; older ones go to ~/Pictures/Screenshots. Other files stay put, and nothing is deleted.")
                    .font(.callout).foregroundStyle(.secondary)
                if let result = stash.moveResult {
                    Text(result).font(.callout)
                }
            }
            Section {
                Picker("Keep in the notch for", selection: $settings.stashMinutes) {
                    Text("15 minutes").tag(15)
                    Text("1 hour").tag(60)
                    Text("1 day").tag(1440)
                }
                LabeledContent("Then filed into", value: "~/Pictures/Screenshots")
                Button("Open Toolbox screenshots folder") { NSWorkspace.shared.open(ScreenshotsFeature.stashDir) }
            }
        }
        .formStyle(.grouped)
        .onAppear { stash.refreshDesktopCount() }
    }
}


/// Calls back on the main queue whenever a folder's contents change (a file added, removed or renamed).
/// Uses a kqueue vnode source, so it costs nothing while the folder is quiet.
final class FolderWatcher {
    private let source: DispatchSourceFileSystemObject

    init?(url: URL, onChange: @escaping () -> Void) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete],
                                                           queue: .main)
        source.setEventHandler(handler: onChange)
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { source.cancel() }
}
