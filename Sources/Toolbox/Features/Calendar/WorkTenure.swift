import Foundation

/// Work anniversary maths. Milestones are every month for the first year (1–11 months),
/// then every six months: 1 year, 1.5 years, 2 years, 2.5 years…
struct WorkMilestone: Equatable {
    let months: Int
    let date: Date
    var label: String { WorkTenure.label(months: months) }
}

enum WorkTenure {
    static func isMilestone(_ months: Int) -> Bool { months >= 1 && (months < 12 || months % 6 == 0) }

    static func label(months n: Int) -> String {
        if n < 12 { return n == 1 ? "1 month" : "\(n) months" }
        let years = n / 12
        if n % 12 == 0 { return years == 1 ? "1 year" : "\(years) years" }
        return "\(years).5 years"
    }

    /// The day you reach `months` months. Always counted from the start date, so a 31 January
    /// start gives 28 February, then 31 March.
    static func date(start: Date, months: Int, calendar: Calendar) -> Date {
        calendar.date(byAdding: .month, value: months, to: calendar.startOfDay(for: start))!
    }

    /// The first milestone on or after `day`.
    static func next(onOrAfter day: Date, start: Date, calendar: Calendar) -> WorkMilestone? {
        let today = calendar.startOfDay(for: day)
        for n in 1...1200 where isMilestone(n) {
            let d = date(start: start, months: n, calendar: calendar)
            if d >= today { return WorkMilestone(months: n, date: d) }
        }
        return nil
    }

    static func milestone(on day: Date, start: Date, calendar: Calendar) -> WorkMilestone? {
        guard let m = next(onOrAfter: day, start: start, calendar: calendar),
              calendar.isDate(m.date, inSameDayAs: day) else { return nil }
        return m
    }

    /// Milestones that fall inside the month containing `month`.
    static func milestones(inMonthOf month: Date, start: Date, calendar: Calendar) -> [WorkMilestone] {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }
        var result: [WorkMilestone] = []
        for n in 1...1200 where isMilestone(n) {
            let d = date(start: start, months: n, calendar: calendar)
            if d >= interval.end { break }
            if d >= interval.start { result.append(WorkMilestone(months: n, date: d)) }
        }
        return result
    }

    /// "1 year, 2 months, 5 days", or "Starts in 3 days" for a future start.
    static func duration(from start: Date, to day: Date, calendar: Calendar) -> String {
        let a = calendar.startOfDay(for: start), b = calendar.startOfDay(for: day)
        if a > b {
            let days = calendar.dateComponents([.day], from: b, to: a).day ?? 0
            return days == 1 ? "Starts tomorrow" : "Starts in \(days) days"
        }
        let c = calendar.dateComponents([.year, .month, .day], from: a, to: b)
        var parts: [String] = []
        if let y = c.year, y > 0 { parts.append(y == 1 ? "1 year" : "\(y) years") }
        if let m = c.month, m > 0 { parts.append(m == 1 ? "1 month" : "\(m) months") }
        if let d = c.day, d > 0 { parts.append(d == 1 ? "1 day" : "\(d) days") }
        return parts.isEmpty ? "First day" : parts.joined(separator: ", ")
    }

    static func daysUntil(_ date: Date, from day: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: date)).day ?? 0
    }
}
