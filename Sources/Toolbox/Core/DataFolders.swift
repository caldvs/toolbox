import Foundation

/// Every feature's data lives under ~/Library/Application Support/Toolbox, one subfolder each.
/// Earlier builds used the folders of the apps the features came from (Murmur, Stash, Notchkit);
/// `migrate()` moves those across once, at launch, before any feature reads its data.
enum DataFolders {
    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    static let root = support.appendingPathComponent("Toolbox", isDirectory: true)

    static let murmur = root.appendingPathComponent("Murmur", isDirectory: true)
    static let clipboard = root.appendingPathComponent("Clipboard", isDirectory: true)
    static let screenshots = root.appendingPathComponent("Screenshots", isDirectory: true)
    static let work = root.appendingPathComponent("Work", isDirectory: true)

    /// Where the screenshot stash used to be. Kept so a screenshot location an old build set can still be recognised.
    static let legacyScreenshots = support.appendingPathComponent("Notchkit/Stash", isDirectory: true)

    /// Old folder → new folder, both relative to Application Support.
    static let moves: [(from: String, to: String)] = [
        ("Murmur", "Toolbox/Murmur"),
        ("Stash", "Toolbox/Clipboard"),
        ("Notchkit/Stash", "Toolbox/Screenshots"),
    ]

    /// Moves each old folder to its new place. If the new folder already exists, items are moved one by one
    /// and any name already in the new folder stays behind in the old one (nothing is overwritten); the old
    /// folder is removed once it is empty. Returns a line per change, for the log and the self-test.
    @discardableResult
    static func migrate(in support: URL = support, fm: FileManager = .default) -> [String] {
        var log: [String] = []
        for move in moves {
            let old = support.appendingPathComponent(move.from, isDirectory: true)
            let new = support.appendingPathComponent(move.to, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: old.path, isDirectory: &isDir), isDir.boolValue else { continue }
            try? fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)

            if !fm.fileExists(atPath: new.path) {
                do {
                    try fm.moveItem(at: old, to: new)
                    log.append("moved \(move.from) to \(move.to)")
                } catch {
                    log.append("couldn't move \(move.from): \(error.localizedDescription)")
                }
            } else {
                let items = (try? fm.contentsOfDirectory(atPath: old.path)) ?? []
                for name in items where name != ".DS_Store" {
                    let target = new.appendingPathComponent(name)
                    if fm.fileExists(atPath: target.path) {
                        log.append("kept \(move.from)/\(name): \(move.to) already has one")
                    } else if (try? fm.moveItem(at: old.appendingPathComponent(name), to: target)) != nil {
                        log.append("moved \(move.from)/\(name) to \(move.to)")
                    }
                }
                removeIfEmpty(old, fm: fm)
            }
            // "Notchkit/Stash" leaves an empty "Notchkit" behind.
            let parent = old.deletingLastPathComponent()
            if parent.standardizedFileURL != support.standardizedFileURL { removeIfEmpty(parent, fm: fm) }
        }
        return log
    }

    /// Removes `dir` if nothing but a .DS_Store is left in it.
    private static func removeIfEmpty(_ dir: URL, fm: FileManager) {
        guard let items = try? fm.contentsOfDirectory(atPath: dir.path),
              items.allSatisfy({ $0 == ".DS_Store" }) else { return }
        try? fm.removeItem(at: dir)
    }
}
