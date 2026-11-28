import Foundation

/// One calendar day of sun at one place. Any crossing is nil on days it doesn't happen
/// (no sunrise in polar night, no last light on a summer night that never gets that dark).
struct SunDay {
    /// Highest point of the sun.
    let noon: Date
    /// Civil dawn: the sun 6° below the horizon, light enough to see outside.
    let firstLight: Date?
    let sunrise: Date?
    let sunset: Date?
    /// Civil dusk: the end of the light after sunset.
    let lastLight: Date?
}

/// What the sky is doing, from the sun's altitude.
enum SkyPhase: Equatable {
    case day, civil, nautical, astronomical, night

    init(altitude a: Double) {
        if a >= Solar.horizon { self = .day }
        else if a >= -6 { self = .civil }
        else if a >= -12 { self = .nautical }
        else if a >= -18 { self = .astronomical }
        else { self = .night }
    }

    var name: String {
        switch self {
        case .day: return "Daylight"
        case .civil: return "Civil twilight"
        case .nautical: return "Nautical twilight"
        case .astronomical: return "Astronomical twilight"
        case .night: return "Night"
        }
    }
}

/// Low-precision solar position (good to about a minute), worked out on this Mac.
enum Solar {
    /// Sunrise and sunset are when the sun's centre is 0.833° below the horizon (refraction + its radius).
    static let horizon = -0.833
    static let civil = -6.0

    /// The sun's altitude above the horizon, in degrees.
    static func altitude(at date: Date, latitude: Double, longitude: Double) -> Double {
        let r = Double.pi / 180
        let n = date.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545.0  // days since J2000
        let meanLongitude = (280.460 + 0.9856474 * n).truncatingRemainder(dividingBy: 360)
        let anomaly = (357.528 + 0.9856003 * n) * r
        let eclipticLongitude = (meanLongitude + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly)) * r
        let obliquity = (23.439 - 0.0000004 * n) * r
        let declination = asin(sin(obliquity) * sin(eclipticLongitude))
        let rightAscension = atan2(cos(obliquity) * sin(eclipticLongitude), cos(eclipticLongitude))
        var gmst = (18.697374558 + 24.06570982441908 * n).truncatingRemainder(dividingBy: 24)
        if gmst < 0 { gmst += 24 }
        let hourAngle = (gmst * 15 + longitude) * r - rightAscension
        let lat = latitude * r
        return asin(sin(lat) * sin(declination) + cos(lat) * cos(declination) * cos(hourAngle)) / r
    }

    /// The sun's crossings on the calendar day containing `date` (first rising, last setting).
    static func day(containing date: Date, latitude: Double, longitude: Double,
                    calendar: Calendar = .current) -> SunDay {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
        let step: TimeInterval = 120
        var rising: [Double: Date] = [:], setting: [Double: Date] = [:]
        var noon = start, best = -90.0
        var t = start
        var previous = altitude(at: t, latitude: latitude, longitude: longitude)
        while t < end {
            let next = t.addingTimeInterval(step)
            let a = altitude(at: next, latitude: latitude, longitude: longitude)
            if a > best { best = a; noon = next }
            for level in [horizon, civil] {
                // Interpolate the crossing inside this two-minute step.
                let at = t.addingTimeInterval(step * (level - previous) / (a - previous))
                if previous < level, a >= level, rising[level] == nil { rising[level] = at }
                if previous >= level, a < level { setting[level] = at }
            }
            previous = a
            t = next
        }
        return SunDay(noon: noon, firstLight: rising[civil], sunrise: rising[horizon],
                      sunset: setting[horizon], lastLight: setting[civil])
    }
}
