import AppKit
import SwiftUI

/// A simple month view, plus work anniversaries counted from a start date you set.
/// On a milestone day the notch pops up once and shows a small badge while closed.
final class CalendarFeature: Feature {
    private let calendar = Calendar.autoupdatingCurrent
    private let persist: Bool

    @Published var shownMonth = Date()
    @Published var workStart: Date? {
        didSet {
            guard persist else { return }
            if let workStart {
                UserDefaults.standard.set(workStart.timeIntervalSince1970, forKey: Self.startKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.startKey)
            }
        }
    }
    @Published private(set) var today = Date()

    private static let startKey = "workStartDate"
    private static let celebratedKey = "workAnniversaryCelebratedDay"
    private var ticker: Timer?

    init(persist: Bool = true) {
        self.persist = persist
        if persist, let t = UserDefaults.standard.object(forKey: Self.startKey) as? Double {
            workStart = Date(timeIntervalSince1970: t)
        }
        super.init(id: "calendar", name: "Calendar", symbol: "calendar",
                   tint: Color(red: 0.86, green: 0.15, blue: 0.15),
                   summary: "This month at a glance, and how long you’ve been at work")
    }

    override var closedBehaviour: String { "Badge on anniversaries" }
    override var isLive: Bool { todaysMilestone != nil }

    override func start() {
        checkDay()
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.checkDay() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    override func content() -> AnyView { AnyView(CalendarOpenView(cal: self)) }
    /// A little taller than the default so two months of 18 pt rows fit.
    override var contentHeight: CGFloat { 152 }
    override func compact() -> AnyView { AnyView(MilestoneBadge(cal: self, short: true)) }
    override func splitWing() -> (left: AnyView, right: AnyView) {
        (AnyView(Image(systemName: "party.popper.fill").foregroundStyle(.orange)),
         AnyView(MilestoneBadge(cal: self, short: false)))
    }
    override func settingsView() -> AnyView? { AnyView(CalendarSettingsView(cal: self)) }

    // MARK: Derived values

    var todaysMilestone: WorkMilestone? {
        guard let workStart else { return nil }
        return WorkTenure.milestone(on: today, start: workStart, calendar: calendar)
    }

    var nextMilestone: WorkMilestone? {
        guard let workStart else { return nil }
        // Today's milestone is shown separately, so "next" starts tomorrow.
        let from = calendar.date(byAdding: .day, value: todaysMilestone == nil ? 0 : 1, to: today)!
        return WorkTenure.next(onOrAfter: from, start: workStart, calendar: calendar)
    }

    var tenureText: String? {
        workStart.map { WorkTenure.duration(from: $0, to: today, calendar: calendar) }
    }

    func upcoming(_ count: Int) -> [WorkMilestone] {
        guard let workStart else { return [] }
        var result: [WorkMilestone] = []
        var day = today
        while result.count < count, let m = WorkTenure.next(onOrAfter: day, start: workStart, calendar: calendar) {
            result.append(m)
            day = calendar.date(byAdding: .day, value: 1, to: m.date)!
        }
        return result
    }

    func daysUntil(_ date: Date) -> Int { WorkTenure.daysUntil(date, from: today, calendar: calendar) }

    /// The shown month, or a month after it (the open tab shows two side by side).
    func month(_ offset: Int = 0) -> Date {
        calendar.date(byAdding: .month, value: offset, to: shownMonth) ?? shownMonth
    }

    func monthTitle(_ offset: Int = 0) -> String {
        month(offset).formatted(.dateTime.month(.wide).year())
    }

    var showingThisMonth: Bool { calendar.isDate(shownMonth, equalTo: today, toGranularity: .month) }

    /// Single-letter weekday names in the user's week order (Monday first in the UK).
    var weekdaySymbols: [String] {
        let s = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(s[first...] + s[..<first])
    }

    /// A month (the shown one, or `offset` months after it) as rows of 7 days, with nil for blanks.
    func weeks(_ offset: Int = 0) -> [[Date?]] {
        let shownMonth = month(offset)
        guard let interval = calendar.dateInterval(of: .month, for: shownMonth),
              let range = calendar.range(of: .day, in: .month, for: shownMonth) else { return [] }
        let lead = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        var days: [Date?] = Array(repeating: nil, count: lead)
        days += range.map { calendar.date(byAdding: .day, value: $0 - 1, to: interval.start) }
        while days.count % 7 != 0 { days.append(nil) }
        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<$0 + 7]) }
    }

    func milestone(on day: Date) -> WorkMilestone? {
        guard let workStart else { return nil }
        return WorkTenure.milestones(inMonthOf: day, start: workStart, calendar: calendar)
            .first { calendar.isDate($0.date, inSameDayAs: day) }
    }

    func isToday(_ day: Date) -> Bool { calendar.isDate(day, inSameDayAs: today) }
    func dayNumber(_ day: Date) -> String { "\(calendar.component(.day, from: day))" }

    // MARK: Actions

    func shiftMonth(_ delta: Int) {
        shownMonth = calendar.date(byAdding: .month, value: delta, to: shownMonth) ?? shownMonth
    }

    func goToToday() { shownMonth = today }

    func addStartDate() { host?.onOpenSettings(id) }

    private func checkDay() {
        let now = Date()
        if !calendar.isDate(now, inSameDayAs: today) {
            if showingThisMonth { shownMonth = now }
            today = now
        }
        celebrateIfNeeded()
    }

    private func celebrateIfNeeded() {
        guard persist, let m = todaysMilestone else { return }
        let key = today.formatted(.iso8601.year().month().day())
        guard UserDefaults.standard.string(forKey: Self.celebratedKey) != key else { return }
        UserDefaults.standard.set(key, forKey: Self.celebratedKey)
        host?.post(NotchEvent(
            left: AnyView(HStack(spacing: 8) {
                Image(systemName: "party.popper.fill").foregroundStyle(.orange)
                Text("Work anniversary").font(.system(size: 13, weight: .semibold))
            }),
            right: AnyView(Text("\(m.label) today").font(.system(size: 12, weight: .medium))),
            duration: 8
        ))
    }
}

