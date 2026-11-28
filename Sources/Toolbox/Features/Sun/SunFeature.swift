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
    /// The arc, its points tagged with the time the sun is there.
    let path: [(CGPoint, Date)]
    let sun: CGPoint
    let sunriseDot: CGPoint?
    let sunsetDot: CGPoint?
    let lightDots: [CGPoint]

    /// The arc's drawing box (points) and where the horizon sits in it.
    static let size = CGSize(width: 320, height: 150)
    static let horizonY: CGFloat = 80
    /// Points per degree below the horizon, down to 18° (full night).
    static let depth: CGFloat = 44 / 18

    init(now: Date, place: SunPlace) {
        self.now = now
        let cal = Calendar.current
        let day = { (offset: Int) in
            Solar.day(containing: cal.date(byAdding: .day, value: offset, to: now) ?? now,
                      latitude: place.latitude, longitude: place.longitude)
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

        // The arc: the night before rising to sunrise (left), a smooth arc over the day,
        // then falling through twilight into the night (right). Below the horizon the depth
        // is the sun's real altitude, so the twilight bands are where the sun really is.
        let hy = Self.horizonY, k = Self.depth
        let left = today.noon.addingTimeInterval(-12 * 3600), right = today.noon.addingTimeInterval(12 * 3600)
        let belowY = { (d: Date) -> CGFloat in hy + CGFloat(min(18, max(0, Solar.horizon - altitude(d)))) * k }
        func tail(from a: Date, to b: Date, x0: CGFloat, x1: CGFloat) -> [(CGPoint, Date)] {
            guard b > a else { return [] }
            return (0...40).map { i in
                let f = Double(i) / 40
                let d = a.addingTimeInterval(b.timeIntervalSince(a) * f)
                return (CGPoint(x: x0 + (x1 - x0) * CGFloat(f), y: belowY(d)), d)
            }
        }
        var path: [(CGPoint, Date)] = []
        if let rise = today.sunrise, let set = today.sunset, rise < set {
            let x0: CGFloat = 72, x1: CGFloat = 248
            path += tail(from: left, to: rise, x0: 6, x1: x0).dropLast()
            let upper = Self.dayArc(from: CGPoint(x: x0, y: hy), to: CGPoint(x: x1, y: hy), peak: 14)
            let lengths = Self.cumulative(upper)
            let total = lengths.last ?? 1
            for (p, l) in zip(upper, lengths) {
                path.append((p, rise.addingTimeInterval(set.timeIntervalSince(rise) * Double(l / total))))
            }
            path += tail(from: set, to: right, x0: x1, x1: Self.size.width - 6).dropFirst()
            sunriseDot = CGPoint(x: x0, y: hy)
            sunsetDot = CGPoint(x: x1, y: hy)
        } else {
            // Polar day or night: plain altitude over the 24 hours.
            let peak = max(1, altitude(today.noon))
            path = (0...120).map { i in
                let f = Double(i) / 120
                let d = left.addingTimeInterval(24 * 3600 * f)
                let a = altitude(d)
                let y = a >= Solar.horizon ? hy - CGFloat(a / peak) * 60 : belowY(d)
                return (CGPoint(x: 6 + (Self.size.width - 12) * CGFloat(f), y: y), d)
            }
            sunriseDot = nil
            sunsetDot = nil
        }
        self.path = path
        sun = Self.point(on: path, at: now)
        lightDots = [today.firstLight, today.lastLight].compactMap { $0 }
            .filter { $0 > left && $0 < right }.map { Self.point(on: path, at: $0) }
    }

    /// Where the path is at a time (its ends if the time is outside it).
    static func point(on path: [(CGPoint, Date)], at date: Date) -> CGPoint {
        guard let first = path.first, let last = path.last else { return .zero }
        if date <= first.1 { return first.0 }
        if date >= last.1 { return last.0 }
        for i in 1..<path.count where path[i].1 >= date {
            let (a, ta) = path[i - 1], (b, tb) = path[i]
            let f = CGFloat(date.timeIntervalSince(ta) / max(1, tb.timeIntervalSince(ta)))
            return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
        }
        return last.0
    }

    /// The day's arc: rises steeply, peaks a little right of centre, falls to the horizon.
    static func dayArc(from a: CGPoint, to b: CGPoint, peak: CGFloat) -> [CGPoint] {
        // Shape traced from the reference: x across 0…1, height 0…1.
        let shape: [(CGFloat, CGFloat)] = [(0, 0), (0.09, 0.25), (0.27, 0.73), (0.5, 1), (0.71, 0.91), (0.875, 0.53), (1, 0)]
        let h = a.y - peak
        let pts = shape.map { CGPoint(x: a.x + (b.x - a.x) * $0.0, y: a.y - h * $0.1) }
        var out: [CGPoint] = [pts[0]]
        for i in 0..<(pts.count - 1) {  // Catmull-Rom through the points
            let p0 = pts[max(0, i - 1)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(pts.count - 1, i + 2)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            for s in 1...16 {
                let t = CGFloat(s) / 16, u = 1 - t
                out.append(CGPoint(x: u * u * u * p1.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p2.x,
                                   y: u * u * u * p1.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p2.y))
            }
        }
        return out
    }

    static func cumulative(_ pts: [CGPoint]) -> [CGFloat] {
        var total: CGFloat = 0
        return pts.enumerated().map { i, p in
            if i > 0 { total += hypot(p.x - pts[i - 1].x, p.y - pts[i - 1].y) }
            return total
        }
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
    static let violet = Color(red: 0.55, green: 0.36, blue: 0.96)
    static let amber = Color(red: 0.94, green: 0.62, blue: 0.15)
}

// MARK: - Open tab

private struct SunOpenView: View {
    @ObservedObject var sun: SunFeature

    var body: some View {
        let sky = sun.sky
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(sky.phase.name) · \(sun.place.name)")
                    .font(.system(size: 13)).foregroundStyle(.primary.opacity(0.5))
                    .lineLimit(1)
                if let next = sky.next {
                    Text(next.name)
                        .font(.system(size: 34, weight: .bold)).tracking(-0.5)
                        .padding(.top, 1)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(SkyNow.clock(next.date)).font(.system(size: 19, weight: .medium).monospacedDigit())
                        Text("in \(SkyNow.span(next.date.timeIntervalSince(sky.now)))")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(SunColors.blue)
                    }
                    .padding(.top, 3)
                    progressBar(sky).padding(.top, 12)
                } else {
                    Text(sky.phase == .day ? "No sunset" : "No sunrise")
                        .font(.system(size: 34, weight: .bold)).tracking(-0.5)
                }
                Text(footnote(sky))
                    .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.5))
                    .padding(.top, 9)
            }
            .frame(width: 236, alignment: .leading)
            Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1)
                .padding(.vertical, 6).padding(.horizontal, 24)
            SunArcView(sky: sky)
                .frame(width: SkyNow.size.width, height: SkyNow.size.height)
            Spacer(minLength: 0)
        }
        .onAppear { sun.tabAppeared() }
    }

    private func progressBar(_ sky: SkyNow) -> some View {
        var f = 0.0
        if let next = sky.next, let prev = sky.previous {
            f = sky.now.timeIntervalSince(prev.date) / max(1, next.date.timeIntervalSince(prev.date))
        }
        return ZStack(alignment: .leading) {
            Capsule().fill(Color.primary.opacity(0.14))
            Capsule().fill(LinearGradient(colors: [SunColors.blue, SunColors.violet], startPoint: .leading, endPoint: .trailing))
                .frame(width: 196 * CGFloat(min(1, max(0.02, f))))
        }
        .frame(width: 196, height: 5)
    }

    private func footnote(_ sky: SkyNow) -> String {
        if let set = sky.lastSunset { return "Sunset was \(SkyNow.span(sky.now.timeIntervalSince(set))) ago" }
        if sky.phase == .day, let last = sky.today.lastLight, last > sky.now { return "Light until \(SkyNow.clock(last))" }
        if sky.next?.name == "First light", let rise = sky.today.sunrise, rise > sky.now {
            return "Sunrise at \(SkyNow.clock(rise))"
        }
        return " "
    }
}

