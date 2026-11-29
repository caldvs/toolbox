import AppKit
import SwiftUI

/// More `--selftest` groups: the logic behind each feature and the notch. Every group works in temp
/// folders and a throwaway UserDefaults suite, so your real history, shelf and settings are never touched.
extension SelfTest {
    /// Prints PASS/FAIL lines and remembers whether anything failed.
    final class Checker {
        private(set) var ok = true
        func callAsFunction(_ cond: Bool, _ what: String) {
            print(cond ? "PASS" : "FAIL", what)
            if !cond { ok = false }
        }
    }

    /// One scratch UserDefaults suite, emptied before and after each group (a fresh suite per group
    /// would leave an empty plist behind in ~/Library/Preferences every run).
    static func scratchDefaults(_ body: (UserDefaults) -> Void) {
        let name = "toolbox-selftest"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        body(d)
        d.removePersistentDomain(forName: name)
    }

    static func tempDir(_ label: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("toolbox-\(label)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func spin(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    // MARK: Clipboard

    static func classifier() -> Bool {
        let check = Checker()
        let kind = Classifier.kind
        check(kind("#ff8800") == .color && kind("#abc") == .color && kind("rgb(10, 20, 30)") == .color, "colours: hex and rgb()")
        check(kind("#ff88") == .text, "a hex-like tag that isn't a colour stays text")
        check(kind("https://example.com/a?b=1") == .link && kind("mailto:someone@example.com") == .link, "web and mail links")
        check(kind("see https://example.com") == .text, "a sentence containing a link stays text")
        check(kind("git commit -m \"fix\"") == .code && kind("select * from users;") == .code, "shell and SQL one-liners are code")
        check(kind("func add(a: Int) -> Int {\n    return a + 1\n}") == .code, "a multi-line function is code")
        check(kind("I think we should let it go and return later") == .text, "prose with code-ish words stays text")

        var clip = Clip(kind: .link, text: "https://www.example.com/docs/")
        clip.linkTitle = "Plan"
        check(clip.title == "Plan · example.com/docs", "a titled link shows its title and short address")
        check(Clip(kind: .text, text: "\n\n  First line  \nsecond").title == "First line", "title is the first non-blank line")
        check(Clip(kind: .text, text: "a").sizeLabel == "1 char" && Clip(kind: .text, text: "hello").sizeLabel == "5 chars",
              "size label in characters")
        var sourced = Clip(kind: .text, text: "quarterly numbers")
        sourced.sourceApp = "Numbers"
        check(sourced.matches("QUARTER") && sourced.matches("numbers") && sourced.matches("") && !sourced.matches("slides"),
              "search matches text and source app, any case")
        check(Date().addingTimeInterval(-5).shortAge == "5s" && Date().addingTimeInterval(-3 * 3600).shortAge == "3h"
              && Date().addingTimeInterval(-2 * 86_400).shortAge == "2d", "short ages")
        return check.ok
    }

    static func clipStore() -> Bool {
        let check = Checker()
        let dir = tempDir("clips")
        defer { try? FileManager.default.removeItem(at: dir) }
        scratchDefaults { defaults in
            let settings = ClipboardSettings(defaults: defaults)
            check(settings.historyLimit == 200 && settings.forgetAfterDays == 30 && settings.skipConcealed,
                  "clipboard defaults: 200 clips, forget after 30 days, skip concealed copies")
            check(settings.isIgnored(bundleID: "com.1password.1password") && !settings.isIgnored(bundleID: "com.apple.Notes")
                  && !settings.isIgnored(bundleID: nil), "password managers are ignored by default")

            let store = ClipStore(settings: settings, dir: dir)
            check(store.clips.isEmpty, "a new store starts empty")
            store.addText("first", rtf: nil, source: nil)
            store.addText("https://example.com", rtf: nil, source: nil)
            store.addText("   \n ", rtf: nil, source: nil)
            check(store.clips.map(\.text) == ["https://example.com", "first"], "newest first; blank copies ignored")
            check(store.clips.first?.kind == .link, "copies are classified as they're added")
            store.addText("first", rtf: nil, source: nil)
            check(store.clips.map(\.text) == ["first", "https://example.com"], "copying again moves it to the top, no duplicate")
            store.addText("https://contoso.sharepoint.com/x", rtf: nil, source: nil, linkTitle: "Budget")
            check(store.clips.first?.kind == .link && store.clips.first?.linkTitle == "Budget", "titled links keep their title")

            let rtf = PasteboardWatcher.linkRTF(.init(url: URL(string: "https://example.com/q3")!, title: "Q3"))!
            store.addText("Q3", rtf: rtf, source: nil)
            let rich = store.clips[0]
            check(rich.hasRichText && FileManager.default.fileExists(atPath: store.richURL(rich).path), "rich text saved beside the clip")
            store.delete(rich.id)
            check(!store.clips.contains { $0.id == rich.id } && !FileManager.default.fileExists(atPath: store.richURL(rich).path),
                  "delete removes the clip and its files")

            store.togglePin(store.clips.last!.id)
            settings.historyLimit = 1
            spin()
            check(store.clips.count == 2 && store.clips.filter(\.pinned).count == 1,
                  "lowering the limit trims unpinned clips only")
            settings.historyLimit = 200
            store.addText("third", rtf: nil, source: nil)
            store.moveToTop(store.clips.last!.id)
            check(store.clips.first?.pinned == true, "move to top")
            store.clear()
            check(store.clips.count == 1 && store.clips[0].pinned, "clear keeps pinned clips")

            let png = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0)!.representation(using: .png, properties: [:])!
            store.addImage(png: png, width: 4, height: 3, source: nil)
            store.addImage(png: png, width: 4, height: 3, source: nil)
            check(store.clips.filter { $0.kind == .image }.count == 1 && store.clips[0].title == "Image 4 × 3",
                  "the same picture twice is kept once")
            check(store.image(for: store.clips[0]) != nil, "and its picture reads back")

            let reopened = ClipStore(settings: settings, dir: dir)
            check(reopened.clips.map(\.id) == store.clips.map(\.id), "history saves and loads unchanged")

            // Old clips are forgotten after `forgetAfterDays`, pinned ones never.
            var old = Clip(kind: .text, text: "old")
            old.copiedAt = Date().addingTimeInterval(-40 * 86_400)
            var oldPinned = Clip(kind: .text, text: "old but pinned")
            oldPinned.copiedAt = old.copiedAt
            oldPinned.pinned = true
            let agedDir = tempDir("clips-aged")
            defer { try? FileManager.default.removeItem(at: agedDir) }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try? encoder.encode([old, oldPinned]).write(to: agedDir.appendingPathComponent("history.json"))
            let aged = ClipStore(settings: settings, dir: agedDir)
            check(aged.clips.map(\.text) == ["old but pinned"], "clips older than 30 days are forgotten, pinned kept")
        }
        return check.ok
    }

    static func pasteboardRules() -> Bool {
        let check = Checker()
        scratchDefaults { defaults in
            let settings = ClipboardSettings(defaults: defaults)
            let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
            check(PasteboardWatcher.shouldSkip(types: [.string, concealed], sourceBundleID: nil, settings: settings),
                  "concealed copies (passwords) are skipped")
            check(!PasteboardWatcher.shouldSkip(types: [.string], sourceBundleID: "com.apple.Notes", settings: settings),
                  "ordinary copies are kept")
            check(PasteboardWatcher.shouldSkip(types: [.string], sourceBundleID: "com.apple.Passwords", settings: settings),
                  "copies from an ignored app are skipped")
            settings.skipConcealed = false
            check(!PasteboardWatcher.shouldSkip(types: [.string, concealed], sourceBundleID: nil, settings: settings),
                  "concealed copies are kept when that setting is off")
            check(PasteboardWatcher.isJustALink(nil) && PasteboardWatcher.isJustALink("https://a.com/x.png")
                  && !PasteboardWatcher.isJustALink("Look at https://a.com"), "telling a bare image address from text")
        }
        return check.ok
    }

    // MARK: Notch and features

    /// A feature whose closed-notch state the tests control.
    final class StubFeature: Feature {
        var live = false
        var enabledCalls: [Bool] = []
        init(_ id: String) { super.init(id: id, name: id, symbol: "circle", tint: .gray, summary: "") }
        override var isLive: Bool { live }
        override func enabledDidChange(_ on: Bool) { enabledCalls.append(on) }
    }

    static func registryAndNotch() -> Bool {
        let check = Checker()
        scratchDefaults { defaults in
            let settings = AppSettings(defaults: defaults)
            check(settings.openOnHover && settings.appearance == .dark && settings.focusMinutes == 25 && settings.breakMinutes == 5
                  && settings.stashMinutes == 60 && !settings.keepDesktopClean,
                  "app defaults: hover, dark, 25/5 min timer, 60 min stash, Desktop left alone")
            let a = StubFeature("a"), b = StubFeature("b"), c = StubFeature("c")
            let registry = FeatureRegistry(features: [a, b, c], settings: settings)
            check(registry.ordered.map(\.id) == ["a", "b", "c"], "with no saved order, features keep their built-in order")
            settings.featureOrder = ["c", "a"]
            check(registry.ordered.map(\.id) == ["c", "a", "b"], "saved order first, new features at the end")
            registry.setEnabled(a, false)
            check(registry.active.map(\.id) == ["c", "b"] && a.enabledCalls == [false], "turning a feature off hides it and tells it")
            registry.setEnabled(a, true)
            check(registry.active.count == 3 && settings.disabledFeatures.isEmpty, "and back on")
            registry.move(from: IndexSet(integer: 2), to: 0)
            check(settings.featureOrder == ["b", "c", "a"], "dragging reorders and saves")
            check(AppSettings(defaults: defaults).featureOrder == ["b", "c", "a"], "settings persist")

            let model = NotchModel(registry: registry)
            model.notchSize = CGSize(width: 185, height: 32)
            check(model.look == .idle && model.shapeSize == model.notchSize, "nothing live: the idle notch")
            c.live = true
            check(model.look == .wings && model.live.map(\.id) == ["c"]
                  && model.shapeSize.width == 185 + 2 * NotchModel.wingWidth, "one live feature: wings")
            a.live = true; b.live = true
            check(model.live.map(\.id) == ["b", "c"], "at most two live features, in Settings order")
            model.open(selecting: "a")
            let openSize = model.shapeSize
            check(model.look == .open && model.currentTab?.id == "a", "open on a chosen tab")
            for id in ["b", "c"] {
                model.selectedID = id
                check(model.shapeSize == openSize, "the open notch is the same size on tab \(id)")
            }
            check(openSize == CGSize(width: 700, height: 32 + NotchModel.tabGap + NotchModel.contentHeight + NotchModel.bottomMargin),
                  "open notch is 700 pt wide, never wider")
            model.selectedID = "gone"
            check(model.currentTab?.id == "b", "an unknown tab falls back to the first")
            model.pinned = true
            model.close()
            check(model.look == .wings && !model.pinned, "closing unpins")

            model.post(NotchEvent(left: AnyView(EmptyView()), right: AnyView(EmptyView()), duration: 0.2))
            spin(0.05)
            check(model.look == .event, "an event takes over the closed notch")
            model.open()
            check(model.look == .open, "but opening still wins")
            model.close()
            spin(0.3)
            check(model.look == .wings, "and the event ends after its duration")
        }
        return check.ok
    }

    static func timer() -> Bool {
        let check = Checker()
        scratchDefaults { defaults in
            let settings = AppSettings(defaults: defaults)
            let t = TimerFeature(settings: settings)
            check(t.timeText == "25:00" && t.phaseText == "Focus · session 1 of 4" && !t.isLive && t.progress == 0,
                  "starts idle at 25:00, session 1")
            settings.focusMinutes = 30
            check(t.timeText == "30:00" && !t.isLive && t.progress == 0,
                  "a new focus length applies while idle, without showing in the closed notch")
            t.skip()
            check(t.phaseText == "Break" && t.timeText == "5:00" && !t.isLive, "skip goes to the break")
            settings.breakMinutes = 10
            check(t.timeText == "10:00", "a new break length applies to an unstarted break")
            t.skip()
            check(t.phaseText == "Focus · session 2 of 4" && t.timeText == "30:00", "after the break, the next session")
            for _ in 0..<6 { t.skip() }
            check(t.phaseText == "Focus · session 1 of 4", "four sessions make a round, then it starts again")
            t.resume()
            check(t.running && t.isLive, "running shows in the closed notch")
            settings.focusMinutes = 45
            check(t.timeText == "30:00", "a running session keeps its length")
            t.pause()
            check(!t.running && t.isLive, "paused part-way still shows")
            t.reset()
            check(t.timeText == "45:00" && t.phaseText == "Focus · session 1 of 4" && !t.isLive, "reset uses the new length")
        }
        return check.ok
    }

    static func shelf() -> Bool {
        let check = Checker()
        let dir = tempDir("shelf")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Report.pdf")
        FileManager.default.createFile(atPath: file.path, contents: Data([1]))
        scratchDefaults { defaults in
            let s = ShelfFeature(defaults: defaults)
            check(s.items.isEmpty, "a new shelf is empty")
            let link = URL(string: "https://contoso.sharepoint.com/sites/Team/Plan.docx")!
            s.add(ShelfItem(url: file))
            s.add(ShelfItem(url: link))
            check(s.items.map(\.name) == ["contoso.sharepoint.com/sites/Team/Plan.docx", "Report.pdf"],
                  "newest first; files by name, links by short address")
            s.add(ShelfItem(url: link, title: "Plan"))
            s.add(ShelfItem(url: link))
            check(s.items.count == 2 && s.items[0].name == "Plan", "adding the same link again keeps one, with its title")
            check(ShelfFeature(defaults: defaults).items.map(\.url) == [link, file], "the shelf saves and loads")
            try? FileManager.default.removeItem(at: file)
            check(ShelfFeature(defaults: defaults).items.map(\.url) == [link], "files that have gone are dropped on load")
            s.remove(s.items[0])
            check(s.items.map(\.url) == [file], "remove")
            s.clear()
            check(s.items.isEmpty && ShelfFeature(defaults: defaults).items.isEmpty, "clear")
            defaults.set([file.path], forKey: "shelfItems")
            FileManager.default.createFile(atPath: file.path, contents: Data([1]))
            defaults.removeObject(forKey: "shelfItems2")
            check(ShelfFeature(defaults: defaults).items.map(\.url.path) == [file.path], "the old file-path shelf still loads")
        }
        return check.ok
    }

    static func screenshotExpiry() -> Bool {
        let check = Checker()
        let fm = FileManager.default
        let root = tempDir("shots")
        defer { try? fm.removeItem(at: root) }
        let stash = root.appendingPathComponent("Stash"), system = root.appendingPathComponent("Screenshots")
        for d in [stash, system] { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
        func make(_ dir: URL, _ name: String, screenshot: Bool, ageMinutes: Double) -> URL {
            let url = dir.appendingPathComponent(name)
            fm.createFile(atPath: url.path, contents: Data([0x89, 0x50, 0x4E, 0x47]))
            if screenshot {
                var yes: UInt8 = 1
                setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", &yes, 1, 0, 0)
            }
            let date = Date().addingTimeInterval(-ageMinutes * 60)
            try? fm.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
            return url
        }
        let fresh = make(stash, "fresh.png", screenshot: false, ageMinutes: 5)
        _ = make(stash, "stale.png", screenshot: false, ageMinutes: 120)
        _ = make(stash, "pinned.png", screenshot: false, ageMinutes: 300)
        _ = make(system, "Screenshot new.png", screenshot: true, ageMinutes: 1)
        _ = make(system, "Screenshot old.png", screenshot: true, ageMinutes: 600)
        _ = make(system, "photo.png", screenshot: false, ageMinutes: 1)
        _ = make(stash, "notes.txt", screenshot: false, ageMinutes: 1)

        // Pins are recorded from the folder listing (temp folders list as /private/var/…), so pin it the same way.
        let listed = (try? fm.contentsOfDirectory(at: stash, includingPropertiesForKeys: nil)) ?? []
        let pinnedPath = listed.first { $0.lastPathComponent == "pinned.png" }?.path ?? ""
        let sorted = ScreenshotsFeature.sort(dirs: [stash, system], stash: stash, pinned: [pinnedPath],
                                             window: 3600, now: Date())
        check(sorted.shown.map(\.url.lastPathComponent) == ["Screenshot new.png", "fresh.png", "pinned.png"],
              "shows recent screenshots and pinned ones, newest first")
        check(sorted.expired.map(\.lastPathComponent) == ["stale.png"], "only old, unpinned files in the stash are filed away")
        check(!sorted.shown.contains { ["photo.png", "Screenshot old.png", "notes.txt"].contains($0.url.lastPathComponent) },
              "other pictures, old screenshots outside the stash and non-images are left alone")
        let first = ScreenshotsFeature.uniqueDestination(for: fresh, in: stash)
        check(first.lastPathComponent == "fresh 2.png", "a clashing name gets a number")
        fm.createFile(atPath: first.path, contents: Data([1]))
        check(ScreenshotsFeature.uniqueDestination(for: fresh, in: stash).lastPathComponent == "fresh 3.png", "and the next one")
        return check.ok
    }

    // MARK: Sun, Murmur, Work

    static func sky() -> Bool {
        let check = Checker()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        func at(_ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min))!
        }
        let london = SunPlace(name: "London", latitude: 51.5074, longitude: -0.1278, precise: true)
        let afternoon = SkyNow(now: at(11, 28, 13, 40), place: london, calendar: cal)
        check(afternoon.phase == .day && afternoon.next?.name == "Sunset" && afternoon.lastSunset == nil,
              "winter afternoon: daylight, sunset next")
        check(afternoon.horizonLevel > 0.3, "a short winter day puts the horizon high on the wave")
        let evening = SkyNow(now: at(11, 28, 19, 0), place: london, calendar: cal)
        check(evening.phase == .night && evening.next?.name == "First light", "evening: night, first light next")
        check(evening.lastSunset.map { cal.component(.hour, from: $0) == 15 } ?? false, "and it knows sunset was at 15:xx")
        let smallHours = SkyNow(now: at(11, 28, 2, 0), place: london, calendar: cal)
        check(smallHours.lastSunset == nil, "in the small hours it doesn't talk about yesterday's sunset")
        let summer = SkyNow(now: at(6, 21, 12, 0), place: london, calendar: cal)
        check(summer.horizonLevel < -0.3, "a long summer day puts the horizon low")
        check(abs(SkyNow(now: summer.today.noon, place: london, calendar: cal).position - 0.5) < 0.01,
              "at solar noon the sun is in the middle of the wave")
        let polar = SkyNow(now: at(12, 21, 12, 0), place: SunPlace(name: "Tromsø", latitude: 69.65, longitude: 18.96, precise: true),
                           calendar: cal)
        check(polar.horizonLevel > 1, "polar night: the horizon sits above the whole wave")
        check(SkyNow.span(20) == "under a minute" && SkyNow.span(59 * 60) == "59 min" && SkyNow.span(90 * 60) == "1 h 30 min"
              && SkyNow.span(-120 * 60) == "2 h", "durations in words")
        return check.ok
    }

