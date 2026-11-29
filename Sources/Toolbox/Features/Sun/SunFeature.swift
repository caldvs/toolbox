import AppKit
import CoreLocation
import SwiftUI

/// Sunrise, sunset and the twilight either side, on an arc for where this Mac is.
final class SunFeature: Feature {
    /// The time being shown. A ticker moves it on every 30 seconds; snapshots set it by hand.
    @Published var now = Date()
    @Published private(set) var place: SunPlace
    @Published var useLocation: Bool {
        didSet {
            guard persist else { return }
            UserDefaults.standard.set(useLocation, forKey: Keys.useLocation)
            if useLocation { locator?.refresh(askIfNeeded: true) } else { place = .fromTimeZone() }
        }
    }
    @Published var showWing: Bool {
        didSet { if persist { UserDefaults.standard.set(showWing, forKey: Keys.showWing) } }
    }

    private enum Keys {
        static let useLocation = "sunUseLocation"
        static let showWing = "sunShowWing"
        static let place = "sunLastPlace"
    }

    private let persist: Bool
    private var locator: SunLocator?
    private var ticker: Timer?

    init(persist: Bool = true) {
        self.persist = persist
        let d = UserDefaults.standard
        if persist { d.register(defaults: [Keys.useLocation: true, Keys.showWing: false]) }
        let located = persist ? d.bool(forKey: Keys.useLocation) : false
        useLocation = located
        showWing = persist ? d.bool(forKey: Keys.showWing) : false
        // The last place Location Services gave, so the tab is right straight after launch.
        if persist, located, let saved = d.dictionary(forKey: Keys.place),
           let name = saved["name"] as? String, let lat = saved["lat"] as? Double, let lon = saved["lon"] as? Double {
            place = SunPlace(name: name, latitude: lat, longitude: lon, precise: true)
        } else {
            place = .fromTimeZone()
        }
        super.init(id: "sun", name: "Sun", symbol: "sun.horizon",
                   tint: Color(red: 0.94, green: 0.62, blue: 0.15),
                   summary: "Sunrise, sunset and twilight where you are")
    }

    /// Snapshots: a fixed place.
    func showForSnapshot(place: SunPlace, at date: Date) {
        self.place = place
        now = date
    }

    override var isLive: Bool { showWing }
    override var closedBehaviour: String { showWing ? "Shows the next sunrise or sunset" : "Hidden when closed" }
    override func content() -> AnyView { AnyView(SunOpenView(sun: self)) }
    override func compact() -> AnyView { AnyView(SunCompactView(sun: self)) }
    override func splitWing() -> (left: AnyView, right: AnyView) {
        (AnyView(SunRing(sun: self)), AnyView(SunNextTime(sun: self, size: 13)))
    }
    override func settingsView() -> AnyView? { AnyView(SunSettingsView(sun: self)) }

    override func start() {
        guard persist, !NotchModel.rendering else { return }
        let locator = SunLocator()
        locator.onPlace = { [weak self] place in
            guard let self, self.useLocation else { return }
            self.place = place
            UserDefaults.standard.set(["name": place.name, "lat": place.latitude, "lon": place.longitude],
                                      forKey: Keys.place)
        }
        locator.onStatus = { [weak self] in self?.objectWillChange.send() }
        self.locator = locator
    }

    override func enabledDidChange(_ on: Bool) {
        ticker?.invalidate()
        ticker = nil
        guard on, persist, !NotchModel.rendering else { return }
        now = Date()
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.now = Date() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        if useLocation { locator?.refresh(askIfNeeded: false) }
    }

    /// The tab was shown: the moment to ask for Location Services the first time.
    func tabAppeared() {
        guard persist, !NotchModel.rendering else { return }
        now = Date()
        if useLocation { locator?.refresh(askIfNeeded: true) }
    }

    var locationNote: String {
        if !useLocation { return "Using your time zone's city. Turn this on for your exact location." }
        if place.precise { return "From Location Services." }
        switch locator?.status {
        case .denied?, .restricted?:
            return "Location Services is off for Toolbox, so this uses your time zone's city. "
                + "Turn it on in System Settings → Privacy & Security → Location Services."
        case .notDetermined?:
            return "Toolbox asks for your location the first time you open the Sun tab. Until then it uses your time zone's city."
        default:
            return "Finding your location…"
        }
    }

    var sky: SkyNow { SkyNow(now: now, place: place) }
}

/// Everything the views need for one moment, worked out in one go.
struct SkyNow {
    struct Event { let name: String; let date: Date }

    let now: Date
    let today: SunDay
    let phase: SkyPhase
    let next: Event?
    let previous: Event?
    /// The most recent sunset, when the sun is down and it was the evening before (not the small hours).
    let lastSunset: Date?
    /// Where the horizon cuts the wave, on the wave's own −1…1 scale: high on short winter days,
    /// low on long summer ones, past the ends when the sun doesn't rise or doesn't set.
    let horizonLevel: Double
    /// Where the sun is along the wave, 0…1 across the 24 hours centred on solar noon.
    let position: Double

