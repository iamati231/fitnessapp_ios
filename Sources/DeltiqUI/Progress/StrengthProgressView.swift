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

/// "Dez. '26" statt "Dez. 26" - ohne Apostroph liest sich die Jahreszahl
/// wie ein Tag (deutsche Konvention ist "26. Dez."), besonders bei den
/// Perioden 1J/Gesamt, die echt mehrjaehrige Daten zeigen koennen.
@available(iOS 17.0, macOS 14.0, *)
private func monthYearAxisLabel(_ date: Date) -> Text {
    Text(date, format: .dateTime.month(.abbreviated)) + Text(" '") + Text(date, format: .dateTime.year(.twoDigits))
}

/// One atomic navigation payload for `StrengthExerciseDetailView` - bundles
/// the tapped exercise with the exact logs snapshot it was built from (see
/// the Root-Cause-Fix / Review-Fund comment on `exercisesSection` below).
private struct SelectedExerciseDetail: Hashable {
    let summary: StrengthProgressCalculator.ExerciseSummary
    let logs: [StrengthProgressCalculator.StrengthLog]

    #if DEBUG
    // P0 instrumentation: measure how expensive hash/== is on a large logs array.
    // In Release the synthesized implementations are used (zero overhead).
    func hash(into hasher: inout Hasher) {
        let t = DispatchTime.now().uptimeNanoseconds
        hasher.combine(summary)
        hasher.combine(logs)
        StrengthProgressDiagnostics.recordHashCost(
            ns: DispatchTime.now().uptimeNanoseconds &- t,
            logCount: logs.count
        )
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        let t = DispatchTime.now().uptimeNanoseconds
        let result = lhs.summary == rhs.summary && lhs.logs == rhs.logs
        StrengthProgressDiagnostics.recordEqualCost(
            ns: DispatchTime.now().uptimeNanoseconds &- t,
            logCount: lhs.logs.count
        )
        return result
    }
    #endif
}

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
    @State private var selectedExerciseDetail: SelectedExerciseDetail?
    #if DEBUG
    @State private var _refreshCount = 0
    @State private var _currentNavID: UInt64 = 0
    @State private var _showDiagExport = false
    // loadFromDisk must only run once per process, not on every view appearance.
    @MainActor private static var _diskLoadedOnce = false
    #endif
    // Optional, not []: tells the body below apart "not loaded yet" from
    // "loaded, genuinely empty" - without this, every fresh navigation here
    // flashes the full "log a workout to see progress" empty state for
    // EVERY user (even ones with years of history) during the one frame
    // before .task first populates the cache.
    @State private var cachedLogs: [StrengthProgressCalculator.StrengthLog]? = nil
    @State private var cachedStrengthSessionDates: [Date] = []
    // Hang-Fix: PR dates cached alongside logs/strengthDates to eliminate direct
    // PersonalRecordEntry model-property access (kindRaw, date) from the view body
    // render path. Each prEntries.filter { $0.kindRaw } call in body triggered
    // ObservationRegistrar.access on EVERY PR entry, registering N per-object
    // observation keypaths. Any write anywhere in the app firing those N subscriptions
    // cascaded body re-renders → AttributeGraph retained each render's filteredLogs/
    // summaries arrays → ~7 MB/sec memory growth → Watchdog 0x8BADF00D on backgrounding.
    @State private var cachedStrengthPRDates: [Date] = []
    // Tracks the in-flight refresh so a new one can cancel it - without
    // this, two overlapping refreshes (e.g. two saves close together) could
    // let an OLDER, slower one (walking more chunks, more yields) finish
    // AFTER a newer, faster one and silently overwrite fresh data with
    // stale data. Review-caught (2026-12-01) before this shipped.
    @State private var refreshTask: Task<Void, Never>?

    public init() {}

    // MARK: - Projections

    private var weightUnit: String { weightUnitRaw == "lbs" ? "lbs" : "kg" }

    // Hang-Fix: `allLogs`/`containsStrengthWork` used to be computed properties
    // re-walking every WorkoutSession's `logs` relationship on every access -
    // the body-local `let summaries = exerciseSummaries` below only
    // snapshotted the RESULT once per render, it never stopped the walk
    // itself from repeating (this function alone was independently
    // re-invoked up to 3x per render: once via exerciseSummaries, once more
    // inline inside overviewStats, plus the containsStrengthWork pass).
    // Since @Query keeps this view subscribed even while
    // StrengthExerciseDetailView sits pushed on top, ANY WorkoutSession/
    // ExerciseLog save anywhere in the app re-triggers body and re-pays every
    // one of those walks. Caching into @State, refreshed only via
    // .task/.onChange(of:) below, decouples the walk's cost from render/tap
    // frequency entirely - same root cause as MuscleVolumeProgressView.
    //
    // Hang-Fix cont'd: caching alone reduces how OFTEN the walk runs, not how
    // LONG a single run takes - for a long-history user, one walk triggered
    // by a genuine new session save could still block the main actor (where
    // this must stay - SwiftData models aren't Sendable) long enough to trip
    // the watchdog if it happens to coincide with the app backgrounding
    // (confirmed on-device: build 50, which already includes the cache-only
    // fix above, still crashed - "process-exit ... Failed to terminate
    // gracefully after 5.0s"). Chunking the walk and yielding between chunks
    // keeps every individual slice of main-actor work short, so the run loop
    // regularly gets a chance to service a pending suspend/terminate request
    // instead of being blocked for the walk's entire duration.
    private func scheduleRefresh() {
        #if DEBUG
        _refreshCount += 1
        StrengthProgressDiagnostics.recordScheduleRefresh(sessionCount: sessions.count)
        #endif
        refreshTask?.cancel()
        refreshTask = Task { await refreshCache() }
    }

    // @MainActor: the accumulate closure accesses WorkoutSession.logs and
    // ExerciseLog properties which are @Model objects bound to the main actor.
    // Task.yield() between chunks suspends and resumes on the main actor,
    // giving the run loop time to service pending events (Watchdog backgrounding)
    // without moving the walk to a background executor where model access races.
    @MainActor
    private func refreshCache() async {
        #if DEBUG
        let refreshStart = DispatchTime.now().uptimeNanoseconds
        let sigState = StrengthProgressDiagnostics.signposter.beginInterval("refreshCache")
        defer { StrengthProgressDiagnostics.signposter.endInterval("refreshCache", sigState) }
        #endif
        // Snapshot the @Query arrays once up front - before any await.
        // @Query vends a whole new array on every refire, so re-reading live
        // after an `await Task.yield()` below could walk a mix of pre- and
        // post-change data (or even miss/duplicate entries) if the @Query
        // refires again while this walk is still in flight.
        // Also snapshots prEntries here to compute cachedStrengthPRDates without
        // accessing PersonalRecordEntry model properties from the view body.
        let sessions = self.sessions
        let prEntries = self.prEntries
        let result = await ChunkedWalk.run(
            sessions,
            into: (logs: [StrengthProgressCalculator.StrengthLog](), strengthDates: [Date]())
        ) { acc, chunk in
            acc.logs += chunk.flatMap { session in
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
            acc.strengthDates += chunk.filter(\.containsStrengthWork).map(\.startTime)
        }
        guard let result else { return }
        cachedLogs = result.logs
        cachedStrengthSessionDates = result.strengthDates
        cachedStrengthPRDates = prEntries
            .filter { StrengthProgressCalculator.isStrengthPRKind($0.kindRaw) }
            .map(\.date)
        #if DEBUG
        let durationMs = Int((DispatchTime.now().uptimeNanoseconds &- refreshStart) / 1_000_000)
        StrengthProgressDiagnostics.recordRefreshDone(logCount: result.logs.count, durationMs: durationMs)
        #endif
    }

    // Logs filtered to the selected period — feeds the exercise list and detail view.
    // Uses the same lower+upper-bound period check as StrengthProgressCalculator.overviewStats
    private var filteredLogs: [StrengthProgressCalculator.StrengthLog] {
        StrengthProgressCalculator.filteredLogs(cachedLogs ?? [], period: period)
    }

    private func overviewStats(filteredLogs logs: [StrengthProgressCalculator.StrengthLog]) -> StrengthProgressCalculator.OverviewStats {
        StrengthProgressCalculator.overviewStats(
            filteredLogs: logs,
            strengthSessionDates: cachedStrengthSessionDates,
            prDates: cachedStrengthPRDates,
            period: period
        )
    }

    // MARK: - Body

    public var body: some View {
        #if DEBUG
        let _t0 = DispatchTime.now().uptimeNanoseconds
        #endif
        let filteredLogs = self.filteredLogs
        #if DEBUG
        // let _ is valid in @ViewBuilder — executes side effects without
        // producing a View expression that the builder would try to combine.
        let _ = { [filteredLogs] in
            let ms = Double(DispatchTime.now().uptimeNanoseconds &- _t0) / 1_000_000
            StrengthProgressDiagnostics.recordSlowMainActor(label: "filteredLogs", durationMs: ms)
            StrengthProgressDiagnostics.recordFilteredLogs(count: filteredLogs.count, navID: _currentNavID)
        }()
        #endif
        let summaries = StrengthProgressCalculator.exerciseSummaries(logs: filteredLogs)
        #if DEBUG
        let _ = {
            let ms = Double(DispatchTime.now().uptimeNanoseconds &- _t0) / 1_000_000
            StrengthProgressDiagnostics.recordSlowMainActor(label: "exerciseSummaries", durationMs: ms)
        }()
        #endif
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: loc("strength.progress.eyebrow"),
                title: loc("strength.progress.title"),
                onBack: { dismiss() }
            )

            if cachedLogs == nil {
                // Not loaded yet (first frame before .task runs) - show just
                // the picker, not the "no data" empty state below.
                VStack(alignment: .leading, spacing: 20) {
                    periodPicker
                }
                .deltiqScreen()
            } else if summaries.isEmpty {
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
                    overviewSection(overviewStats(filteredLogs: filteredLogs))
                    exercisesSection(summaries, filteredLogs: filteredLogs)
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
        .navigationDestination(item: $selectedExerciseDetail) { detail in
            StrengthExerciseDetailView(summary: detail.summary, logs: detail.logs, weightUnit: weightUnit)
        }
        .task {
            #if DEBUG
            if !Self._diskLoadedOnce {
                Self._diskLoadedOnce = true
                StrengthProgressDiagnostics.loadFromDisk()
            }
            #endif
            scheduleRefresh()
        }
        .onChange(of: sessions) { scheduleRefresh() }
        .onChange(of: prEntries) { scheduleRefresh() }
        .onDisappear {
            refreshTask?.cancel()
            #if DEBUG
            StrengthProgressDiagnostics.triggerExport()
            #endif
        }
        #if DEBUG
        // Triple-tap anywhere on the view triggers the diagnostics export sheet.
        // Flushes to disk first so the shared file is complete.
        .onTapGesture(count: 3) {
            StrengthProgressDiagnostics.triggerExport()
            _showDiagExport = true
        }
        .sheet(isPresented: $_showDiagExport) {
            if let url = StrengthProgressDiagnostics.diagnosticsFileURL {
                ShareLink(item: url, subject: Text("Strength P0 Diagnostics")) {
                    Label("Diagnostik exportieren", systemImage: "square.and.arrow.up")
                        .padding()
                }
            }
        }
        #endif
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
        .background(Color.Deltiq.fill)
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

    // Root-Cause-Fix (2026-12-03, attempt 13): `summary` and the logs handed
    // to the detail view must come from the exact same `filteredLogs`
    // snapshot. The previous code built `summaries` from one snapshot but
    // read `self.filteredLogs` (a computed property over the live @State
    // `cachedLogs`) again inside the tap closure - if ANY ExerciseLog/
    // WorkoutSession/PersonalRecordEntry anywhere in the app changed between
    // this row's render and the tap (e.g. one of RootView's cold-launch
    // backfills - @Query has no per-row granularity, so any save anywhere
    // retriggers `scheduleRefresh()`), `cachedLogs` could repartition between
    // the two reads. Since `exerciseKey` groups by templateID, and two
    // distinct `ExerciseTemplate`s can legitimately share a display name
    // (confirmed live: two separate "Back Squat" entries with different
    // templateIDs), a `summary.templateID` captured from the OLDER snapshot
    // can match zero logs in the NEWER one even though the exercise has real
    // data - `oneRMHistory`/`bestSets` then return empty and the detail view
    // renders header-only forever (attempt 11/12's `@MainActor` fix didn't
    // address this - it was never a hang, see progress_tab_watchdog_crash_saga
    // memory). Passing the same `filteredLogs` snapshot straight through
    // (instead of re-reading it) makes `summary` and its logs atomic by
    // construction, regardless of what triggers a `cachedLogs` refresh.
    //
    // Review-Fund: `summary` and `logs` used to live in two
    // separately-set @State vars (`selectedExercise`/`selectedExerciseLogs`),
    // written by two sequential statements in this same button action. In
    // practice that's atomic (SwiftUI doesn't re-render between two
    // synchronous statements in one action), but bundling both into one
    // Hashable `SelectedExerciseDetail` payload makes that atomicity
    // structural instead of incidental - there is no longer any window,
    // however theoretical, in which the pushed destination could observe one
    // without the other.
    private func exercisesSection(
        _ summaries: [StrengthProgressCalculator.ExerciseSummary],
        filteredLogs: [StrengthProgressCalculator.StrengthLog]
    ) -> some View {
        DeltiqSection(loc("strength.progress.section.exercises").uppercased()) {
            ForEach(Array(summaries.enumerated()), id: \.element.id) { index, summary in
                Button {
                    #if DEBUG
                    _currentNavID = StrengthProgressDiagnostics.nextNavID()
                    StrengthProgressDiagnostics.recordNavPush(navID: _currentNavID, logCount: filteredLogs.count)
                    #endif
                    selectedExerciseDetail = SelectedExerciseDetail(summary: summary, logs: filteredLogs)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Exercise.resolvedDisplayName(forStoredName: summary.name))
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
    #if DEBUG
    @State private var _navID: UInt64 = 0
    // nonisolated(unsafe) static: render count must NOT be @State — mutating
    // @State inside body schedules another render, creating the very loop we
    // are trying to diagnose. Static means shared across reconstructions
    // (which happen many times per push); navID correlation still isolates runs.
    nonisolated(unsafe) private static var _debugRenderCount: Int = 0
    @State private var _gestureCount = 0
    #endif

    // Root-Cause-Fix (2026-12-03, attempt 15): `points`/`bestSets` used to be
    // `@State`, populated by a `.task { await recompute() }`. That was
    // unneeded machinery - `oneRMHistory`/`bestSets` are pure, synchronous,
    // SwiftData-free array math with no `await` inside; there was never any
    // real asynchronous work to defer. Live diagnostic instrumentation (see
    // progress_tab_watchdog_crash_saga memory) showed that on the cold-
    // launch's first ever push, SwiftUI constructs this destination view
    // many times over in quick succession (observed: 8x from one tap) while
    // the push transition settles - each construction gets a fresh `@State`,
    // and whichever instance ends up actually visible may be one whose
    // `.task` never got a chance to run/complete before the NEXT
    // reconstruction replaced it, leaving `points`/`bestSets` stuck at their
    // `[]` default forever (nothing re-triggers `.task` afterward). Plain
    // computed properties sidestep the entire class of bug: every one of
    // those 8 reconstructions computes the correct, non-empty result
    // synchronously on its very first render, so which one "wins" no longer
    // matters. Attempts 11-14 (removing the background-task hop, @MainActor,
    // cancelling the isCancelled guard, snapshot-consistency fix) were each
    // real, verified improvements but none addressed this - the
    // `@State`+`.task` pattern itself was the root cause.
    private var points: [StrengthProgressCalculator.OneRMPoint] {
        StrengthProgressCalculator.oneRMHistory(logs: logs, exerciseName: summary.name, templateID: summary.templateID)
    }
    private var bestSets: [StrengthProgressCalculator.SetDetail] {
        StrengthProgressCalculator.bestSets(logs: logs, exerciseName: summary.name, templateID: summary.templateID)
    }

    var body: some View {
        #if DEBUG
        // let _ = closure() is valid in @ViewBuilder: a let binding,
        // not a bare expression, so the builder never sees a () View.
        // Using static counter — see declaration comment above.
        let _ = { Self._debugRenderCount &+= 1 }()
        let _navIDSnapshot = _navID
        let _ = StrengthProgressDiagnostics.recordBodyRender(
            viewName: "StrengthExerciseDetailView",
            navID: _navIDSnapshot,
            renderCount: Self._debugRenderCount
        )
        #endif
        // Review-Fund: snapshot each computed property exactly once
        // per render - reading `points`/`bestSets` independently for the
        // isEmpty checks, the tick-date derivation and the section arguments
        // re-ran `oneRMHistory`/`bestSets` 2-3x each. Matches the snapshot-
        // once-per-render convention already used by every other Progress
        // screen (e.g. StrengthProgressView.body's `let filteredLogs = ...`).
        #if DEBUG
        let _t0detail = DispatchTime.now().uptimeNanoseconds
        let _sigPoints = StrengthProgressDiagnostics.signposter.beginInterval("pointsCompute")
        #endif
        let points = self.points
        #if DEBUG
        let _ = StrengthProgressDiagnostics.signposter.endInterval("pointsCompute", _sigPoints)
        let _pointsMs = Double(DispatchTime.now().uptimeNanoseconds &- _t0detail) / 1_000_000
        let _ = StrengthProgressDiagnostics.recordCompute(
            label: "points", navID: _navIDSnapshot, durationMs: _pointsMs, resultCount: points.count
        )
        let _t1detail = DispatchTime.now().uptimeNanoseconds
        let _sigBestSets = StrengthProgressDiagnostics.signposter.beginInterval("bestSetsCompute")
        #endif
        let bestSets = self.bestSets
        #if DEBUG
        let _ = StrengthProgressDiagnostics.signposter.endInterval("bestSetsCompute", _sigBestSets)
        let _bestSetsMs = Double(DispatchTime.now().uptimeNanoseconds &- _t1detail) / 1_000_000
        let _ = StrengthProgressDiagnostics.recordCompute(
            label: "bestSets", navID: _navIDSnapshot, durationMs: _bestSetsMs, resultCount: bestSets.count
        )
        #endif
        let tickDates = Self.axisTickDates(from: points.map(\.date))
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: loc("strength.progress.eyebrow"),
                title: Exercise.resolvedDisplayName(forStoredName: summary.name),
                onBack: { dismiss() }
            )

            VStack(alignment: .leading, spacing: 18) {
                if !points.isEmpty {
                    oneRMSection(points, tickDates: tickDates)
                }
                if !bestSets.isEmpty {
                    bestSetsSection(bestSets)
                }
                // Review-Fund: without this, an exercise with
                // neither 1RM points nor best sets for the selected period
                // (e.g. only cardio/placeholder sets logged under this
                // template) rendered a permanently blank body - header only,
                // no explanation. Bodyweight/time-based exercises are
                // unaffected: they still populate `bestSets` even when
                // `points` is empty (no 1RM for those), so only the genuine
                // both-empty case falls through to here.
                if points.isEmpty && bestSets.isEmpty {
                    DashboardEmptyState(
                        icon: "chart.line.uptrend.xyaxis",
                        title: "strength.progress.detail.emptyTitle",
                        description: "strength.progress.detail.emptyDescription"
                    )
                    .deltiqCardStyle()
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
        #if DEBUG
        .onAppear {
            _navID = StrengthProgressDiagnostics.nextNavID()
            StrengthProgressDiagnostics.recordNavPush(navID: _navID, logCount: logs.count)
        }
        .onDisappear {
            StrengthProgressDiagnostics.recordNavPop(navID: _navID)
            StrengthProgressDiagnostics.triggerExport()
        }
        #endif
    }

    // MARK: - 1RM section

    /// Label-Fix: `.automatic(desiredCount:)` liess auf einer kurzen Domain
    /// mehrere identische Monat/Jahr-Labels rendern. Feste, aus den bereits
    /// berechneten `points` abgeleitete Tick-Daten statt dynamischer
    /// `.automatic()`-Berechnung beheben das.
    static func axisTickDates(from allDates: [Date], desiredCount: Int = 4) -> [Date] {
        guard allDates.count > desiredCount, let first = allDates.first, let last = allDates.last else { return allDates }
        // Bug-Report: Sampling nach Array-Index (jedes n-te Element) nahm
        // gleichverteilte Zeitabstaende an - bei echten Trainingslogs (Cluster
        // von Sessions, dann wochenlange Luecken) landeten so fast alle Ticks
        // im dichten Cluster, kaum einer in der Luecke (ueberlappende Labels
        // am Anfang, fast leere Achse am Ende). Gleichmaessig ueber die
        // tatsaechliche Zeitspanne verteilen statt ueber den Index.
        let span = last.timeIntervalSince(first)
        return (0..<desiredCount).map { first.addingTimeInterval(span * Double($0) / Double(desiredCount - 1)) }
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
                        .foregroundStyle(Color.deltiqOrange)

                        PointMark(
                            x: .value("Date", point.date),
                            y: .value("1RM", displayWeight(point.estimatedKg))
                        )
                        .foregroundStyle(selectedPoint?.id == point.id ? Color.primary : Color.deltiqOrange)
                        .symbolSize(selectedPoint?.id == point.id ? 100 : 36)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: tickDates) { value in
                        AxisGridLine()
                        if let d = value.as(Date.self) {
                            AxisValueLabel { monthYearAxisLabel(d) }
                        }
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
                                    #if DEBUG
                                    _gestureCount += 1
                                    StrengthProgressDiagnostics.recordGesture(navID: _navID, gestureCount: _gestureCount)
                                    #endif
                                    if let frame = proxy.plotFrame {
                                        let x = val.location.x - geo[frame].origin.x
                                        if let date = proxy.value(atX: x, as: Date.self) {
                                            // Review-Fund: reuse the `points` snapshot
                                            // already passed into this section, instead of reading
                                            // the `points` computed property again on every drag
                                            // update - a fast-moving drag could otherwise re-run
                                            // oneRMHistory dozens of times per gesture.
                                            selectedPoint = closestPoint(to: date, in: points)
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
        .background(Color.Deltiq.fill)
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
            .background(Color.Deltiq.fill)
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

    private func closestPoint(to date: Date, in points: [StrengthProgressCalculator.OneRMPoint]) -> StrengthProgressCalculator.OneRMPoint? {
        points.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) })
    }
}

#endif