    static func voiceGate() -> Bool {
        let check = Checker()
        let rate = NearVoiceGate.sampleRate
        func tone(_ seconds: Double, amplitude: Float) -> [Float] {
            (0..<Int(seconds * Double(rate))).map { amplitude * sin(Float($0) * 2 * .pi * 220 / Float(rate)) }
        }
        check(NearVoiceGate.threshold(.off, voiceLevel: -26) == nil, "gate off has no threshold")
        check(NearVoiceGate.threshold(.medium, voiceLevel: -26) == -44, "medium sits 18 dB under your voice")
        check(NearVoiceGate.threshold(.low, voiceLevel: -80) == -55 && NearVoiceGate.threshold(.high, voiceLevel: 0) == -24,
              "the threshold is kept within -55…-24 dB")
        check(NearVoiceGate.isolate([Float](repeating: 0, count: rate), thresholdDB: nil) == nil, "silence is rejected")
        let speech = [Float](repeating: 0, count: rate) + tone(0.5, amplitude: 0.1) + [Float](repeating: 0, count: rate)
        let kept = NearVoiceGate.isolate(speech, thresholdDB: -40)
        check(kept != nil && kept!.count < speech.count + 2 * NearVoiceGate.edgePad && kept!.count > tone(0.5, amplitude: 0).count,
              "a near voice is kept, trimmed and padded")
        let far = [Float](repeating: 0, count: rate) + tone(0.5, amplitude: 0.001)
        check(NearVoiceGate.isolate(far, thresholdDB: -40) == nil, "a distant sound under the threshold is dropped")
        check(NearVoiceGate.voiceLevel(of: tone(1, amplitude: 0.1)).map { abs($0 + 23) < 1 } ?? false,
              "voice level of a 0.1 tone is about -23 dBFS")
        check(TextCleanup.wordCount("Move it to   Thursday, please.") == 5, "word count")
        return check.ok
    }

