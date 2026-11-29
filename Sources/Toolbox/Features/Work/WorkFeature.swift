import AppKit
import SwiftUI

/// Clock in and out from the notch; every session goes into a worksheet that builds up over time.
final class WorkFeature: Feature {
    @Published private(set) var sessions: [WorkSession]
    /// Moves on every 30 seconds while clocked in, so running times stay current.
    @Published var now = Date()
    @Published var dailyHours: Double {
        didSet { if persist { UserDefaults.standard.set(dailyHours, forKey: Self.hoursKey) } }
    }

    private static let hoursKey = "workDailyHours"
    private let persist: Bool
    private var ticker: Timer?

    init(persist: Bool = true) {
        self.persist = persist
        if persist { UserDefaults.standard.register(defaults: [Self.hoursKey: 7.5]) }
        sessions = persist ? WorkLog.load() : []
        dailyHours = persist ? UserDefaults.standard.double(forKey: Self.hoursKey) : 7.5
        super.init(id: "work", name: "Work", symbol: "clock.badge.checkmark",
                   tint: Color(red: 0.2, green: 0.7, blue: 0.4),
                   summary: "Clock in and out; builds a worksheet of your hours")
    }

    /// Snapshots: made-up sessions, never saved.
    func showForSnapshot(_ sessions: [WorkSession], at date: Date) {
        self.sessions = sessions
        now = date
    }

    var running: WorkSession? { sessions.last { $0.end == nil } }
    var isClockedIn: Bool { running != nil }
    var today: TimeInterval { WorkLog.worked(on: now, in: sessions, now: now) }
    var week: [(day: Date, worked: TimeInterval)] {
        WorkLog.week(containing: now).map { ($0, WorkLog.worked(on: $0, in: sessions, now: now)) }
    }

    override var isLive: Bool { isClockedIn }
    override var closedBehaviour: String { "Shows today's time while clocked in" }
    override func content() -> AnyView { AnyView(WorkOpenView(work: self)) }
    override func compact() -> AnyView { AnyView(WorkCompactView(work: self)) }
    override func splitWing() -> (left: AnyView, right: AnyView) {
        (AnyView(WorkDot(work: self)), AnyView(WorkTodayText(work: self, size: 13)))
    }
    override func settingsView() -> AnyView? { AnyView(WorkSettingsView(work: self)) }

    override func enabledDidChange(_ on: Bool) {
        ticker?.invalidate()
        ticker = nil
        guard on, persist, !NotchModel.rendering else { return }
        now = Date()
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.now = Date() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    func toggle() {
        let t = Date()
        now = t
        if let i = sessions.lastIndex(where: { $0.end == nil }) {
            sessions[i].end = t
        } else {
            sessions.append(WorkSession(start: t))
        }
        save()
    }

    // MARK: Editing (Settings)

    func update(_ session: WorkSession) {
        guard let i = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        var s = session
        if let end = s.end, end < s.start { s.end = s.start }
        sessions[i] = s
        sessions.sort { $0.start < $1.start }
        save()
    }

    func delete(_ id: UUID) {
        sessions.removeAll { $0.id == id }
        save()
    }

    /// A finished session for a day that wasn't clocked, 9:00 to 9:00 plus the daily hours.
    func addDay() {
        let start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
        sessions.append(WorkSession(start: start, end: start.addingTimeInterval(dailyHours * 3600)))
        sessions.sort { $0.start < $1.start }
        save()
    }

    private func save() {
        guard persist else { return }
        WorkLog.save(sessions)
    }
}

private enum WorkColors {
    static let green = Color(red: 0.2, green: 0.78, blue: 0.42)
}

// MARK: - Open tab

private struct WorkOpenView: View {
    @ObservedObject var work: WorkFeature

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Circle().fill(work.isClockedIn ? WorkColors.green : Color.primary.opacity(0.3))
                        .frame(width: 7, height: 7)
                    Text(statusTitle).tracking(0.6)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.55))
                Text(WorkLog.hm(work.today))
                    .font(.system(size: 46, weight: .regular).monospacedDigit())
                    .padding(.top, 1)
                Text(statusDetail)
                    .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.5))
                    .lineLimit(1)
                    .padding(.top, 1)
                Button(work.isClockedIn ? "Clock out" : "Clock in") { work.toggle() }
                    .buttonStyle(PillButtonStyle(primary: true))
                    .padding(.top, 10)
            }
            .frame(width: 200, alignment: .leading)
            Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1)
                .padding(.vertical, 8).padding(.horizontal, 26)
            WeekBars(work: work).frame(width: 300)
            Spacer(minLength: 0)
        }
    }

    private var statusTitle: String {
        guard let run = work.running else { return "TODAY" }
        return Calendar.current.isDate(run.start, inSameDayAs: work.now) ? "CLOCKED IN" : "STILL CLOCKED IN"
    }

    private var statusDetail: String {
        let clock = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        if let run = work.running {
            if Calendar.current.isDate(run.start, inSameDayAs: work.now) { return "Since \(clock(run.start))" }
            return "Since \(run.start.formatted(.dateTime.weekday(.abbreviated))) \(clock(run.start)) · fix in Settings"
        }
        if let last = work.sessions.last(where: { $0.end.map { Calendar.current.isDate($0, inSameDayAs: work.now) } ?? false }),
           let end = last.end {
            return "Clocked out at \(clock(end))"
        }
        return "Not clocked in today"
    }
}

