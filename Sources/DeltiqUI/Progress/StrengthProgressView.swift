#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import Charts
import DeltiqCore
import DeltiqData

@available(iOS 17.0, macOS 14.0, *)
private func loc(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

/// DEL-Progress-02A: Kraftfortschritt-Übersicht.
///
/// Zeigt Trainingsüberblick (Sessions, Sätze, Volumen, PRs) gefiltert nach
/// Periode (4W/12W/1J/Gesamt) und eine priorisierte Übungsliste mit geschätztem
/// 1-Wiederholungsmaximum. Tippen auf eine Übung öffnet `StrengthExerciseDetailView`
/// mit 1RM-Trendchart und Bestleistungs-Tabelle.
///
/// Berechnungslogik liegt vollständig in `DeltiqCore.StrengthProgressCalculator`,
/// hier werden nur SwiftData-Objekte in Werttypen projiziert.
@available(iOS 17.0, macOS 14.0, *)
public struct StrengthProgressView: View {

    @Environment(\.dismiss) private var dismiss
    @AppStorage("weight_unit") private var weightUnitRaw: String = "kg"

    @Query(filter: #Predicate<WorkoutSession> { $0.isCompleted == true && $0.isRestDay == false },
           sort: \WorkoutSession.startTime, order: .forward)
    private var sessions: [WorkoutSession]

    @Query(sort: \PersonalRecordEntry.date, order: .forward)
    private var prEntries: [PersonalRecordEntry]

    @State private var period: StrengthProgressCalculator.Period = .twelveWeeks
    @State private var selectedExercise: StrengthProgressCalculator.ExerciseSummary?
    @State private var selectedExerciseLogs: [StrengthProgressCalculator.StrengthLog] = []

    public init() {}

    // MARK: - Projections

    private var weightUnit: String { weightUnitRaw == "lbs" ? "lbs" : "kg" }

    private var allLogs: [StrengthProgressCalculator.StrengthLog] {
        sessions.flatMap { session in
            session.logs.compactMap { log -> StrengthProgressCalculator.StrengthLog? in
                guard let name = log.resolvedExerciseName, !name.isEmpty else { return nil }
                return StrengthProgressCalculator.StrengthLog(
                    sessionStartTime: session.startTime,
                    exerciseName: name,
                    templateID: log.resolvedExerciseTemplateID,
                    weightKg: log.weight,
                    reps: log.reps,
                    rpe: log.rpe,
                    rir: log.rir,
                    isCardio: log.resolvedIsCardio,
                    isTimeBased: log.resolvedIsTimeBased,
                    isPlaceholder: log.isEmptyPlaceholder,
                    isWorkingSet: log.resolvedIsWorkingSet,
                    logID: String(UInt(bitPattern: ObjectIdentifier(log)))
                )
            }
        }
    }

    // Logs filtered to the selected period — feeds the exercise list and detail view.
    // Uses the same lower+upper-bound period check as StrengthProgressCalculator.overviewStats
    // (Audit-Fix: this used to only check the lower bound, so a future-dated log stayed out of
    // the Overview card's counts but still showed up in the exercise list/1RM chart/best sets).
    private var filteredLogs: [StrengthProgressCalculator.StrengthLog] {
        StrengthProgressCalculator.filteredLogs(allLogs, period: period)
    }

    private var overviewStats: StrengthProgressCalculator.OverviewStats {
        let strengthPRs = prEntries.filter {
            StrengthProgressCalculator.isStrengthPRKind($0.kindRaw)
        }
        return StrengthProgressCalculator.overviewStats(
            logs: allLogs,
            strengthSessionDates: sessions.filter(\.containsStrengthWork).map(\.startTime),
            prDates: strengthPRs.map(\.date),
            period: period
        )
    }

    private var exerciseSummaries: [StrengthProgressCalculator.ExerciseSummary] {
        StrengthProgressCalculator.exerciseSummaries(logs: filteredLogs)
    }

    // MARK: - Body

    public var body: some View {
        // Crash-Fix: `exerciseSummaries`/`overviewStats` are computed properties
        // that re-walk every WorkoutSession's logs via SwiftData relationships
        // from scratch on every access (see allLogs above) - Swift never
        // memoizes a computed getter. Snapshotting `exerciseSummaries` exactly
        // once here, and `overviewStats` once at its single call site below,
        // collapses what was up to N+6 full re-walks per render (one per stat
        // cell, one per list row via the old per-row re-read of the summaries
        // count inside the ForEach) into exactly 2. Root-caused from two
        // 0x8BADF00D watchdog-timeout crashes (main thread stuck mid-SwiftUI-
        // render during backgrounding) whose stack matched this screen.
        let summaries = exerciseSummaries
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: loc("strength.progress.eyebrow"),
                title: loc("strength.progress.title"),
                onBack: { dismiss() }
            )

            if summaries.isEmpty {
                VStack(alignment: .leading, spacing: 20) {
                    periodPicker
                    DashboardEmptyState(
                        icon: "dumbbell.fill",
                        title: "strength.progress.emptyTitle",
                        description: "strength.progress.emptyDescription"
                    )
                    .deltiqCardStyle()
                }
                .deltiqScreen()
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    periodPicker
                    overviewSection(overviewStats)
                    exercisesSection(summaries)
                }
                .padding(.bottom, 32)
                .deltiqScreen()
            }
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        .deltiqSwipeBackEnabled()
        .navigationDestination(item: $selectedExercise) { summary in
            StrengthExerciseDetailView(summary: summary, logs: selectedExerciseLogs, weightUnit: weightUnit)
        }
    }

    // MARK: - Period picker

    private var periodPicker: some View {
        DeltiqPeriodPicker(
            items: StrengthProgressCalculator.Period.allCases,
            label: { p in
                switch p {
                case .fourWeeks:   return loc("strength.progress.period.4w")
                case .twelveWeeks: return loc("strength.progress.period.12w")
                case .oneYear:     return loc("strength.progress.period.1y")
                case .allTime:     return loc("strength.progress.period.all")
                }
            },
            selection: $period
        )
        // Matches ProgressHomeView: cancels the content VStack's own 16pt
        // horizontal padding so the picker renders edge-to-edge like the
        // rest of the app's period pickers, now that it scrolls with the
        // content instead of sitting fixed outside .deltiqScreen().
        .padding(.horizontal, -16)
    }

    // MARK: - Overview section

    private func overviewSection(_ stats: StrengthProgressCalculator.OverviewStats) -> some View {
        DeltiqSection(loc("strength.progress.section.overview").uppercased()) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                statCell(value: "\(stats.sessionCount)",
                         label: loc("strength.progress.overview.sessions"))
                statCell(value: "\(stats.workSetCount)",
                         label: loc("strength.progress.overview.sets"))
                statCell(value: formattedVolume(stats.volumeKg),
                         label: loc("strength.progress.overview.volume"))
                statCell(value: "\(stats.prCount)",
                         label: loc("strength.progress.overview.prs"))
            }
            .padding(16)
        }
    }

    private func statCell(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title2.weight(.bold))
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.systemGray6))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func formattedVolume(_ kg: Double) -> String {
        // Bodyweight-only sessions produce sets but zero external weight — show "—" not "0 kg".
        if kg == 0 { return "—" }
        let v = weightUnit == "lbs" ? kg * 2.20462 : kg
        return v >= 1000
            ? String(format: "%.1f k%@", v / 1000, weightUnit)
            : String(format: "%.0f %@", v, weightUnit)
    }

    // MARK: - Exercises section

    private func exercisesSection(_ summaries: [StrengthProgressCalculator.ExerciseSummary]) -> some View {
        DeltiqSection(loc("strength.progress.section.exercises").uppercased()) {
            ForEach(Array(summaries.enumerated()), id: \.element.id) { index, summary in
                Button {
                    // Crash-Fix: snapshot filteredLogs once at tap time instead of letting the
                    // destination closure recapture it — NavigationLink{}/navigationDestination
                    // closures are re-evaluated repeatedly while pushed, and filteredLogs re-walks
                    // every WorkoutSession's logs via SwiftData relationships each time.
                    selectedExerciseLogs = filteredLogs
                    selectedExercise = summary
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text(sessionCountLabel(summary.sessionCount))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let rm = summary.best1RMKg {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(formattedWeightKg(rm))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(loc("strength.progress.exercise.oneRMBadge"))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if index < summaries.count - 1 {
                    Divider().padding(.leading, 16)
                }
            }
        }
    }

    private func sessionCountLabel(_ count: Int) -> String {
        count == 1
            ? loc("strength.progress.exercise.sessions.one")
            : String(format: loc("strength.progress.exercise.sessions.other"), count)
    }

    private func formattedWeightKg(_ kg: Double) -> String {
        let v = weightUnit == "lbs" ? kg * 2.20462 : kg
        return String(format: "%.1f %@", v, weightUnit)
    }
}

// MARK: - Exercise Detail

/// Detailansicht einer Übung: 1RM-Trendchart + Bestleistungs-Tabelle.
/// Tippen auf einen Chart-Punkt blendet eine Callout-Zeile ein.
@available(iOS 17.0, macOS 14.0, *)
struct StrengthExerciseDetailView: View {

    @Environment(\.dismiss) private var dismiss
    let summary: StrengthProgressCalculator.ExerciseSummary
    let logs: [StrengthProgressCalculator.StrengthLog]
    let weightUnit: String

    @State private var selectedPoint: StrengthProgressCalculator.OneRMPoint?

    private var points: [StrengthProgressCalculator.OneRMPoint] {
        StrengthProgressCalculator.oneRMHistory(
            logs: logs, exerciseName: summary.name, templateID: summary.templateID)
    }

    private var bestSets: [StrengthProgressCalculator.SetDetail] {
        StrengthProgressCalculator.bestSets(
            logs: logs, exerciseName: summary.name, templateID: summary.templateID)
    }

    var body: some View {
        // Perf-Fix: `points`/`bestSets` (-> oneRMHistory/bestSets) were each
        // read 2-3x per render (isEmpty check, chartXAxisTickDates, the
        // Chart's own ForEach) - same redundant-recompute anti-pattern
        // already fixed in the 3 Progress list screens. This is the
        // navigationDestination pushed when tapping an exercise row, whose
        // closure is re-evaluated repeatedly while pushed (see the Crash-Fix
        // comment at the call site) - multiplying the redundancy further.
        // Suspected real cause behind the long-standing axis-tick Crash-Fix
        // hypothesis below, which fixed the label symptom but not the
        // underlying per-render cost.
        let onePoints = points
        let sets = bestSets
        let tickDates = Self.axisTickDates(from: onePoints.map(\.date))

        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: loc("strength.progress.eyebrow"),
                title: summary.name,
                onBack: { dismiss() }
            )

            VStack(alignment: .leading, spacing: 18) {
                if !onePoints.isEmpty {
                    oneRMSection(onePoints, tickDates: tickDates)
                }
                if !sets.isEmpty {
                    bestSetsSection(sets)
                }
            }
            .padding(.bottom, 32)
            .deltiqScreen()
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        .deltiqSwipeBackEnabled()
    }

    // MARK: - 1RM section

    /// Crash-Fix: `.automatic(desiredCount:)` lag in allen 3 .ips-Crashlogs
    /// (Watchdog-Timeout 0x8BADF00D, SIGKILL — kein Swift-Trap) beim
    /// Navigieren auf diese Detailansicht auf dem haengenden Call-Stack,
    /// tief in SwiftUIs Render-Pipeline (AttributeGraph/KeyPath-Metadata-
    /// Aufloesung). Feste, aus den bereits berechneten `points` abgeleitete
    /// Tick-Daten statt dynamischer `.automatic()`-Berechnung loesen das
    /// Label-Problem. Nachtrag: die Hypothese, dass dies AUCH den Crash
    /// behebt, war unvollstaendig - der Crash trat auf echten Geraeten
    /// weiterhin auf (Nutzer-Report "klicke ich auf einen Datensatz haengt
    /// die App"). Die eigentliche Ursache war der 2-3-fach redundante
    /// `points`/`bestSets`-Zugriff pro Render (siehe Kommentar in `body`
    /// oben), behoben durch Snapshot.
    static func axisTickDates(from allDates: [Date], desiredCount: Int = 4) -> [Date] {
        guard allDates.count > desiredCount else { return allDates }
        let stride = max(1, allDates.count / desiredCount)
        return Swift.stride(from: 0, to: allDates.count, by: stride).map { allDates[$0] }
    }

    private func oneRMSection(_ points: [StrengthProgressCalculator.OneRMPoint], tickDates: [Date]) -> some View {
        DeltiqSection(loc("strength.progress.chart.oneRM.title").uppercased()) {
            VStack(alignment: .leading, spacing: 8) {
                Chart {
                    ForEach(points) { point in
                        LineMark(
                            x: .value("Date", point.date),
                            y: .value("1RM", displayWeight(point.estimatedKg))
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(Color.accentColor)

                        PointMark(
                            x: .value("Date", point.date),
                            y: .value("1RM", displayWeight(point.estimatedKg))
                        )
                        .foregroundStyle(selectedPoint?.id == point.id ? Color.primary : Color.accentColor)
                        .symbolSize(selectedPoint?.id == point.id ? 100 : 36)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: tickDates) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits))
                    }
                }
                .chartYAxis {
                    AxisMarks { v in
                        AxisGridLine()
                        if let d = v.as(Double.self) {
                            AxisValueLabel("\(Int(d)) \(weightUnit)")
                        }
                    }
                }
                .frame(height: 200)
                .padding(.horizontal, 16)
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    if let frame = proxy.plotFrame {
                                        let x = val.location.x - geo[frame].origin.x
                                        if let date = proxy.value(atX: x, as: Date.self) {
                                            selectedPoint = closestPoint(to: date)
                                        }
                                    }
                                }
                                // No onEnded: callout stays visible until a new point is tapped.
                            )
                    }
                }

                if let sel = selectedPoint {
                    selectedCallout(sel)
                        .transition(.opacity)
                }

                Text(loc("strength.progress.chart.oneRM.disclaimer"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
        }
    }

    private func selectedCallout(_ point: StrengthProgressCalculator.OneRMPoint) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(point.date, format: .dateTime.day().month().year())
                    .font(.caption.weight(.medium))
                Text(setLabel(weightKg: point.weightKg, reps: point.reps, isTimeBased: false))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if point.rpe > 0 {
                pill("RPE \(String(format: "%.0f", point.rpe))")
            }
            if point.rir >= 0 {
                pill("\(String(format: "%.0f", Double(point.rir))) RIR")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.systemGray6))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 16)
    }

    // MARK: - Best sets section

    private func bestSetsSection(_ bestSets: [StrengthProgressCalculator.SetDetail]) -> some View {
        DeltiqSection(loc("strength.progress.section.bestSets").uppercased()) {
            ForEach(Array(bestSets.enumerated()), id: \.element.id) { index, set in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(set.sessionDate, format: .dateTime.day().month(.abbreviated).year())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(setLabel(weightKg: set.weightKg, reps: set.reps, isTimeBased: set.isTimeBased))
                            .font(.subheadline.weight(.medium))
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        if set.rpe > 0 { pill("RPE \(String(format: "%.0f", set.rpe))") }
                        if set.rir >= 0 { pill("\(String(format: "%.0f", Double(set.rir))) RIR") }
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 16)

                if index < bestSets.count - 1 {
                    Divider().padding(.leading, 16)
                }
            }
        }
    }

    // MARK: - Helpers

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color(.systemGray5))
            .clipShape(Capsule())
    }

    private func setLabel(weightKg: Double, reps: Int, isTimeBased: Bool) -> String {
        if isTimeBased { return "\(reps) \(loc("unit.seconds.short"))" }
        if weightKg > 0 { return "\(displayWeightStr(weightKg)) × \(reps)" }
        return "\(reps) \(loc("unit.reps.short"))"
    }

    private func displayWeight(_ kg: Double) -> Double {
        weightUnit == "lbs" ? kg * 2.20462 : kg
    }

    private func displayWeightStr(_ kg: Double) -> String {
        String(format: "%.1f %@", displayWeight(kg), weightUnit)
    }

    private func closestPoint(to date: Date) -> StrengthProgressCalculator.OneRMPoint? {
        points.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) })
    }
}

#endif
