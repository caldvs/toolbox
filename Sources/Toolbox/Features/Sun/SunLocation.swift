import CoreLocation
import Foundation

/// Where the sun times are for.
struct SunPlace: Equatable {
    var name: String
    var latitude: Double
    var longitude: Double
    /// True when it came from Location Services, false when guessed from the time zone.
    var precise: Bool

    /// The Mac's time zone city, from the coordinates macOS keeps in zone.tab. Works offline and
    /// without any permission, so the tab always has something to show.
    static func fromTimeZone(_ zone: TimeZone = .current) -> SunPlace {
        let id = zone.identifier
        let city = id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
        if let text = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) {
            for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                let cols = line.split(separator: "\t")
                if cols.count >= 3, cols[2] == id, let (lat, lon) = parseISO6709(String(cols[1])) {
                    return SunPlace(name: city, latitude: lat, longitude: lon, precise: false)
                }
            }
        }
        return SunPlace(name: "London", latitude: 51.5074, longitude: -0.1278, precise: false)
    }

    /// zone.tab coordinates: ±DDMM±DDDMM or ±DDMMSS±DDDMMSS.
    static func parseISO6709(_ s: String) -> (Double, Double)? {
        guard let split = s.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        func value(_ part: Substring, degreeDigits: Int) -> Double? {
            let sign: Double = part.first == "-" ? -1 : 1
            let digits = Array(part.dropFirst())
            guard digits.count >= degreeDigits + 2, digits.allSatisfy(\.isNumber) else { return nil }
            func num(_ a: Int, _ b: Int) -> Double { Double(String(digits[a..<Swift.min(b, digits.count)])) ?? 0 }
            let deg = num(0, degreeDigits), minutes = num(degreeDigits, degreeDigits + 2)
            let sec = digits.count > degreeDigits + 2 ? num(degreeDigits + 2, degreeDigits + 4) : 0
            return sign * (deg + minutes / 60 + sec / 3600)
        }
        guard let lat = value(s[s.startIndex..<split], degreeDigits: 2),
              let lon = value(s[split...], degreeDigits: 3) else { return nil }
        return (lat, lon)
    }
}

/// Asks Location Services for the Mac's position (once per launch, and again when the tab is
/// opened more than an hour later) and names it with a reverse geocode.
final class SunLocator: NSObject, CLLocationManagerDelegate {
    var onPlace: (SunPlace) -> Void = { _ in }
    var onStatus: () -> Void = {}

    private let manager = CLLocationManager()
    private var lastFix: Date?
    private var wanted = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var status: CLAuthorizationStatus { manager.authorizationStatus }
    var isDenied: Bool { status == .denied || status == .restricted }

    /// Asks for permission the first time; afterwards refreshes the fix if it's stale.
    func refresh(askIfNeeded: Bool) {
        if let lastFix, Date().timeIntervalSince(lastFix) < 3600 { return }
        switch status {
        case .notDetermined:
            guard askIfNeeded else { return }
            wanted = true
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorized:
            manager.requestLocation()
        default:
            break
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onStatus()
        if wanted, status == .authorizedAlways || status == .authorized {
            wanted = false
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        lastFix = Date()
        let coordinate = loc.coordinate
        CLGeocoder().reverseGeocodeLocation(loc) { [weak self] marks, _ in
            let name = marks?.first.flatMap { $0.locality ?? $0.name } ?? SunPlace.fromTimeZone().name
            DispatchQueue.main.async {
                self?.onPlace(SunPlace(name: name, latitude: coordinate.latitude,
                                       longitude: coordinate.longitude, precise: true))
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