/// This week, Monday first: one bar per day against the daily target.
private struct WeekBars: View {
    @ObservedObject var work: WorkFeature

    var body: some View {
        let days = work.week
        let total = days.reduce(0) { $0 + $1.worked }
        let target = work.dailyHours * 3600
        let top = max(target * 1.25, days.map(\.worked).max() ?? 0)
        let barHeight: CGFloat = 78
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(WorkLog.hm(total)) of \(WorkLog.hm(target * 5))")
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(.primary.opacity(0.55))
            }
            ZStack(alignment: .bottom) {
                // The daily target.
                Rectangle().fill(Color.primary.opacity(0.18)).frame(height: 1)
                    .offset(y: -barHeight * CGFloat(target / top))
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                        let isToday = Calendar.current.isDate(d.day, inSameDayAs: work.now)
                        VStack(spacing: 5) {
                            ZStack(alignment: .bottom) {
                                Capsule().fill(Color.primary.opacity(0.08)).frame(width: 18, height: barHeight)
                                Capsule().fill(isToday ? WorkColors.green : Color.primary.opacity(0.45))
                                    .frame(width: 18, height: d.worked > 0 ? max(6, barHeight * CGFloat(d.worked / top)) : 0)
                            }
                            Text(d.day.formatted(.dateTime.weekday(.narrow)))
                                .font(.system(size: 11, weight: isToday ? .bold : .regular))
                                .foregroundStyle(.primary.opacity(isToday ? 1 : 0.5))
                            Text(d.worked > 0 ? WorkLog.hm(d.worked) : "–")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.primary.opacity(isToday ? 0.85 : 0.45))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: barHeight + 36, alignment: .bottom)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Closed notch

private struct WorkDot: View {
    @ObservedObject var work: WorkFeature
    var body: some View {
        Circle().fill(WorkColors.green).frame(width: 8, height: 8)
            .accessibilityLabel("Clocked in")
    }
}

private struct WorkTodayText: View {
    @ObservedObject var work: WorkFeature
    let size: CGFloat
    var body: some View {
        Text(WorkLog.hm(work.today)).font(.system(size: size, weight: .semibold).monospacedDigit())
    }
}

private struct WorkCompactView: View {
    @ObservedObject var work: WorkFeature
    var body: some View {
        HStack(spacing: 6) {
            WorkDot(work: work)
            WorkTodayText(work: work, size: 12)
        }
    }
}

// MARK: - Settings

private struct WorkSettingsView: View {
    @ObservedObject var work: WorkFeature

    var body: some View {
        Form {
            Section {
                Stepper("Daily hours: \(String(format: "%g", work.dailyHours))",
                        value: $work.dailyHours, in: 1...12, step: 0.5)
                Text("Sets the target line on the week's bars.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Worksheet") {
                HStack {
                    Button("Open worksheet") {
                        if !FileManager.default.fileExists(atPath: WorkLog.csvURL.path) { WorkLog.save(work.sessions) }
                        NSWorkspace.shared.open(WorkLog.csvURL)
                    }
                    Button("Show in Finder") {
                        if !FileManager.default.fileExists(atPath: WorkLog.csvURL.path) { WorkLog.save(work.sessions) }
                        NSWorkspace.shared.activateFileViewerSelecting([WorkLog.csvURL])
                    }
                }
                Text("A spreadsheet (CSV) of every session, kept up to date as you clock in and out.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section {
                ForEach(Array(work.sessions.suffix(40).reversed())) { session in
                    SessionRow(work: work, session: session)
                }
                Button("Add a day") { work.addDay() }
            } header: {
                Text("Sessions")
            } footer: {
                Text("Fix a time you forgot to clock, or add a day you missed. Newest first.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct SessionRow: View {
    let work: WorkFeature
    let session: WorkSession

    var body: some View {
        HStack(spacing: 10) {
            DatePicker("In", selection: Binding(get: { session.start }, set: { var s = session; s.start = $0; work.update(s) }),
                       displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
            Text("to").foregroundStyle(.secondary)
            if let end = session.end {
                DatePicker("Out", selection: Binding(get: { end }, set: { var s = session; s.end = $0; work.update(s) }),
                           displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                Spacer()
                Text(WorkLog.hm(end.timeIntervalSince(session.start))).monospacedDigit().foregroundStyle(.secondary)
            } else {
                Text("still clocked in").foregroundStyle(.secondary)
                Spacer()
            }
            Button {
                work.delete(session.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete this session")
        }
    }
}
