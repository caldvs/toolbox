import AppKit
import ImageIO
import SwiftUI

/// Recent screenshots, kept handy in the notch.
///
/// Watches the folder macOS saves screenshots to (and our own stash folder). A file counts as a
/// screenshot when it carries the `kMDItemIsScreenCapture` attribute macOS adds. Screenshots older
/// than the stash time drop out of the list; ones in our stash folder are then filed into
/// ~/Pictures/Screenshots. Nothing is ever deleted unless you press delete.
final class StashFeature: Feature {
    struct Shot: Identifiable, Equatable {
        let url: URL
        let created: Date
        var id: URL { url }
    }

    @Published private(set) var shots: [Shot] = []
    @Published private(set) var pinned: Set<String>
    @Published var hovered: URL?
    @Published var copied: URL?

    private let settings: AppSettings
    private var ticker: Timer?
    private let launched = Date()

    static let stashDir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Notchkit/Stash", isDirectory: true)
    static let archiveDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Pictures/Screenshots", isDirectory: true)

    init(settings: AppSettings) {
        self.settings = settings
        pinned = Set(UserDefaults.standard.stringArray(forKey: "stashPinned") ?? [])
        super.init(id: "stash", name: "Stash", symbol: "camera.viewfinder",
                   tint: Color(red: 0.05, green: 0.45, blue: 0.56),
                   summary: "Recent screenshots, kept off your Desktop")
    }

    override var closedBehaviour: String { "Pops up on capture" }

    override func start() {
        try? FileManager.default.createDirectory(at: Self.stashDir, withIntermediateDirectories: true)
        scan()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.scan() }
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

    private func scan() {
        let fm = FileManager.default
        let window = TimeInterval(max(1, settings.stashMinutes) * 60)
        let now = Date()
        let stashPath = Self.stashDir.standardizedFileURL.path

        var dirs = [Self.stashDir.standardizedFileURL]
        let system = Self.systemLocation().standardizedFileURL
        if system.path != stashPath { dirs.append(system) }

        var found: [Shot] = []
        for dir in dirs {
            let inStash = dir.path == stashPath
            guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey],
                                                         options: [.skipsHiddenFiles]) else { continue }
            for url in urls where Self.imageExtensions.contains(url.pathExtension.lowercased()) {
                let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let isPinned = pinned.contains(url.path)
                if isPinned || now.timeIntervalSince(created) < window {
                    if inStash || Self.isScreenshot(url) { found.append(Shot(url: url, created: created)) }
                } else if inStash {
                    archive(url)
                }
            }
        }
        found.sort { $0.created > $1.created }

        let known = Set(shots.map(\.url))
        let fresh = found.filter { !known.contains($0.url) && $0.created > launched }
        if found != shots { shots = found }
        if let newest = fresh.first { host?.post(captureEvent(newest)) }
    }

    private func archive(_ url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.archiveDir, withIntermediateDirectories: true)
        var target = Self.archiveDir.appendingPathComponent(url.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: target.path) {
            let base = url.deletingPathExtension().lastPathComponent
            target = Self.archiveDir.appendingPathComponent("\(base) \(n).\(url.pathExtension)")
            n += 1
        }
        try? fm.moveItem(at: url, to: target)
    }

    private func captureEvent(_ shot: Shot) -> NotchEvent {
        NotchEvent(
            left: AnyView(HStack(spacing: 10) {
                ShotThumb(url: shot.url)
                    .frame(width: 46, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white, lineWidth: 1.5))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Captured").font(.system(size: 13, weight: .semibold))
                    Text("Added to Stash").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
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
        UserDefaults.standard.set(Array(pinned), forKey: "stashPinned")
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
            if current.path != Self.stashDir.standardizedFileURL.path {
                defaults.set(current.path, forKey: "previousScreenshotLocation")
            }
            Self.writeScreenshotLocation(Self.stashDir.path)
        } else {
            let previous = defaults.string(forKey: "previousScreenshotLocation")
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").path
            Self.writeScreenshotLocation(previous)
        }
        settings.keepDesktopClean = on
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
            Rectangle().fill(Color.white.opacity(0.1))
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
            .background(Capsule().fill(Color.notchAccent))
            .accessibilityLabel("\(count) screenshots in stash")
    }
}

private struct StashOpenView: View {
    @ObservedObject var stash: StashFeature

    var body: some View {
        if stash.shots.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "camera.viewfinder").font(.system(size: 22)).foregroundStyle(.white.opacity(0.5))
                Text("No screenshots yet").font(.system(size: 13, weight: .medium))
                Text("Press ⇧⌘4 and they'll show up here").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(stash.shots.prefix(6).enumerated()), id: \.element.id) { index, shot in
                        ShotCard(shot: shot, newest: index == 0, stash: stash)
                    }
                    Spacer(minLength: 0)
                }
                HStack {
                    Text("Drag into any app  ·  Click to copy")
                    Spacer()
                    Text("\(stash.shots.count) in stash")
                }
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
            }
        }
    }
}

private struct ShotCard: View {
    let shot: StashFeature.Shot
    let newest: Bool
    @ObservedObject var stash: StashFeature

    private let width: CGFloat = 104
    private let height: CGFloat = 70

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
                Text(shot.created.shortAge).foregroundStyle(.white.opacity(0.85))
                Spacer(minLength: 0)
                if pinned { Image(systemName: "pin.fill").foregroundStyle(.white.opacity(0.6)) }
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
                .background(Circle().fill(Color.black.opacity(0.7)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct StashSettingsView: View {
    let stash: StashFeature
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Toggle("Keep Desktop clean", isOn: Binding(
                    get: { settings.keepDesktopClean },
                    set: { stash.setKeepDesktopClean($0) }
                ))
                Text("Saves new screenshots to the stash folder instead of your Desktop. Turning it off puts them back where they were.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Picker("Keep in stash for", selection: $settings.stashMinutes) {
                    Text("15 minutes").tag(15)
                    Text("1 hour").tag(60)
                    Text("1 day").tag(1440)
                }
                LabeledContent("Then filed into", value: "~/Pictures/Screenshots")
                Button("Open stash folder") { NSWorkspace.shared.open(StashFeature.stashDir) }
            }
        }
        .formStyle(.grouped)
    }
}