private struct SunArcView: View {
    let sky: SkyNow

    var body: some View {
        let hy = SkyNow.horizonY, k = SkyNow.depth, w = SkyNow.size.width
        let up = sky.phase == .day
        ZStack(alignment: .topLeading) {
            // Twilight bands under the horizon, lightest first, fading out at the sides.
            VStack(spacing: 0) {
                ForEach(Array([0.15, 0.09, 0.045].enumerated()), id: \.offset) { _, alpha in
                    Rectangle().fill(SunColors.blue.opacity(alpha)).frame(height: 6 * k)
                }
            }
            .frame(width: w)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                         .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            .offset(y: hy)
            Path { p in p.move(to: CGPoint(x: 0, y: hy)); p.addLine(to: CGPoint(x: w, y: hy)) }
                .stroke(Color.primary.opacity(0.18), lineWidth: 1)

            ArcLine(points: sky.path.map(\.0))
                .stroke(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            ArcLine(points: travelled)
                .stroke(LinearGradient(colors: [Color(red: 0.12, green: 0.43, blue: 1), SunColors.blue],
                                       startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))

            ForEach(Array(sky.lightDots.enumerated()), id: \.offset) { _, p in
                Circle().fill(Color.primary.opacity(0.6)).frame(width: 5, height: 5).position(p)
            }
            if let rise = sky.sunriseDot, let set = sky.sunsetDot {
                Circle().fill(Color.primary).frame(width: 7, height: 7).position(rise)
                Circle().fill(Color.primary).frame(width: 7, height: 7).position(set)
                label("Sunrise", sky.today.sunrise, at: rise, leading: true)
                label("Sunset", sky.today.sunset, at: set, leading: false)
            }

            sunMark(up: up).position(sky.sun)
        }
        .frame(width: w, height: SkyNow.size.height, alignment: .topLeading)
    }

    /// The path up to now.
    private var travelled: [CGPoint] {
        var pts = sky.path.filter { $0.1 <= sky.now }.map(\.0)
        if !pts.isEmpty { pts.append(sky.sun) }
        return pts
    }

    private func label(_ name: String, _ date: Date?, at p: CGPoint, leading: Bool) -> some View {
        let isNext = sky.next?.name == name
        return VStack(alignment: leading ? .leading : .trailing, spacing: 1) {
            Text(name).font(.system(size: 12, weight: isNext ? .bold : .regular))
                .foregroundStyle(.primary.opacity(isNext ? 1 : 0.55))
            Text(date.map(SkyNow.clock) ?? "–").font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.primary.opacity(isNext ? 0.85 : 0.45))
        }
        .fixedSize()
        .frame(width: 80, alignment: leading ? .leading : .trailing)
        .position(x: leading ? p.x + 52 : p.x - 52, y: p.y + 22)
    }

