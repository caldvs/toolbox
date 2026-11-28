import Foundation

/// `Notchkit --selftest` checks file-moving logic in throwaway temp folders (never your real ones).
enum SelfTest {
    static func run() -> Bool {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("notchkit-selftest-\(UUID().uuidString)")
        let desk = root.appendingPathComponent("Desktop")
        let stash = root.appendingPathComponent("Stash")
        let archive = root.appendingPathComponent("Archive")
        defer { try? fm.removeItem(at: root) }
        try? fm.createDirectory(at: desk, withIntermediateDirectories: true)
        try? fm.createDirectory(at: archive, withIntermediateDirectories: true)

        func make(_ name: String, screenshot: Bool, ageHours: Double) {
            let url = desk.appendingPathComponent(name)
            fm.createFile(atPath: url.path, contents: Data([0x89, 0x50, 0x4E, 0x47]))
            if screenshot {
                var yes: UInt8 = 1
                setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", &yes, 1, 0, 0)
            }
            let date = Date().addingTimeInterval(-ageHours * 3600)
            try? fm.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
        }
        make("Screenshot recent.png", screenshot: true, ageHours: 0.1)
        make("Screenshot old.png", screenshot: true, ageHours: 30)
        make("holiday.png", screenshot: false, ageHours: 0.1)
        // A name clash in the archive must not overwrite anything.
        fm.createFile(atPath: archive.appendingPathComponent("Screenshot old.png").path, contents: Data([1]))

        let moved = ScreenshotsFeature.moveScreenshots(from: desk, recentTo: stash, olderTo: archive, window: 3600)

        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print(cond ? "PASS" : "FAIL", what)
            if !cond { ok = false }
        }
        check(moved.count == 2, "moves exactly the two screenshots")
        check(fm.fileExists(atPath: stash.appendingPathComponent("Screenshot recent.png").path), "recent one goes to the stash")
        check(fm.fileExists(atPath: archive.appendingPathComponent("Screenshot old 2.png").path), "old one goes to the archive, renamed on clash")
        check(fm.fileExists(atPath: archive.appendingPathComponent("Screenshot old.png").path), "existing archive file kept")
        check(fm.fileExists(atPath: desk.appendingPathComponent("holiday.png").path), "non-screenshot stays on the Desktop")
        check(ScreenshotsFeature.screenshots(in: desk).isEmpty, "no screenshots left on the Desktop")
        return ok
    }
}
