import AppKit

/// `Toolbox --selftest` checks the app's logic in throwaway temp folders and settings (never your real ones).
/// More groups are in SelfTestFeatures.swift.
enum SelfTest {
    static func run() -> Bool {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("toolbox-selftest-\(UUID().uuidString)")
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
        // Every group runs even if an earlier one fails, so one failure can't hide another.
        let groups: [() -> Bool] = [
            tenure, copies, watcher, murmur, sun, work,
            classifier, clipStore, pasteboardRules, registryAndNotch, timer, shelf, screenshotExpiry,
            sky, voiceGate, workEdits, updater, modelCache, dataFolders, cycleMemory,
        ]
        let results = groups.map { $0() }
        let passed = results.filter { $0 }.count + (ok ? 1 : 0)
        print(ok && !results.contains(false) ? "ALL PASSED" : "FAILED",
              "(\(passed) of \(results.count + 1) groups passed)")
        return ok && !results.contains(false)
    }

    /// ⌘⇧V starts where the last cycle stopped for 10 s, unless something new was copied.
    private static func cycleMemory() -> Bool {
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print(cond ? "PASS" : "FAIL", what)
            if !cond { ok = false }
        }
        let clips = (0..<5).map { Clip(kind: .text, text: "clip \($0)") }
        let t0 = Date()
        var memory = CycleMemory()
        check(memory.startIndex(in: clips, at: t0) == 0, "starts on the newest with nothing remembered")

        memory.ended(on: 3, clips: clips, at: t0)
        check(memory.startIndex(in: clips, at: t0.addingTimeInterval(4)) == 3, "starts on the remembered clip soon after")
        check(memory.startIndex(in: clips, at: t0.addingTimeInterval(11)) == 0, "forgets after 10 s")

        let newCopy = [Clip(kind: .text, text: "new")] + clips
        check(memory.startIndex(in: newCopy, at: t0.addingTimeInterval(2)) == 0, "a fresh copy since then starts on the newest")

        var moved = clips; moved.insert(moved.remove(at: 3), at: 0)
        check(memory.startIndex(in: moved, at: t0.addingTimeInterval(2)) == 0, "a clip moved to the top on paste starts at 0")

        var deleted = clips; deleted.remove(at: 3)
        check(memory.startIndex(in: deleted, at: t0.addingTimeInterval(2)) == 0, "a deleted clip starts on the newest")