    static func workEdits() -> Bool {
        let check = Checker()
        let work = WorkFeature(persist: false)
        check(!work.isClockedIn && !work.isLive && work.dailyHours == 7.5, "starts clocked out, 7.5 h days")
        work.toggle()
        check(work.isClockedIn && work.isLive && work.sessions.count == 1, "clock in shows in the closed notch")
        work.toggle()
        check(!work.isClockedIn && work.sessions[0].end != nil, "clock out ends the session")
        var s = work.sessions[0]
        s.end = s.start.addingTimeInterval(-600)
        work.update(s)
        check(work.sessions[0].end == work.sessions[0].start, "a clock-out before the clock-in is corrected")
        work.addDay()
        let added = work.sessions.first { $0.id != s.id }
        check(added.map { $0.end!.timeIntervalSince($0.start) == 7.5 * 3600 } ?? false, "add a day: one daily-hours session")
        work.delete(s.id)
        check(work.sessions.count == 1 && !work.sessions.contains { $0.id == s.id }, "delete a session")
        check(work.week.count == 7, "the week has seven days")
        return check.ok
    }

    static func updater() -> Bool {
        let check = Checker()
        check(!Updater.shared.isAvailable, "Sparkle stays off outside a built Toolbox.app")
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Info.plist")
        let info = NSDictionary(contentsOf: plist)
        check((info?["SUFeedURL"] as? String) == "https://raw.githubusercontent.com/caldvs/toolbox/main/appcast.xml"
              && (info?["SUPublicEDKey"] as? String)?.count == 44, "Info.plist has the feed and the update key")
        return check.ok
    }