// MARK: - Views

private struct MilestoneBadge: View {
    @ObservedObject var cal: CalendarFeature
    let short: Bool
    var body: some View {
        if let m = cal.todaysMilestone {
            HStack(spacing: 5) {
                if short { Image(systemName: "party.popper.fill").foregroundStyle(.orange) }
                Text(m.label).font(.system(size: 12, weight: .semibold))
            }
            .accessibilityLabel("Work anniversary today: \(m.label)")
        }
    }
}

private struct CalendarOpenView: View {
    @ObservedObject var cal: CalendarFeature

    var body: some View {
        // The grid is the point: two months take most of the width, the anniversary gets a narrow column.
        HStack(alignment: .top, spacing: 24) {
            MonthGrid(cal: cal, offset: 0)
            MonthGrid(cal: cal, offset: 1)
            Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1)
            AnniversaryPanel(cal: cal).frame(width: 150, alignment: .leading)
        }
        .padding(.horizontal, 2)
    }
}

private struct MonthGrid: View {
    @ObservedObject var cal: CalendarFeature
    let offset: Int
    static let rowHeight: CGFloat = 18

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 6) {
                Text(cal.monthTitle(offset)).font(.system(size: 12, weight: .semibold))
                Spacer()
                // Navigation sits on the right-hand month.
                if offset == 1 {
                    if !cal.showingThisMonth {
                        Button("Today") { cal.goToToday() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.notchAccent)
                    }
                    arrow("chevron.left", "Previous month") { cal.shiftMonth(-1) }
                    arrow("chevron.right", "Next month") { cal.shiftMonth(1) }
                }
            }
            .frame(height: 20)

            HStack(spacing: 0) {
                ForEach(Array(cal.weekdaySymbols.enumerated()), id: \.offset) { _, s in
                    Text(s).frame(maxWidth: .infinity)
                }
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.primary.opacity(0.5))
            .frame(height: 14)

            ForEach(Array(cal.weeks(offset).enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        DayCell(cal: cal, day: week[i]).frame(maxWidth: .infinity)
                    }
                }
                .frame(height: Self.rowHeight)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    private func arrow(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary.opacity(0.7))
        .accessibilityLabel(label)
    }
}