    @ViewBuilder private func sunMark(up: Bool) -> some View {
        switch sky.phase {
        case .day:
            ZStack {
                Circle().fill(RadialGradient(stops: [
                    .init(color: .white, location: 0),
                    .init(color: Color(red: 1, green: 0.95, blue: 0.81).opacity(0.95), location: 0.25),
                    .init(color: Color(red: 1, green: 0.81, blue: 0.44).opacity(0.45), location: 0.55),
                    .init(color: Color(red: 1, green: 0.69, blue: 0).opacity(0), location: 1),
                ], center: .center, startRadius: 0, endRadius: 22)).frame(width: 44, height: 44)
                Circle().fill(Color(red: 1, green: 0.85, blue: 0.5)).frame(width: 13, height: 13)
                Circle().fill(Color.white).frame(width: 9, height: 9)
            }
        case .civil, .nautical:
            ZStack {
                Circle().fill(SunColors.amber.opacity(0.22)).frame(width: 22, height: 22)
                Circle().fill(Color(red: 1, green: 0.78, blue: 0.5)).frame(width: 10, height: 10)
            }
        case .astronomical, .night:
            Circle().fill(Color.primary.opacity(0.45)).frame(width: 9, height: 9)
        }
    }
}

private struct ArcLine: Shape {
    let points: [CGPoint]
    func path(in rect: CGRect) -> Path {
        var p = Path()
        if points.count > 1 { p.addLines(points) }
        return p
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
