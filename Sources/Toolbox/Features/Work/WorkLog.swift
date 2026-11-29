import Foundation

/// One stretch of work, from clocking in to clocking out. `end` is nil while clocked in.
struct WorkSession: Codable, Identifiable, Equatable {
    var id = UUID()
    var start: Date
    var end: Date?
}

/// The worksheet's maths and files. Sessions live in `sessions.json`; `Worksheet.csv` beside it
/// is rewritten on every change so it can be opened in Numbers or Excel at any time.
enum WorkLog {
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Toolbox/Work", isDirectory: true)
    static let jsonURL = folder.appendingPathComponent("sessions.json")
    static let csvURL = folder.appendingPathComponent("Worksheet.csv")

    static func load(from url: URL = jsonURL) -> [WorkSession] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([WorkSession].self, from: data)) ?? []
    }

    static func save(_ sessions: [WorkSession], json: URL = jsonURL, csv: URL = csvURL) {
        try? FileManager.default.createDirectory(at: json.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(sessions) { try? data.write(to: json, options: .atomic) }
        try? Self.csv(sessions).data(using: .utf8)?.write(to: csv, options: .atomic)
    }

    /// Time worked inside one calendar day, counting only the part of each session that falls in it
    /// (a session running past midnight counts towards both days). A running session counts up to `now`.
    static func worked(on day: Date, in sessions: [WorkSession], now: Date = Date(),
                       calendar: Calendar = .current) -> TimeInterval {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
        return sessions.reduce(0) { total, s in
            let a = max(s.start, start), b = min(s.end ?? now, end)
            return total + max(0, b.timeIntervalSince(a))
        }
    }

    /// The Monday-first week containing `date`.
    static func week(containing date: Date, calendar: Calendar = .current) -> [Date] {
        var cal = calendar
        cal.firstWeekday = 2
        let start = cal.dateInterval(of: .weekOfYear, for: date)?.start ?? cal.startOfDay(for: date)
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    /// One row per session, oldest first, with a daily total on each day's last row.
    static func csv(_ sessions: [WorkSession], now: Date = Date(), calendar: Calendar = .current) -> String {
        let day = DateFormatter(), time = DateFormatter()
        day.calendar = calendar; time.calendar = calendar
        day.timeZone = calendar.timeZone; time.timeZone = calendar.timeZone
        day.dateFormat = "yyyy-MM-dd"
        time.dateFormat = "HH:mm"
        var rows = ["Date,Day,Clock in,Clock out,Hours,Day total"]
        let sorted = sessions.sorted { $0.start < $1.start }
        for (i, s) in sorted.enumerated() {
            let hours = (s.end ?? now).timeIntervalSince(s.start) / 3600
            let isLastOfDay = i == sorted.count - 1 || !calendar.isDate(sorted[i + 1].start, inSameDayAs: s.start)
            let total = isLastOfDay ? String(format: "%.2f", worked(on: s.start, in: sessions, now: now, calendar: calendar) / 3600) : ""
            let weekday = calendar.shortWeekdaySymbols[calendar.component(.weekday, from: s.start) - 1]
            rows.append([day.string(from: s.start), weekday, time.string(from: s.start),
                         s.end.map { time.string(from: $0) } ?? "", String(format: "%.2f", hours), total]
                .joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// 7:32 style, hours and minutes.
    static func hm(_ seconds: TimeInterval) -> String {
        let m = Int(seconds / 60)
        return String(format: "%d:%02d", m / 60, m % 60)
    }
}