    /// Half-written CoreML compiles from launches that were quit are removed; the finished one and any
    /// compile a running process still owns are kept.
    static func modelCache() -> Bool {
        let check = Checker()
        let fm = FileManager.default
        let root = tempDir("e5rt")
        defer { try? fm.removeItem(at: root) }
        let dir = root.appendingPathComponent("26B131/82BB")
        let names = ["2951.bundle", "2951.tmp.111_5.bundle", "2951.tmp.222_6.bundle", "2951.tmp.\(getpid())_7.bundle", "other.txt"]
        for n in names {
            try? fm.createDirectory(at: dir.appendingPathComponent(n).appendingPathComponent("H16G.bundle"), withIntermediateDirectories: true)
        }
        let removed = Transcriber.removeAbandonedCompiles(in: root, isRunning: { $0 == 222 })
        let left = Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
        check(removed == 1, "one abandoned compile removed (\(removed))")
        check(!left.contains("2951.tmp.111_5.bundle"), "compile from a quit launch removed")
        check(left.contains("2951.bundle"), "finished model kept")
        check(left.contains("2951.tmp.222_6.bundle"), "compile owned by a running process kept")
        check(left.contains("2951.tmp.\(getpid())_7.bundle"), "this process's own compile kept")
        check(Transcriber.removeAbandonedCompiles(in: root.appendingPathComponent("missing")) == 0, "no cache folder is fine")
        return check.ok
    }
}
