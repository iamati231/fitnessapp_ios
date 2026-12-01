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

/// DEL-Progress-02C: Trainingsvolumen & Muskelgruppen-Fortschritt.
///
/// Zeigt wöchentliche Arbeitssätze (gesamt + je Muskelgruppe) gefiltert nach
/// Periode (4W/12W/1J/Gesamt). Berechnungslogik in
/// `DeltiqCore.MuscleGroupProgressCalculator`.
@available(iOS 17.0, macOS 14.0, *)
public struct MuscleVolumeProgressView: View {

    @Environment(\.dismiss) private var dismiss

    @Query(filter: #Predicate<WorkoutSession> { $0.isCompleted == true && $0.isRestDay == false },
           sort: \WorkoutSession.startTime, order: .forward)
    private var sessions: [WorkoutSession]
    @Query private var templates: [ExerciseTemplate]

    @State private var period: MuscleGroupProgressCalculator.Period = .twelveWeeks
    @State private var selectedMuscle: MuscleGroup? = nil
    @State private var selectedMuscleSets: [MuscleGroupProgressCalculator.MuscleLoggedSet] = []
    // Optional, not []: tells the body below apart "not loaded yet" from
    // "loaded, genuinely empty" - without this, every fresh navigation here
    // flashes the full "log a workout to see progress" empty state for
    // EVERY user (even ones with years of history) during the one frame
    // before .task first populates the cache.
    @State private var cachedSets: [MuscleGroupProgressCalculator.MuscleLoggedSet]? = nil

    public init() {}

    // MARK: - Projections

    // Hang-Fix: `allSets` used to be a computed property re-walking every
    // WorkoutSession's logs via SwiftData relationships on every access - the
    // body-local `let sets = allSets` below only snapshotted it once PER
    // RENDER, it never stopped the walk from repeating once per render. Since
    // @Query keeps this view subscribed even while MuscleGroupDetailView sits
    // pushed on top, ANY WorkoutSession/ExerciseLog save anywhere in the app
    // (not just ones relevant to this screen) re-triggers body and re-pays the
    // full walk - this, not a runaway render loop, is what the two prior
    // "Crash-Fix" attempts (which only reduced per-render redundancy) never
    // addressed. Caching into @State, refreshed only via .task/.onChange(of:)
    // below, decouples the walk's cost from render/tap frequency entirely.
    private func refreshCachedSets() {
        cachedSets = MuscleSetExtractor.extract(from: sessions, templates: templates)
    }

    // MARK: - Body

    public var body: some View {
        let sets = cachedSets ?? []
        let stats = MuscleGroupProgressCalculator.overviewStats(sets: sets, period: period)
        let hasStrengthLogs = stats.totalWorkingSets > 0
        let hasMuscleData = stats.totalWorkingSets - stats.unassignedSetCount > 0

        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: loc("strength.progress.eyebrow"),
                title: loc("muscle.progress.title"),
                onBack: { dismiss() }
            )

            if cachedSets == nil {
                // Not loaded yet (first frame before .task runs) - show just
                // the picker, not the "no data" empty state below.
                VStack(alignment: .leading, spacing: 20) {
                    periodPicker
                }
                .deltiqScreen()
            } else if !hasStrengthLogs {
                VStack(alignment: .leading, spacing: 20) {
                    periodPicker
                    DashboardEmptyState(
                        icon: "figure.strengthtraining.traditional",
                        title: "muscle.progress.emptyTitle",
                        description: "muscle.progress.emptyDescription"
                    )
                    .deltiqCardStyle()
                }
                .deltiqScreen()
            } else if !hasMuscleData {
                VStack(alignment: .leading, spacing: 20) {
                    periodPicker
                    overviewSection(stats)
                    DashboardEmptyState(
                        icon: "questionmark.circle",
                        title: "muscle.progress.emptyMuscleTitle",
                        description: "muscle.progress.emptyMuscleDescription"
                    )
                    .deltiqCardStyle()
                }
                .padding(.bottom, 32)
                .deltiqScreen()
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    periodPicker
                    overviewSection(stats)
                    chartSection(MuscleGroupProgressCalculator.weeklyPoints(sets: sets, period: period))
                    muscleListSection(MuscleGroupProgressCalculator.muscleRanking(sets: sets, period: period))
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
        .navigationDestination(item: $selectedMuscle) { muscle in
            MuscleGroupDetailView(muscle: muscle, allSets: selectedMuscleSets, initialPeriod: period)
        }
        .task { refreshCachedSets() }
        .onChange(of: sessions) { refreshCachedSets() }
        .onChange(of: templates) { refreshCachedSets() }
    }

    // MARK: - Period picker

    private var periodPicker: some View {
        DeltiqPeriodPicker(
            items: MuscleGroupProgressCalculator.Period.allCases,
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

    // MARK: - Overview

    private func overviewSection(_ stats: MuscleGroupProgressCalculator.OverviewStats) -> some View {
        DeltiqSection(loc("muscle.progress.section.overview").uppercased()) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                statCell(value: "\(stats.totalWorkingSets)",
                         label: loc("muscle.progress.overview.totalSets"))
                if let top = stats.mostTrainedMuscle {
                    statCell(value: String(localized: top.localizedName),
                             label: loc("muscle.progress.overview.topMuscle"))
                }
                if stats.busiestWeekSets > 0 {
                    statCell(value: "\(stats.busiestWeekSets)",
                             label: loc("muscle.progress.overview.busiestWeek"))
                }
                statCell(value: "\(stats.sessionCount)",
                         label: loc("strength.progress.overview.sessions"))
                if stats.unassignedSetCount > 0 {
                    statCell(value: "\(stats.unassignedSetCount)",
                             label: loc("muscle.progress.overview.unassignedSets"))
                }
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

    // MARK: - Chart

    private func chartSection(_ points: [MuscleGroupProgressCalculator.WeeklyMusclePoint]) -> some View {
        DeltiqSection(loc("muscle.progress.chart.title").uppercased()) {
            Chart {
                ForEach(points) { point in
                    BarMark(
                        x: .value("Week", point.weekStart, unit: .weekOfYear),
                        y: .value("Sets", point.totalSets)
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.8))
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits))
                }
            }
            .chartYAxis {
                AxisMarks { v in
                    AxisGridLine()
                    if let n = v.as(Int.self) {
                        AxisValueLabel("\(n)")
                    }
                }
            }
            .frame(height: 180)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityLabel(loc("muscle.progress.chart.title"))
        }
    }

    // MARK: - Muscle list

    private func muscleListSection(_ ranking: [(muscle: MuscleGroup, totalSets: Int)]) -> some View {
        DeltiqSection(loc("muscle.progress.section.muscles").uppercased()) {
            ForEach(Array(ranking.enumerated()), id: \.element.muscle) { index, entry in
                DeltiqRow(
                    label: String(localized: entry.muscle.localizedName),
                    value: String.localizedStringWithFormat(
                        NSLocalizedString("muscle.progress.sets.label",
                                          bundle: .module, comment: ""),
                        entry.totalSets),
                    showsChevron: true,
                    showsDivider: index < ranking.count - 1,
                    action: {
                        selectedMuscleSets = cachedSets ?? []
                        selectedMuscle = entry.muscle
                    }
                )
                .accessibilityLabel("\(String(localized: entry.muscle.localizedName)), \(entry.totalSets) sets")
            }
        }
    }

}


#endif