    init(now: Date, place: SunPlace, calendar cal: Calendar = .current) {
        self.now = now
        let day = { (offset: Int) in
            Solar.day(containing: cal.date(byAdding: .day, value: offset, to: now) ?? now,
                      latitude: place.latitude, longitude: place.longitude, calendar: cal)
        }
        let yesterday = day(-1), today = day(0), tomorrow = day(1)
        self.today = today
        let altitude = { (d: Date) in Solar.altitude(at: d, latitude: place.latitude, longitude: place.longitude) }
        phase = SkyPhase(altitude: altitude(now))

        var events: [Event] = []
        for d in [yesterday, today, tomorrow] {
            if let t = d.firstLight { events.append(Event(name: "First light", date: t)) }
            if let t = d.sunrise { events.append(Event(name: "Sunrise", date: t)) }
            if let t = d.sunset { events.append(Event(name: "Sunset", date: t)) }
            if let t = d.lastLight { events.append(Event(name: "Last light", date: t)) }
        }
        events.sort { $0.date < $1.date }
        next = events.first { $0.date > now }
        previous = events.last { $0.date <= now }
        let sunsets = [yesterday.sunset, today.sunset].compactMap { $0 }.filter { $0 <= now }
        if phase != .day, let set = sunsets.max(), now.timeIntervalSince(set) < 12 * 3600,
           cal.isDate(set, inSameDayAs: now) || cal.component(.hour, from: now) >= 12 {
            lastSunset = set
        } else {
            lastSunset = nil
        }

        // The wave is one cosine over 24 hours with noon at the top. The horizon sits where
        // the wave is at sunrise and sunset, so the day's share above it is the real day length.
        if let rise = today.sunrise, let set = today.sunset, set > rise {
            horizonLevel = cos(Double.pi * set.timeIntervalSince(rise) / 86400)
        } else {
            horizonLevel = altitude(today.noon) > Solar.horizon ? -1.2 : 1.2
        }
        var offset = now.timeIntervalSince(today.noon).truncatingRemainder(dividingBy: 86400)
        if offset > 43200 { offset -= 86400 }
        if offset < -43200 { offset += 86400 }
        position = (offset + 43200) / 86400
    }

    static func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    static func span(_ seconds: TimeInterval) -> String {
        let m = Int((abs(seconds) / 60).rounded())
        if m < 1 { return "under a minute" }
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}

private enum SunColors {
    static let blue = Color(red: 0.23, green: 0.55, blue: 1.0)
    static let amber = Color(red: 0.94, green: 0.62, blue: 0.15)
    /// The wave above the horizon (day) and below it (night).
    static func dayLine(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.56, green: 0.66, blue: 0.92) : Color(red: 0.40, green: 0.54, blue: 0.90)
    }
    static func nightLine(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.13, green: 0.26, blue: 0.58) : Color(red: 0.16, green: 0.27, blue: 0.55)
    }
    static func sun(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.87, green: 0.84, blue: 1.0) : Color(red: 0.66, green: 0.62, blue: 1.0)
    }
}

// MARK: - Open tab

private struct SunOpenView: View {
    @ObservedObject var sun: SunFeature

    var body: some View {
        let sky = sun.sky
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: icon(sky.next?.name))
                    Text((sky.next?.name ?? (sky.phase == .day ? "No sunset" : "No sunrise")).uppercased())
                        .tracking(0.6)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.55))
                if let next = sky.next {
                    Text(SkyNow.clock(next.date))
                        .font(.system(size: 46, weight: .regular).monospacedDigit())
                        .padding(.top, 1)
                    Text("in \(SkyNow.span(next.date.timeIntervalSince(sky.now)))")
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(SunColors.blue)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(sky.phase.name).foregroundStyle(.primary.opacity(0.7))
                    if let detail = detail(sky) { Text(detail).foregroundStyle(.primary.opacity(0.5)) }
                }
                .font(.system(size: 12))
                .lineLimit(1)
                .padding(.top, 10)
            }
            .frame(width: 240, alignment: .leading)
            Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1)
                .padding(.vertical, 8).padding(.horizontal, 28)
            VStack(alignment: .leading, spacing: 8) {
                SunWave(sky: sky).frame(width: 320, height: 96)
                HStack {
                    Text(sky.today.sunrise.map { "Sunrise \(SkyNow.clock($0))" } ?? "No sunrise today")
                    Spacer()
                    Text(sun.place.name)
                    Spacer()
                    Text(sky.today.sunset.map { "Sunset \(SkyNow.clock($0))" } ?? "No sunset today")
                }
                .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.55))
                .frame(width: 320)
            }
            Spacer(minLength: 0)
        }
        .onAppear { sun.tabAppeared() }
    }

    private func icon(_ name: String?) -> String {
        switch name {
        case "Sunrise"?: return "sunrise"
        case "Sunset"?: return "sunset"
        case "First light"?: return "sun.horizon"
        default: return "moon"
        }
    }

    /// The most useful thing to add under the sky's phase.
    private func detail(_ sky: SkyNow) -> String? {
        if let set = sky.lastSunset {
            return "Sunset was \(SkyNow.span(sky.now.timeIntervalSince(set))) ago"
        } else if sky.phase == .day, let last = sky.today.lastLight, last > sky.now {
            return "Light until \(SkyNow.clock(last))"
        } else if sky.next?.name == "First light", let rise = sky.today.sunrise, rise > sky.now {
            return "Sunrise at \(SkyNow.clock(rise))"
        }
        return nil
    }
}

