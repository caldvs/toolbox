import AppKit
import SwiftUI

/// `Toolbox --snapshot <dir>` renders each notch look to PNGs offscreen, for checking layout
/// without screenshots of the real screen. It doesn't start any feature's watching.
@MainActor
enum Snapshot {
    static func run(to dir: URL) {
        NotchModel.rendering = true
        let settings = AppSettings()
        let stash = ScreenshotsFeature(settings: settings)
        let timer = TimerFeature(settings: settings)
        let shelf = ShelfFeature()
        let registry = FeatureRegistry(features: [stash, timer, shelf], settings: settings)
        let model = NotchModel(registry: registry)
        for f in [stash, timer, shelf] as [Feature] { f.host = model }
        model.notchSize = CGSize(width: 185, height: 32)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func save(_ name: String) {
            let view = NotchRootView(model: model)
                .frame(width: 800, height: 330)
                .background(Color(red: 0.8, green: 0.84, blue: 0.88))
                .overlay(alignment: .top) {
                    // The camera housing, so light renders show what the real screen will.
                    UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                        .fill(Color.black).frame(width: 185, height: 32)
                }
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            try? png.write(to: dir.appendingPathComponent("\(name).png"))
        }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

        save("1-idle")
        timer.resume()
        save("2-wings-timer")
        model.post(NotchEvent(left: AnyView(Text("Captured").font(.system(size: 13, weight: .semibold))),
                              right: AnyView(Text("5").font(.system(size: 12, weight: .semibold)))))
        settle()
        save("3-event")
        model.open(selecting: "screenshots"); save("4-open-stash")
        model.open(selecting: "timer"); save("5-open-timer")
        model.open(selecting: "shelf"); save("6-open-shelf")

        // Calendar, with a made-up start date (not saved): first without one, then with one.
        let cal = CalendarFeature(persist: false)
        let registry2 = FeatureRegistry(features: [stash, cal, timer, shelf], settings: settings)
        let model2 = NotchModel(registry: registry2)
        cal.host = model2
        model2.notchSize = model.notchSize
        model2.open(selecting: "calendar")
        func save2(_ name: String) {
            let renderer = ImageRenderer(content: NotchRootView(model: model2).frame(width: 800, height: 330)
                .background(Color(red: 0.8, green: 0.84, blue: 0.88))
                .overlay(alignment: .top) {
                    // The camera housing, so light renders show what the real screen will.
                    UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                        .fill(Color.black).frame(width: 185, height: 32)
                })
            renderer.scale = 2
            if let tiff = renderer.nsImage?.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("\(name).png"))
            }
        }
        save2("7-calendar-empty")
        cal.workStart = Calendar.current.date(byAdding: .day, value: -400, to: Date())
        save2("8-calendar-anniversary")

        // Light mode.
        model.isLight = true; model2.isLight = true
        model.close(); settle(); save("9-light-wings-timer")
        model.open(selecting: "screenshots"); save("10-light-open-stash")
        model.open(selecting: "timer"); save("11-light-open-timer")
        save2("12-light-calendar")

        // Murmur: the tab with your real history (read only), then with words that had nowhere to go.
        let murmur = MurmurFeature()
        let registry3 = FeatureRegistry(features: [stash, murmur, cal, timer, shelf], settings: settings)
        let model3 = NotchModel(registry: registry3)
        murmur.host = model3
        model3.notchSize = model.notchSize
        func save3(_ name: String) {
            let renderer = ImageRenderer(content: NotchRootView(model: model3).frame(width: 800, height: 330)
                .background(Color(red: 0.8, green: 0.84, blue: 0.88)))
            renderer.scale = 2
            if let tiff = renderer.nsImage?.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("\(name).png"))
            }
        }
        model3.open(selecting: "murmur"); save3("13-murmur")
        murmur.state.unplaced = [  // in memory only, never saved
            Dictation(date: Date(), text: "Remember to send Sam the deck before Friday's review", duration: 3, app: "Finder"),
            Dictation(date: Date().addingTimeInterval(-600), text: "Book the table for eight at seven thirty", duration: 2, app: "Safari"),
        ]
        save3("14-murmur-unplaced")
        model3.close(); settle(); save3("15-murmur-wing")

        // One contact sheet of every tab, dark and light (`ui-sheet.png`), in the real tab order.
        let clipboard = ClipboardFeature()
        murmur.state.unplaced = []
        // A few made-up screenshots so the tab is drawn with items, not only empty.
        let fakeDir = FileManager.default.temporaryDirectory.appendingPathComponent("toolbox-snapshot-shots")
        try? FileManager.default.createDirectory(at: fakeDir, withIntermediateDirectories: true)
        let colours: [NSColor] = [.systemBlue, .systemTeal, .systemOrange, .systemGreen]
        let fakes: [(URL, Date)] = colours.enumerated().map { i, c in
            let url = fakeDir.appendingPathComponent("shot\(i).png")
            let img = NSImage(size: NSSize(width: 288, height: 180), flipped: false) { r in
                NSColor.white.setFill(); r.fill()
                c.withAlphaComponent(0.35).setFill(); NSRect(x: 0, y: 0, width: r.width, height: r.height * 0.75).fill()
                return true
            }
            if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
            return (url, Date().addingTimeInterval(-Double(i * 7 + 1) * 60))
        }
        stash.showForSnapshot(fakes)
        shelf.showForSnapshot([
            ShelfItem(url: URL(string: "https://contoso.sharepoint.com/sites/Team/Plan.docx")!, title: "Document"),
            ShelfItem(url: fakes[0].0),
            ShelfItem(url: fakes[1].0),
        ])
        let sun = SunFeature(persist: false)
        let london = SunPlace(name: "London", latitude: 51.5074, longitude: -0.1278, precise: true)
        let today = Calendar.current.startOfDay(for: Date())
        sun.showForSnapshot(place: london, at: today.addingTimeInterval(13 * 3600 + 40 * 60))
        let work = WorkFeature(persist: false)
        let monday = WorkLog.week(containing: Date())[0]
        func at(_ d: Int, _ h: Double) -> Date { monday.addingTimeInterval(Double(d) * 86400 + h * 3600) }
        let workNow = Date()
        let todayIndex = max(0, min(6, Calendar.current.dateComponents([.day], from: monday, to: workNow).day ?? 0))
        var fakeSessions: [WorkSession] = []
        for d in 0..<todayIndex where d < 5 {
            fakeSessions.append(WorkSession(start: at(d, 8.75), end: at(d, 12.5)))
            fakeSessions.append(WorkSession(start: at(d, 13.25), end: at(d, 17.4 + Double(d % 3) * 0.3)))
        }
        fakeSessions.append(WorkSession(start: workNow.addingTimeInterval(-3 * 3600 - 41 * 60), end: nil))
        work.showForSnapshot(fakeSessions, at: workNow)
        let everything: [Feature] = [stash, clipboard, murmur, cal, timer, shelf, sun, work]
        let registry4 = FeatureRegistry(features: everything, settings: settings)
        func tile(_ id: String?, light: Bool) -> some View {
            let m = NotchModel(registry: registry4)
            m.notchSize = model.notchSize
            m.isLight = light
            if let id { m.open(selecting: id) }
            return VStack(alignment: .leading, spacing: 6) {
                Text("\(id.map { i in everything.first { $0.id == i }?.name ?? i } ?? "Closed, timer running") · \(light ? "light" : "dark")")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.black.opacity(0.6))
                NotchRootView(model: m)
                    .frame(width: 800, height: id == nil ? 60 : m.shapeSize.height + 4, alignment: .top)
                    .clipped()
                    .background(light ? Color(red: 0.86, green: 0.89, blue: 0.93) : Color(red: 0.25, green: 0.28, blue: 0.33))
                    .overlay(alignment: .top) {
                        UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                            .fill(Color.black).frame(width: 185, height: 32)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        let ids: [String?] = [nil] + everything.map { Optional($0.id) }
        let sheet = HStack(alignment: .top, spacing: 28) {
            ForEach([false, true], id: \.self) { light in
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(ids.enumerated()), id: \.offset) { _, id in tile(id, light: light) }
                }
            }
        }
        .padding(28)
        .background(Color.white)
        // The Sun tab through a whole day and night, in London (`sun-sheet.png`).
        let sunRegistry = FeatureRegistry(features: everything, settings: settings)
        let moments: [(Int, Int)] = [(1, 30), (6, 50), (7, 25), (10, 0), (13, 40), (15, 40), (16, 15), (16, 55), (17, 35), (21, 0)]
        let sunSheet = VStack(alignment: .leading, spacing: 18) {
            ForEach(Array(moments.enumerated()), id: \.offset) { _, hm in
                let m = NotchModel(registry: sunRegistry)
                m.notchSize = model.notchSize
                m.open(selecting: "sun")
                let at = today.addingTimeInterval(Double(hm.0 * 3600 + hm.1 * 60))
                let s2 = SunFeature(persist: false)
                s2.showForSnapshot(place: london, at: at)
                let reg = FeatureRegistry(features: [stash, clipboard, murmur, cal, timer, shelf, s2], settings: settings)
                let mm = NotchModel(registry: reg)
                mm.notchSize = model.notchSize
                mm.open(selecting: "sun")
                return VStack(alignment: .leading, spacing: 6) {
                    Text(String(format: "%02d:%02d", hm.0, hm.1)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.black.opacity(0.6))
                    NotchRootView(model: mm)
                        .frame(width: 800, height: mm.shapeSize.height + 4, alignment: .top)
                        .clipped()
                        .background(Color(red: 0.25, green: 0.28, blue: 0.33))
                        .overlay(alignment: .top) {
                            UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                                .fill(Color.black).frame(width: 185, height: 32)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .padding(28)
        .background(Color.white)
        let sunRenderer = ImageRenderer(content: sunSheet)
        sunRenderer.scale = 2
        if let tiff = sunRenderer.nsImage?.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("sun-sheet.png"))
        }
        _ = sunRegistry

        let sheetRenderer = ImageRenderer(content: sheet)
        sheetRenderer.scale = 2
        if let tiff = sheetRenderer.nsImage?.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("ui-sheet.png"))
        }
    }
}