        memory.ended(on: 0, clips: clips, at: t0.addingTimeInterval(3))
        check(memory.startIndex(in: clips, at: t0.addingTimeInterval(4)) == 0, "stopping on the newest forgets")
        return ok
    }

    /// Old Murmur / Stash / Notchkit folders move under Toolbox/ once, without overwriting anything.
    private static func dataFolders() -> Bool {
        let fm = FileManager.default
        let support = fm.temporaryDirectory.appendingPathComponent("toolbox-folders-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: support) }
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print(cond ? "PASS" : "FAIL", what)
            if !cond { ok = false }
        }
        func put(_ path: String, _ text: String) {
            let url = support.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path, contents: Data(text.utf8))
        }
        func read(_ path: String) -> String? {
            (try? Data(contentsOf: support.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) }
        }
        func exists(_ path: String) -> Bool { fm.fileExists(atPath: support.appendingPathComponent(path).path) }

        put("Murmur/history.json", "old history")
        put("Murmur/clips/a.wav", "clip")
        put("Stash/history.json", "clips")
        put("Stash/.DS_Store", "")
        put("Notchkit/Stash/Screenshot 1.png", "png")
        // The clipboard folder already exists (e.g. a new build ran first): merge, never overwrite.
        put("Toolbox/Clipboard/history.json", "newer clips")
        put("Toolbox/Work/sessions.json", "[]")

        DataFolders.migrate(in: support)
        check(read("Toolbox/Murmur/history.json") == "old history", "Murmur folder moves whole")
        check(exists("Toolbox/Murmur/clips/a.wav"), "Murmur subfolders come along")
        check(!exists("Murmur"), "old Murmur folder gone")
        check(read("Toolbox/Clipboard/history.json") == "newer clips", "existing new file isn't overwritten")
        check(read("Stash/history.json") == "clips", "clashing old file is kept in place")
        check(exists("Toolbox/Screenshots/Screenshot 1.png"), "screenshots move to Toolbox/Screenshots")
        check(!exists("Notchkit"), "empty Notchkit folder removed")
        check(read("Toolbox/Work/sessions.json") == "[]", "Work untouched")

        // Later launches: once the clash is gone, leftovers merge; after that there's nothing to do.
        try? fm.removeItem(at: support.appendingPathComponent("Stash/history.json"))
        put("Stash/images/x.png", "img")
        DataFolders.migrate(in: support)
        check(exists("Toolbox/Clipboard/images/x.png") && !exists("Stash"), "leftovers merge and the old folder goes once empty")
        check(DataFolders.migrate(in: support).isEmpty, "nothing to do on a later launch")
        return ok
    }

    /// The folder watcher must notice a new file (that's how new screenshots show up between 5-minute checks).
    private static func watcher() -> Bool {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("toolbox-watch-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var fired = 0
        let w = FolderWatcher(url: dir) { fired += 1 }
        FileManager.default.createFile(atPath: dir.appendingPathComponent("Screenshot new.png").path, contents: Data([1]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let ok = w != nil && fired > 0
        print(ok ? "PASS" : "FAIL", "folder watcher notices a new file")
        return ok
    }

    /// Copy detection, using a private pasteboard so the real clipboard is never touched.
    private static func copies() -> Bool {
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print(cond ? "PASS" : "FAIL", what)
            if !cond { ok = false }
        }
        typealias T = NSPasteboard.PasteboardType
        let url = T("public.url"), html = T.html, pdf = T.pdf
        let kind = PasteboardWatcher.kind

        check(kind([.tiff, url, .string], "https://example.com/cat.jpg") == .image, "Safari Copy Image → picture")
        check(kind([.png, html], nil) == .image, "Chrome Copy Image → picture")
        check(kind([.tiff, .rtfd, .string], "https://example.com/cat.jpg") == .image, "picture + rich text that's only a link → picture")
        check(kind([.png], nil) == .image, "plain picture → picture")
        check(kind([.rtf, html, .string], "Hello there") == .text, "copied text → text")
        check(kind([.tiff, pdf, .rtf, html, .string], "Q1\t1200") == .text, "spreadsheet cells (with a picture) → text")
        check(kind([.fileURL, .string, .tiff], "photo.jpg") == .text, "file copied in Finder → its name, as before")

        // A real image written the way a browser does, read back through NSImage.
        let pb = NSPasteboard(name: NSPasteboard.Name("toolbox-selftest"))
        pb.clearContents()
        let image = NSImage(size: NSSize(width: 8, height: 6), flipped: false) { r in
            NSColor.systemOrange.setFill(); r.fill(); return true
        }
        pb.declareTypes([.tiff, url, .string], owner: nil)
        pb.setData(image.tiffRepresentation, forType: .tiff)
        pb.setString("https://example.com/cat.jpg", forType: url)
        pb.setString("https://example.com/cat.jpg", forType: .string)
        let types = pb.types ?? []
        check(kind(types, pb.string(forType: .string)) == .image, "browser-style pasteboard is seen as a picture")
        check(NSImage(pasteboard: pb).map { Int($0.size.width) } == 8, "and the picture can be read back")

        // Titled links (Teams, SharePoint): keep the real URL, not "Document".
        let doc = "https://contoso.sharepoint.com/:w:/r/sites/Team/Shared%20Documents/Plan.docx?d=w1&amp;csf=1"
        let teamsHTML = "<meta charset='utf-8'><a href=\"\(doc)\" title=\"Plan\"><span>Document</span></a>"
        let link = LinkExtractor.titledLink(text: "Document", html: teamsHTML, rtf: nil, url: nil)
        check(link?.url.absoluteString == doc.replacingOccurrences(of: "&amp;", with: "&") && link?.title == "Document",
              "Teams/SharePoint titled link → its URL, title kept")
        let rtfLink = PasteboardWatcher.linkRTF(.init(url: URL(string: "https://example.com/q3")!, title: "Q3 plan"))
        check(LinkExtractor.titledLink(text: "Q3 plan", html: nil, rtf: rtfLink, url: nil)?.url.absoluteString == "https://example.com/q3",
              "link inside rich text → its URL")
        check(LinkExtractor.titledLink(text: "https://example.com", html: "<a href=\"https://example.com\">https://example.com</a>", rtf: nil, url: nil) == nil,
              "a copied address stays as it is")
        check(LinkExtractor.titledLink(text: "See this and that", html: "<a href=\"https://a.com\">this</a> and <a href=\"https://b.com\">that</a>", rtf: nil, url: nil) == nil,
              "text with two links stays text")
        check(LinkExtractor.titledLink(text: "Hello there", html: "<p>Hello there</p>", rtf: nil, url: nil) == nil,
              "rich text without a link stays text")
        check(LinkExtractor.titledLink(text: "Line one\nline two", html: "<a href=\"https://a.com\">Line one</a><br>line two", rtf: nil, url: nil) == nil,
              "a passage that contains a link stays text")
        pb.clearContents()
        pb.setString(teamsHTML, forType: .html)
        pb.setString("Document", forType: .string)
        check(LinkExtractor.titledLink(on: pb)?.title == "Document", "read from a Teams-style pasteboard")
        check(Clip.shortURL("https://www.example.com/docs/") == "example.com/docs", "short address for display")
        pb.releaseGlobally()
        return ok
    }

    private static func tenure() -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d))! }
        func same(_ a: Date?, _ b: Date) -> Bool { a.map { cal.isDate($0, inSameDayAs: b) } ?? false }

        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print(cond ? "PASS" : "FAIL", what)
            if !cond { ok = false }
        }
        let milestones = (1...30).filter(WorkTenure.isMilestone).map { WorkTenure.label(months: $0) }
        check(milestones == ["1 month", "2 months", "3 months", "4 months", "5 months", "6 months", "7 months",
                             "8 months", "9 months", "10 months", "11 months", "1 year", "1.5 years", "2 years", "2.5 years"],
              "milestones: monthly to 11 months, then every 6 months")

        let start = day(2025, 1, 31)
        check(same(WorkTenure.date(start: start, months: 1, calendar: cal), day(2025, 2, 28)), "31 Jan + 1 month = 28 Feb")
        check(same(WorkTenure.date(start: start, months: 2, calendar: cal), day(2025, 3, 31)), "31 Jan + 2 months = 31 Mar")

        let next = WorkTenure.next(onOrAfter: day(2026, 2, 1), start: start, calendar: cal)
        check(next?.label == "1.5 years" && same(next?.date, day(2026, 7, 31)), "after 1 year the next is 1.5 years on 31 Jul 2026")
        check(WorkTenure.milestone(on: day(2026, 1, 31), start: start, calendar: cal)?.label == "1 year", "1 year on the day")
        check(WorkTenure.milestone(on: day(2026, 2, 1), start: start, calendar: cal) == nil, "no milestone the day after")
        check(WorkTenure.duration(from: start, to: day(2026, 3, 5), calendar: cal) == "1 year, 1 month, 5 days", "duration text")
        check(WorkTenure.duration(from: day(2026, 3, 8), to: day(2026, 3, 5), calendar: cal) == "Starts in 3 days", "future start")
        check(WorkTenure.milestones(inMonthOf: day(2025, 6, 10), start: start, calendar: cal).map(\.months) == [5],
              "June 2025 holds the 5-month mark")
        return ok
    }

    /// Murmur's text clean-up and fn key rules (ported from its own test suite).
    private static func murmur() -> Bool {
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print(cond ? "PASS" : "FAIL", what)
            if !cond { ok = false }
        }
        let clean = { (s: String, fillers: Bool, reps: [Replacement]) in
            TextCleanup.process(s, removeFillers: fillers, replacements: reps)
        }
        check(clean("Hey, um, can we move it to uh Thursday?", true, []) == "Hey, can we move it to Thursday?",
              "Murmur removes filler words")
        check(clean("Um, so the build is green.", true, []) == "So the build is green.", "and recapitalises after one")
        check(clean("Bring an umbrella and hummus to Uhura.", true, []) == "Bring an umbrella and hummus to Uhura.",
              "but keeps words that start like fillers")
        let reps = [Replacement(from: "cloud code", to: "Claude Code"), Replacement(from: "jot", to: "Jot")]
        check(clean("Open Cloud Code and jot it down, not jotting.", false, reps) == "Open Claude Code and Jot it down, not jotting.",
              "dictionary replaces whole words, any case")

        final class Log { var events: [String] = [] }
        func run(_ steps: (FnKeyMonitor) -> Void) -> [String] {
            let m = FnKeyMonitor(), log = Log()
            m.onPress = { log.events.append("press") }
            m.onRelease = { log.events.append("release") }
            m.onCancel = { log.events.append("cancel") }
            steps(m)
            return log.events
        }
        check(run { $0.flagsChanged(keyCode: 63, flags: .function); $0.flagsChanged(keyCode: 63, flags: []) }
              == ["press", "release"], "hold fn and let go dictates")
        check(run { $0.flagsChanged(keyCode: 63, flags: .function); $0.keyDown(); $0.flagsChanged(keyCode: 63, flags: []) }
              == ["press", "cancel"], "fn + another key cancels, so fn shortcuts still work")
        check(run { $0.flagsChanged(keyCode: 55, flags: .command); $0.flagsChanged(keyCode: 63, flags: [.command, .function])
                    $0.flagsChanged(keyCode: 63, flags: .command) }.isEmpty, "fn with ⌘ held is a shortcut, not dictation")
        return ok
    }

    /// Sun times against published values (timeanddate.com) and the zone.tab fallback.
    private static func sun() -> Bool {
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print(cond ? "PASS" : "FAIL", what)
            if !cond { ok = false }
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
        }
        func near(_ a: Date?, _ b: Date) -> Bool { a.map { abs($0.timeIntervalSince(b)) <= 180 } ?? false }
        let june = Solar.day(containing: at(2026, 6, 21, 12, 0), latitude: 51.5074, longitude: -0.1278, calendar: cal)
        check(near(june.sunrise, at(2026, 6, 21, 4, 43)) && near(june.sunset, at(2026, 6, 21, 21, 21)),
              "London midsummer sunrise 04:43, sunset 21:21 (within 3 min)")
        check(june.lastLight != nil, "and it gets to civil dusk")
        let dec = Solar.day(containing: at(2026, 12, 21, 12, 0), latitude: 51.5074, longitude: -0.1278, calendar: cal)
        check(near(dec.sunrise, at(2026, 12, 21, 8, 4)) && near(dec.sunset, at(2026, 12, 21, 15, 54)),
              "London midwinter sunrise 08:04, sunset 15:54 (within 3 min)")
        let polar = Solar.day(containing: at(2026, 12, 21, 12, 0), latitude: 69.65, longitude: 18.96, calendar: cal)
        check(polar.sunrise == nil && polar.sunset == nil, "Tromsø in December has no sunrise")
        check(SkyPhase(altitude: -3) == .civil && SkyPhase(altitude: -15) == .astronomical && SkyPhase(altitude: -20) == .night,
              "twilight phases by altitude")
        let london = SunPlace.fromTimeZone(TimeZone(identifier: "Europe/London")!)
        check(london.name == "London" && abs(london.latitude - 51.508) < 0.01 && abs(london.longitude + 0.125) < 0.01,
              "time zone city from zone.tab")
        check(SunPlace.fromTimeZone(TimeZone(identifier: "America/New_York")!).name == "New York", "underscores become spaces")
        return ok
    }

    /// Work log: hours per day, sessions across midnight, the CSV, and saving round trip.
    private static func work() -> Bool {
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print(cond ? "PASS" : "FAIL", what)
            if !cond { ok = false }
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: m))!
        }
        let sessions = [
            WorkSession(start: at(23, 9), end: at(23, 12, 30)),
            WorkSession(start: at(23, 13, 15), end: at(23, 17, 45)),
            WorkSession(start: at(24, 22), end: at(25, 1, 30)),  // late shift past midnight
            WorkSession(start: at(26, 9), end: nil),             // still clocked in
        ]
        check(WorkLog.worked(on: at(23, 12), in: sessions, calendar: cal) == 8 * 3600, "two sessions make an 8 h day")
        check(WorkLog.worked(on: at(24, 12), in: sessions, calendar: cal) == 2 * 3600
              && WorkLog.worked(on: at(25, 12), in: sessions, calendar: cal) == 1.5 * 3600,
              "a session past midnight is split between the two days")
        check(WorkLog.worked(on: at(26, 12), in: sessions, now: at(26, 11, 30), calendar: cal) == 2.5 * 3600,
              "a running session counts up to now")
        let week = WorkLog.week(containing: at(26, 12), calendar: cal)
        check(week.count == 7 && cal.component(.weekday, from: week[0]) == 2 && cal.component(.day, from: week[0]) == 23,
              "weeks start on Monday")
        let csv = WorkLog.csv(sessions, now: at(26, 11), calendar: cal).split(separator: "\n")
        check(csv.first == "Date,Day,Clock in,Clock out,Hours,Day total", "CSV header")
        check(csv.count == 5 && csv[1] == "2026-11-23,Mon,09:00,12:30,3.50," && csv[2] == "2026-11-23,Mon,13:15,17:45,4.50,8.00",
              "CSV rows, with the day total on the day's last row")
        check(csv[4].hasPrefix("2026-11-26,Thu,09:00,,2.00"), "a running session has no clock-out yet")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("toolbox-work-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        WorkLog.save(sessions, json: dir.appendingPathComponent("s.json"), csv: dir.appendingPathComponent("w.csv"))
        check(WorkLog.load(from: dir.appendingPathComponent("s.json")) == sessions, "sessions save and load unchanged")
        check(WorkLog.hm(7.5 * 3600 + 59) == "7:30", "hours shown as h:mm")
        return ok
    }
}