/// One smooth wave over the 24 hours around solar noon, cut by the horizon: pale above it
/// (day), deep blue below it (night), with the sun as a soft dot on the line.
private struct SunWave: View {
    let sky: SkyNow
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let w: CGFloat = 320, h: CGFloat = 96, line: CGFloat = 4
        let cy = h / 2, amp = h / 2 - 12
        let y = { (f: Double) in cy - amp * CGFloat(cos(2 * Double.pi * (f - 0.5))) }
        let hy = min(h, max(0, cy - amp * CGFloat(sky.horizonLevel)))
        let wave = Path { p in
            for i in 0...160 {
                let f = Double(i) / 160
                let pt = CGPoint(x: CGFloat(f) * w, y: y(f))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        }
        let style = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
        let sunAt = CGPoint(x: CGFloat(sky.position) * w, y: y(sky.position))
        let up = sunAt.y <= hy

        ZStack(alignment: .topLeading) {
            wave.stroke(SunColors.nightLine(scheme), style: style)
                .mask(alignment: .top) { Rectangle().padding(.top, hy) }
            wave.stroke(SunColors.dayLine(scheme), style: style)
                .mask(alignment: .top) { Rectangle().frame(height: hy) }
            Rectangle().fill(Color.primary.opacity(0.4)).frame(width: w, height: 1)
                .offset(y: hy - 0.5)
            ZStack {
                if up {
                    Circle().fill(SunColors.sun(scheme).opacity(0.35)).frame(width: 30, height: 30).blur(radius: 4)
                }
                Circle().fill(up ? SunColors.sun(scheme) : SunColors.nightLine(scheme).opacity(1))
                    .overlay(Circle().stroke(up ? Color.white.opacity(0.9) : SunColors.dayLine(scheme).opacity(0.6),
                                             lineWidth: 1.5))
                    .frame(width: 16, height: 16)
            }
            .position(sunAt)
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .accessibilityElement()
        .accessibilityLabel("The sun is \(up ? "above" : "below") the horizon")
    }
}

// MARK: - Closed notch

private struct SunRing: View {
    @ObservedObject var sun: SunFeature
    var body: some View {
        let sky = sun.sky
        var f = 0.0
        if sky.phase == .day, let rise = sky.today.sunrise, let set = sky.today.sunset {
            f = 1 - sky.now.timeIntervalSince(rise) / max(1, set.timeIntervalSince(rise))
        }
        return ProgressRing(progress: f, lineWidth: 3, tint: SunColors.amber)
            .frame(width: 18, height: 18)
            .accessibilityLabel("\(Int(f * 100)) percent of daylight left")
    }
}

private struct SunNextTime: View {
    @ObservedObject var sun: SunFeature
    let size: CGFloat
    var body: some View {
        Text(sun.sky.next.map { SkyNow.clock($0.date) } ?? "–")
            .font(.system(size: size, weight: .semibold).monospacedDigit())
    }
}

private struct SunCompactView: View {
    @ObservedObject var sun: SunFeature
    var body: some View {
        let next = sun.sky.next?.name
        HStack(spacing: 5) {
            Image(systemName: next == "Sunrise" || next == "First light" ? "sunrise.fill" : "sunset.fill")
                .font(.system(size: 11))
                .foregroundStyle(SunColors.amber)
            SunNextTime(sun: sun, size: 12)
        }
    }
}

// MARK: - Settings

private struct SunSettingsView: View {
    @ObservedObject var sun: SunFeature

    var body: some View {
        Form {
            Section("Location") {
                LabeledContent("Showing", value: sun.place.name)
                Toggle("Use Location Services", isOn: $sun.useLocation)
                Text(sun.locationNote).font(.callout).foregroundStyle(.secondary)
            }
            Section("Closed notch") {
                Toggle("Show the next sunrise or sunset", isOn: $sun.showWing)
            }
        }
        .formStyle(.grouped)
    }
}