private struct DayCell: View {
    @ObservedObject var cal: CalendarFeature
    let day: Date?

    var body: some View {
        if let day {
            let today = cal.isToday(day)
            let milestone = cal.milestone(on: day)
            Text(cal.dayNumber(day))
                .font(.system(size: 11.5, weight: today || milestone != nil ? .bold : .regular).monospacedDigit())
                .foregroundStyle(today ? Color.white : milestone != nil ? Color.orange : Color.primary.opacity(0.85))
                .frame(width: 26, height: MonthGrid.rowHeight)
                .background(Capsule().fill(today ? Color.notchAccent : Color.clear))
                .help(milestone.map { "Work anniversary: \($0.label)" } ?? "")
        } else {
            Color.clear.frame(height: MonthGrid.rowHeight)
        }
    }
}

/// Today, time at work and the next milestone, compact enough for a 150 pt column.
private struct AnniversaryPanel: View {
    @ObservedObject var cal: CalendarFeature

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(cal.today.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                .font(.system(size: 12, weight: .semibold))
                .frame(height: 20, alignment: .leading)

            if let tenure = cal.tenureText {
                VStack(alignment: .leading, spacing: 2) {
                    label("At work")
                    Text(tenure).font(.system(size: 14, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let m = cal.todaysMilestone {
                    HStack(spacing: 5) {
                        Image(systemName: "party.popper.fill")
                        Text("\(m.label) today").font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.orange)
                } else if let next = cal.nextMilestone {
                    VStack(alignment: .leading, spacing: 2) {
                        label("Next")
                        Text(next.label).font(.system(size: 11.5, weight: .medium))
                        Text("\(next.date.formatted(.dateTime.day().month(.abbreviated).year())) · \(daysText(cal.daysUntil(next.date)))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary.opacity(0.7))
                    }
                }
            } else {
                Text("Add your work start date to track anniversaries.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.primary.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                Button("Add start date") { cal.addStartDate() }
                    .buttonStyle(PillButtonStyle(primary: true))
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.primary.opacity(0.5))
    }

    private func daysText(_ n: Int) -> String {
        n == 0 ? "today" : n == 1 ? "tomorrow" : "in \(n) days"
    }
}

private struct CalendarSettingsView: View {
    @ObservedObject var cal: CalendarFeature

    var body: some View {
        Form {
            Section {
                Toggle("Track work anniversaries", isOn: Binding(
                    get: { cal.workStart != nil },
                    set: { cal.workStart = $0 ? (cal.workStart ?? Calendar.current.startOfDay(for: Date())) : nil }
                ))
                if cal.workStart != nil {
                    DatePicker("Work start date", selection: Binding(
                        get: { cal.workStart ?? Date() },
                        set: { cal.workStart = Calendar.current.startOfDay(for: $0) }
                    ), displayedComponents: .date)
                    if let tenure = cal.tenureText {
                        LabeledContent("At work", value: tenure)
                    }
                }
            } footer: {
                Text("Milestones are every month for the first year, then every six months: 1 year, 1.5 years, 2 years…")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if cal.workStart != nil {
                Section("Coming up") {
                    ForEach(cal.upcoming(5), id: \.months) { m in
                        LabeledContent(m.label) {
                            Text("\(m.date.formatted(date: .abbreviated, time: .omitted)) · in \(cal.daysUntil(m.date)) days")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
