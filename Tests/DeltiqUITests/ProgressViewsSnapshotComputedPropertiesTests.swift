import XCTest

/// Crash-Fund: zwei 0x8BADF00D-Watchdog-Crashes (Hauptthread haengt mitten in
/// einem SwiftUI-Render-Pass fest, wenn der Hintergrund-Uebergang 5s
/// ueberschreitet) kamen beide aus StrengthProgressView/CardioProgressView/
/// MuscleVolumeProgressView. Ursache: `allLogs`/`allSets`/`allActivities` und
/// die darauf aufbauenden `overviewStats`/`weeklyPoints`/`muscleRanking`/
/// `exerciseSummaries` waren simple computed `var`s, die SwiftData-Relationships
/// (`session.logs`/`session.workingSetLogs`) komplett neu durchlaufen - bei
/// JEDEM Zugriff, nicht gecacht. Da jede Section ihre Property mehrfach las
/// (einmal pro Stat-Zelle im LazyVGrid, einmal pro has*-Gate-Check), kostete
/// EIN Render bis zu ~12 volle Re-Walks der kompletten Trainingshistorie.
/// StrengthProgressView.exercisesSection verschaerfte das zusaetzlich: die
/// ForEach-Zeile las `exerciseSummaries.count` noch einmal INNERHALB der
/// eigenen Closure, macht N+2 Re-Walks fuer N Uebungen.
/// Fix: alle drei Screens snapshotten ihre teure Collection jetzt genau
/// einmal pro Render (als lokales `let`) und reichen das Ergebnis als
/// Parameter an ihre Sections durch - statt die computed Property pro Section
/// erneut zu lesen. Liest den Produktionscode direkt von Disk (wie
/// ProgressPeriodPickerContentSpacingTests), kein SwiftUI-Import noetig.
final class ProgressViewsSnapshotComputedPropertiesTests: XCTestCase {

    private func sourceFile(_ relativePath: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent(relativePath)
    }

    private func contents(_ relativePath: String) throws -> String {
        try String(contentsOf: sourceFile(relativePath), encoding: .utf8)
    }

    // MARK: - StrengthProgressView

    func testStrengthProgressViewDoesNotRereadExerciseSummariesCountPerRow() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertFalse(
            contents.contains("exerciseSummaries.count"),
            "exercisesSection must use its local `summaries` parameter's .count, not re-read the "
                + "computed `exerciseSummaries` property inside the ForEach row closure (that "
                + "re-walks every WorkoutSession's logs once per row)."
        )
    }

    func testStrengthProgressViewSectionsTakeSnapshottedParameters() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(contents.contains("private func overviewSection(_ stats:"),
                      "overviewSection must take a snapshotted `stats` parameter, not read the "
                          + "computed `overviewStats` property once per stat cell.")
        // Review-Fund (PR #299): exercisesSection gained a second
        // (`filteredLogs:`) parameter and wrapped onto multiple lines, so the
        // single-line substring this used to check for no longer matches -
        // stale since before this PR's own first commit.
        XCTAssertTrue(contents.contains("private func exercisesSection(\n"),
                      "exercisesSection must take a snapshotted `summaries` parameter.")
    }

    /// Audit-Fund (2026-12-02): `overviewStats` and `exerciseSummaries` were
    /// standalone computed properties that each independently re-filtered
    /// `cachedLogs` by period via `filteredLogs` - 2 full passes per render,
    /// same bug class the sibling tests above already guard against for
    /// Cardio/MuscleVolume. Fixed the same way: filter once in body, pass the
    /// result down.
    func testStrengthProgressViewHasNoRedundantComputedProperties() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertFalse(contents.contains("private var overviewStats"),
                       "overviewStats must not be a standalone computed property read repeatedly "
                           + "per render - it must be derived once in body and threaded down.")
        XCTAssertFalse(contents.contains("private var exerciseSummaries"),
                       "exerciseSummaries must not be a standalone computed property - it re-reads "
                           + "filteredLogs independently of overviewStats.")
    }

    /// Localization-Fund: `ExerciseSummary.name`/`SelectedExerciseDetail.summary.name`
    /// is the raw, persisted (German) library/snapshot name used as the
    /// `oneRMHistory`/`bestSets` lookup key - it must stay raw there. But the
    /// exercise row label and the detail header title are pure display, so
    /// they must resolve through `Exercise.resolvedDisplayName(forStoredName:)`
    /// (the same helper Dashboard/History/WorkoutSummary already use) instead
    /// of rendering the raw name directly - otherwise exercises show in
    /// German even when the app's own UI chrome is in another language.
    func testStrengthProgressViewResolvesExerciseDisplayNames() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(
            contents.contains("Text(Exercise.resolvedDisplayName(forStoredName: summary.name))"),
            "the exercise row label must resolve summary.name through Exercise.resolvedDisplayName."
        )
        XCTAssertTrue(
            contents.contains("title: Exercise.resolvedDisplayName(forStoredName: summary.name),"),
            "the detail header title must resolve summary.name through Exercise.resolvedDisplayName."
        )
        // The calculator lookup key must stay the raw, persisted name - it is
        // matched against StrengthLog.exerciseNameSnapshot, which is never
        // localized.
        XCTAssertTrue(contents.contains("exerciseName: summary.name, templateID: summary.templateID"))
    }

    // MARK: - CardioProgressView

    func testCardioProgressViewHasNoRedundantComputedProperties() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/CardioProgressView.swift")
        XCTAssertFalse(contents.contains("private var overviewStats"),
                       "overviewStats must not be a standalone computed property read repeatedly "
                           + "per render - it must be derived once in body and threaded down.")
        XCTAssertFalse(contents.contains("private var weeklyPoints"),
                       "weeklyPoints must not be a standalone computed property read repeatedly "
                           + "per render - it must be derived once in body and threaded down.")
    }

    func testCardioProgressViewSectionsTakeSnapshottedParameters() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/CardioProgressView.swift")
        XCTAssertTrue(contents.contains("private func overviewSection(_ stats:"))
        XCTAssertTrue(contents.contains("private func distanceChartSection(_ points:"))
        XCTAssertTrue(contents.contains("private func paceChartSection(_ points:"))
        XCTAssertTrue(contents.contains("private func otherCardioOnlyState(_ stats:"))
    }

    // MARK: - MuscleVolumeProgressView

    func testMuscleVolumeProgressViewHasNoRedundantComputedProperties() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleVolumeProgressView.swift")
        XCTAssertFalse(contents.contains("private var overviewStats"),
                       "overviewStats must not be a standalone computed property read repeatedly "
                           + "per render - it must be derived once in body and threaded down.")
        XCTAssertFalse(contents.contains("private var weeklyPoints"),
                       "weeklyPoints must not be a standalone computed property read repeatedly "
                           + "per render - it must be derived once in body and threaded down.")
        XCTAssertFalse(contents.contains("private var muscleRanking"),
                       "muscleRanking must not be a standalone computed property read repeatedly "
                           + "per render - it must be derived once in body and threaded down.")
    }

    /// Audit-Fund (2026-12-02): overviewStats/weeklyPoints/muscleRanking each
    /// independently filtered the same `sets` by the same `period` - 3 full
    /// passes per render even though none of them were standalone computed
    /// properties. Fix: filter once via the now-public `filtered(sets:period:)`
    /// and call their `(inPeriod:)` overloads instead of re-filtering 3x.
    func testMuscleVolumeProgressViewFiltersSetsOncePerRender() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleVolumeProgressView.swift")
        XCTAssertTrue(contents.contains("MuscleGroupProgressCalculator.filtered(sets: sets, period: period)"),
                      "Must filter `sets` by `period` exactly once per render and reuse the result.")
        XCTAssertTrue(contents.contains("overviewStats(inPeriod: inPeriod)")
                          && contents.contains("weeklyPoints(inPeriod: inPeriod, period: period)")
                          && contents.contains("muscleRanking(inPeriod: inPeriod)"),
                      "All three must consume the one shared filtered result, not re-filter `sets` "
                          + "independently via the (sets:period:) entry points.")
    }

    func testMuscleVolumeProgressViewSectionsTakeSnapshottedParameters() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleVolumeProgressView.swift")
        XCTAssertTrue(contents.contains("private func overviewSection(_ stats:"))
        XCTAssertTrue(contents.contains("private func chartSection(_ points:"))
        XCTAssertTrue(contents.contains("private func muscleListSection(_ ranking:"))
    }

    // MARK: - StrengthExerciseDetailView (navigationDestination pushed on exercise-row tap)

    /// Follow-up Crash-Fund: "klicke ich auf einen Datensatz haengt die App" -
    /// the two detail destinations (pushed via navigationDestination(item:),
    /// whose closure is re-evaluated repeatedly while pushed) had the exact
    /// same redundant-recompute bug as their parent list screens, just never
    /// fixed. A long-standing "Crash-Fix: .automatic(desiredCount:)" comment
    /// in this file already documented the same 0x8BADF00D watchdog stack -
    /// that fix solved the axis-label symptom but not the underlying cost.
    func testStrengthExerciseDetailViewSectionsTakeSnapshottedParameters() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(contents.contains("private func oneRMSection(_ points:"),
                      "oneRMSection must take a snapshotted `points` parameter, not read the "
                          + "computed `points` property 2-3x per render (isEmpty check, axis ticks, "
                          + "the Chart's own ForEach).")
        XCTAssertTrue(contents.contains("private func bestSetsSection(_ bestSets:"),
                      "bestSetsSection must take a snapshotted `bestSets` parameter.")
        XCTAssertFalse(contents.contains("private var chartXAxisTickDates"),
                       "chartXAxisTickDates must not be a standalone computed property - it adds "
                           + "another redundant read of `points` on top of the ones above.")
    }

    // MARK: - MuscleGroupDetailView (navigationDestination pushed on muscle-row tap)

    func testMuscleGroupDetailViewHasNoRedundantComputedProperties() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleGroupDetailView.swift")
        XCTAssertFalse(contents.contains("private var totalSets"),
                       "totalSets must not be a standalone computed property - it re-reads "
                           + "weeklyPoints independently of the other call sites below.")
        XCTAssertFalse(contents.contains("private var currentBucket"),
                       "currentBucket must not be a standalone computed property read separately "
                           + "by both bucketLabel and bucketColor.")
        XCTAssertFalse(contents.contains("private var chartXAxisTickDates"),
                       "chartXAxisTickDates must not be a standalone computed property - it adds "
                           + "another redundant read of weeklyPoints on top of the ones above.")
    }

    func testMuscleGroupDetailViewSectionsTakeSnapshottedParameters() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleGroupDetailView.swift")
        XCTAssertTrue(contents.contains("private func statsRow(total:"))
        XCTAssertTrue(contents.contains("private func chartSection(_ points:"))
        XCTAssertTrue(contents.contains("private func bucketColor(for bucket:"))
    }

    // MARK: - Hang-Fix: off-main-thread recompute (crash reproduced again after the snapshot fix above)

    /// Watchdog-Crash-Fund (2026-12-01): der Snapshot-Fix oben (ein `let`-
    /// Zugriff pro Body-Aufruf statt vier/zwei-bis-drei) hat den Crash NICHT
    /// behoben - "klicke ich auf Brust, die App stuerzt ab" reproduzierte
    /// sich erneut auf einem echten Geraet, auf Build 48 (bereits MIT dem
    /// Snapshot-Fix). Jeder Body-/Closure-Re-Evaluate lief weiterhin
    /// synchron auf dem Hauptthread. Fix (attempt 11): die teure Calculator-
    /// Berechnung in `recompute()` auf einen Hintergrund-Task auslagern
    /// (`Task.detached`), das Ergebnis per `@State` zwischenspeichern und nur
    /// bei echter Input-Aenderung neu anstossen (`.task`/`.task(id:)`).
    ///
    /// Root-Cause-Fund (2026-12-03, attempt 15, superseded the above): this
    /// `@State`+`.task` pattern was NEVER the right fix - it just relocated a
    /// different bug. Live diagnostic instrumentation (see
    /// progress_tab_watchdog_crash_saga memory) showed SwiftUI reconstructing
    /// the destination view many times (8x observed) during the cold-
    /// launch's first-ever `.navigationDestination(item:)` push; whichever
    /// instance ends up visible may be one whose one-shot `.task` never ran
    /// to completion, leaving its `@State` stuck at `[]` forever (nothing
    /// re-triggers `.task` afterward). `weeklyPointsForMuscle`/`oneRMHistory`/
    /// `bestSets` are all pure, synchronous, SwiftData-free array math with
    /// no real `await` inside - there was never a legitimate reason to defer
    /// them async. Fix: plain computed properties, which recompute correctly
    /// on every single reconstruction's first render, no task/cancellation/
    /// construction-order dependency at all.
    func testMuscleGroupDetailViewComputesSynchronouslyAsComputedProperty() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleGroupDetailView.swift")
        XCTAssertTrue(contents.contains("private var points: [(weekStart: Date, sets: Int)] {"),
                      "points must be a plain computed property, not @State populated by .task - "
                          + "a one-shot .task can lose its result to SwiftUI's cold-launch "
                          + "reconstruction churn of navigationDestination(item:) views, "
                          + "permanently freezing the screen.")
        XCTAssertFalse(contents.contains("Task.detached"),
                       "weeklyPointsForMuscle is pure, synchronous, SwiftData-free array math - "
                           + "there is no real async work to detach anymore.")
        XCTAssertFalse(contents.contains(".task(id: period)"),
                       "No .task is needed anymore - a computed property re-evaluates "
                           + "automatically whenever `period` (a genuine @State) changes.")
        XCTAssertFalse(contents.contains("@State private var points"),
                       "points must not be @State - see above.")
    }

    func testStrengthExerciseDetailViewComputesSynchronouslyAsComputedProperty() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(contents.contains("private var points: [StrengthProgressCalculator.OneRMPoint] {"),
                      "points must be a plain computed property, not @State populated by .task - "
                          + "see the identical MuscleGroupDetailView finding above.")
        XCTAssertTrue(contents.contains("private var bestSets: [StrengthProgressCalculator.SetDetail] {"),
                      "bestSets must be a plain computed property too.")
        XCTAssertFalse(contents.contains("Task.detached"),
                       "oneRMHistory/bestSets are pure, synchronous, SwiftData-free array math - "
                           + "there is no real async work to detach anymore.")
        XCTAssertFalse(contents.contains("@State private var points"),
                       "points must not be @State - see above.")
        XCTAssertFalse(contents.contains("@State private var bestSets"),
                       "bestSets must not be @State - see above.")
    }

    // MARK: - Review-Fund (PR #299): snapshot points/bestSets exactly once per render

    /// Review-Fund (PR #299): converting `points`/`bestSets` to computed
    /// properties (above) reintroduced the SAME "read a computed property
    /// multiple times per render" cost the snapshot-fix tests at the top of
    /// this file already guard parent screens against - `body` read `points`
    /// independently for the isEmpty check, the tick-date derivation, and the
    /// section argument (2-3x per render), and `MuscleGroupDetailView`'s
    /// `total`/`bucket`/`tickDates` each independently re-read `points` too
    /// (4 re-evaluations of `weeklyPointsForMuscle` per render). Both bodies
    /// must snapshot the computed property into a local `let` exactly once
    /// and derive everything else from that snapshot.
    func testStrengthExerciseDetailViewSnapshotsPointsAndBestSetsOncePerRender() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(contents.contains("let points = self.points"),
                      "body must snapshot `points` exactly once into a local `let` and thread it "
                          + "down - reading the `points` computed property separately for the "
                          + "isEmpty check, the tick-date derivation and the section argument each "
                          + "re-runs oneRMHistory.")
        XCTAssertTrue(contents.contains("let bestSets = self.bestSets"),
                      "body must snapshot `bestSets` exactly once the same way.")
        XCTAssertFalse(contents.contains("private var tickDates"),
                       "tickDates must not be its own computed property re-deriving from `points` "
                           + "- derive it once in body from the already-snapshotted local `points`.")
    }

    func testMuscleGroupDetailViewSnapshotsPointsOncePerRender() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleGroupDetailView.swift")
        XCTAssertTrue(contents.contains("let points = self.points"),
                      "body must snapshot `points` exactly once into a local `let` and thread it "
                          + "down - reading the `points` computed property separately for total/"
                          + "bucket/tickDates/chartSection each re-runs weeklyPointsForMuscle.")
        XCTAssertFalse(contents.contains("private var total:"),
                       "total must not be its own computed property re-deriving from `points` - "
                           + "derive it once in body from the already-snapshotted local `points`.")
        XCTAssertFalse(contents.contains("private var bucket:"),
                       "bucket must not be its own computed property re-deriving from `points`.")
        XCTAssertFalse(contents.contains("private var tickDates"),
                       "tickDates must not be its own computed property re-deriving from `points`.")
    }

    /// Review-Fund (PR #299): the chart's drag-to-select gesture fires many
    /// times per gesture (once per touch-move event) - re-reading the
    /// `points` computed property on every one of those re-runs oneRMHistory
    /// just as often. The gesture must reuse the snapshot already passed into
    /// `oneRMSection` instead.
    func testStrengthExerciseDetailViewChartInteractionReusesSnapshottedPoints() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(contents.contains("private func closestPoint(to date: Date, in points:"),
                      "closestPoint must take an explicit points snapshot parameter, not read the "
                          + "`points` computed property independently on every drag update.")
        XCTAssertTrue(contents.contains("closestPoint(to: date, in: points)"),
                      "The chart drag gesture must pass the points snapshot already captured in "
                          + "body/oneRMSection, not trigger a fresh `self.points` recompute.")
    }

    // MARK: - Review-Fund (PR #299): atomic navigation payload

    /// Review-Fund (PR #299): `summary` and `logs` used to live in two
    /// separately-set @State vars written by two sequential statements in
    /// one button action - safe in practice (SwiftUI does not re-render
    /// between two synchronous statements in the same action), but bundling
    /// both into one Hashable payload makes that atomicity structural rather
    /// than incidental.
    func testStrengthProgressViewUsesAtomicNavigationPayload() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(contents.contains("private struct SelectedExerciseDetail: Hashable"),
                      "summary and its logs must be bundled into one Hashable navigation payload "
                          + "set in a single @State write, not two separately-managed @State vars.")
        XCTAssertFalse(contents.contains("@State private var selectedExerciseLogs"),
                       "selectedExerciseLogs must not exist as its own separate @State var anymore.")
        XCTAssertTrue(contents.contains("SelectedExerciseDetail(summary: summary, logs: filteredLogs)"),
                      "The tap handler must build the navigation payload from the `filteredLogs` "
                          + "PARAMETER captured when this row was built, not re-read the live "
                          + "`filteredLogs` computed property, which could have repartitioned by "
                          + "the time of the tap.")
    }

    // MARK: - Hang-Fix: parent screens cache the SwiftData walk itself (crash recurred a 4th time)

    /// Watchdog-Crash-Fund (2026-12-01, build 49 - which DOES include the
    /// off-main-thread fix above): crash reproduced AGAIN, in 3 new places,
    /// none inside Calculator code (KeyPath instantiation during body
    /// evaluation, generic metadata instantiation inside
    /// .navigationDestination(item:)'s own modifier, ObservationRegistrar
    /// teardown). Root cause was never the Calendar math fixed above -
    /// `allSets`/`allLogs` are the PARENT list screens' own plain computed
    /// properties that re-walk the LIVE WorkoutSession->ExerciseLog SwiftData
    /// relationship graph on every access. @Query keeps these parent screens
    /// subscribed even while a detail view sits pushed on top, so ANY
    /// WorkoutSession/ExerciseLog save anywhere in the app re-triggers their
    /// body and re-pays that full, unbounded walk - 2-4x per single tap, and
    /// again on every later re-render. Fix: cache the walk's result in
    /// @State, refreshed only via .task/.onChange(of:) when the underlying
    /// @Query data actually changes - not on every render/tap.
    func testMuscleVolumeProgressViewCachesSwiftDataWalk() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleVolumeProgressView.swift")
        XCTAssertFalse(contents.contains("private var allSets"),
                       "allSets must not be a standalone computed property anymore - it must not "
                           + "re-walk the live SwiftData relationship graph on every access.")
        XCTAssertTrue(contents.contains("@State private var cachedSets"),
                      "The SwiftData extraction result must be cached in @State, not recomputed "
                          + "per render/tap.")
        XCTAssertTrue(contents.contains(".onChange(of: sessions)") && contents.contains(".onChange(of: templates)"),
                      "The cache must refresh when the underlying @Query data actually changes, "
                          + "not on every render.")
        XCTAssertFalse(contents.contains("selectedMuscleSets = allSets"),
                       "The tap handler must hand the child the cached array, not re-trigger the walk.")
    }

    func testStrengthProgressViewCachesSwiftDataWalk() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertFalse(contents.contains("private var allLogs"),
                       "allLogs must not be a standalone computed property anymore - it must not "
                           + "re-walk the live SwiftData relationship graph on every access.")
        XCTAssertTrue(contents.contains("@State private var cachedLogs"),
                      "The SwiftData extraction result must be cached in @State, not recomputed "
                          + "per render/tap.")
        XCTAssertTrue(contents.contains("@State private var cachedStrengthSessionDates"),
                      "The containsStrengthWork relationship walk (used by overviewStats) must be "
                          + "cached too, not just allLogs.")
        XCTAssertTrue(contents.contains(".onChange(of: sessions)"),
                      "The cache must refresh when the underlying @Query data actually changes, "
                          + "not on every render.")
    }

    /// Companion fund while chasing the same crash: a custom edge-pan gesture
    /// (installed because `.navigationBarBackButtonHidden(true)` silently
    /// disables the system's own swipe-back) called `popViewController`
    /// directly while `shouldRecognizeSimultaneouslyWith` unconditionally
    /// allowed it to recognize alongside the system's still-enabled
    /// `interactivePopGestureRecognizer` - two gesture recognizers reacting
    /// to the same edge-swipe could each drive a pop on the same
    /// UINavigationController at once. Matches a user report: a blank/black
    /// screen (with stale back-button + tab-bar chrome) right after swiping
    /// back from one of these Progress detail screens.
    func testEdgeSwipeCoordinatorDoesNotRaceSystemPopGesture() throws {
        let contents = try contents("Sources/DeltiqUI/Theme.swift")
        XCTAssertTrue(
            contents.contains("otherGestureRecognizer !== navigationController?.interactivePopGestureRecognizer"),
            "The custom edge-pan must not recognize simultaneously with the system's own "
                + "interactivePopGestureRecognizer - both popping the same UINavigationController "
                + "at once can leave it in a broken state."
        )
    }

    /// Root-Cause-Fund (2026-12-01, build 51): the test above only checked
    /// that the delegate VETO exists - it shipped (PR #282) and the crash
    /// reproduced again anyway, because `shouldRecognizeSimultaneouslyWith`
    /// returning false does not reliably stop simultaneous recognition
    /// (UIKit allows it if EITHER recognizer's delegate agrees, and the
    /// system's own interactivePopGestureRecognizer delegate is permissive).
    /// `require(toFail:)` is the actual mechanical guarantee: the custom
    /// recognizer cannot leave `.possible` until the system one has
    /// definitively failed for this touch, so at most one of them can ever
    /// drive a pop.
    func testEdgeSwipeCoordinatorRequiresSystemPopGestureToFail() throws {
        let contents = try contents("Sources/DeltiqUI/Theme.swift")
        XCTAssertTrue(
            contents.contains("recognizer.require(toFail: systemPop)"),
            "The custom edge-pan must mechanically require the system's own "
                + "interactivePopGestureRecognizer to fail before it can begin - a delegate veto "
                + "alone does not prevent both from driving a pop on the same touch."
        )
    }

    /// Review-Fund (2026-12-01): `require(toFail:)` only helps if the system
    /// recognizer actually resolves to `.failed` on the affected devices (see
    /// the "Geraete-Befund" comment) - if it instead hangs in `.possible`
    /// forever, this fix would silently regress swipe-back to "does nothing
    /// at all" on exactly those devices. No test here can prove which one
    /// happens (needs a real device), so these breadcrumbs are the fallback:
    /// if a device that used to work stops firing this log after updating,
    /// that is the signal this fix went wrong, instead of guessing a 7th time.
    func testEdgeSwipeCoordinatorLogsPopAndMissingSystemRecognizer() throws {
        let contents = try contents("Sources/DeltiqUI/Theme.swift")
        XCTAssertTrue(contents.contains("logger.debug(\"Edge-Pan ausgeloest popViewController"),
                      "Every successful custom pop must be logged, or a silent regression to "
                          + "'swipe-back does nothing' is undiagnosable without a device in hand.")
        XCTAssertTrue(contents.contains("logger.fault(\"install(on:) ohne interactivePopGestureRecognizer"),
                      "A NavController that never got the require(toFail:) protection at all must "
                          + "not fail silently.")
    }

    // MARK: - Hang-Fix: chunked walk with cooperative yielding (crash recurred a 5th time)

    /// Watchdog-Crash-Fund (2026-12-01, build 50 - which DOES include the
    /// cache-on-change fix above): crash reproduced AGAIN, twice, both
    /// "process-exit ... Failed to terminate gracefully after 5.0s" - the
    /// app being asked to background/terminate while the main actor was
    /// still busy. Caching only reduced how OFTEN the walk runs, not how
    /// LONG one run takes - for a long-history user, a single walk
    /// triggered by one genuine new session save can still block the main
    /// actor (required: SwiftData models aren't Sendable) long enough to
    /// trip the watchdog if it lands right as the app backgrounds. Fix:
    /// chunk the walk and `await Task.yield()` between chunks, so the run
    /// loop regularly gets a chance to service a pending suspend/terminate
    /// request instead of being blocked for the walk's entire duration.
    func testMuscleVolumeProgressViewYieldsDuringCacheRefresh() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleVolumeProgressView.swift")
        XCTAssertTrue(contents.contains("await ChunkedWalk.run("),
                      "The SwiftData walk must go through the shared chunked/yielding helper - "
                          + "confirmed on-device to still trip the watchdog without it, even with "
                          + "the cache-on-change fix above.")
        XCTAssertTrue(contents.contains("private func refreshCachedSets() async"),
                      "The refresh function must be async to yield.")
    }

    func testStrengthProgressViewYieldsDuringCacheRefresh() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(contents.contains("await ChunkedWalk.run("),
                      "The SwiftData walk must go through the shared chunked/yielding helper - "
                          + "confirmed on-device to still trip the watchdog without it, even with "
                          + "the cache-on-change fix above.")
        XCTAssertTrue(contents.contains("private func refreshCache() async"),
                      "The refresh function must be async to yield.")
    }

    /// Audit-Fund (2026-12-02): both views hand-rolled an identical chunk/
    /// yield/cancellation loop - extracted into `ChunkedWalk.run` (DeltiqCore)
    /// so a future fix here only has to happen once. The actual yield and
    /// cancellation-bailout guarantee now lives there; these view-level tests
    /// only need to confirm each view still delegates to it.
    func testChunkedWalkYieldsBetweenChunksAndBailsOutOnCancellation() throws {
        let contents = try contents("Sources/DeltiqCore/Progress/ChunkedWalk.swift")
        XCTAssertTrue(contents.contains("await Task.yield()"),
                      "The shared chunked walk must yield between chunks so a long walk doesn't "
                          + "block the main actor for its entire duration.")
        XCTAssertTrue(contents.contains("guard !Task.isCancelled else { return nil }"),
                      "The shared chunked walk must check cancellation and return nil (not a "
                          + "partial result) so callers never write a stale cache.")
    }

    /// Review-Fund (2026-12-01): yielding mid-walk means two refreshes can now
    /// overlap in time (e.g. two WorkoutSession saves close together). Without
    /// cancelling the previous one, an OLDER, slower refresh (more chunks,
    /// more yields) could finish AFTER a newer, faster one and silently
    /// overwrite fresh cached data with stale data - no crash, just wrong
    /// progress numbers shown with no indication anything went wrong.
    func testMuscleVolumeProgressViewCancelsSupersededRefresh() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/MuscleVolumeProgressView.swift")
        XCTAssertTrue(contents.contains("refreshTask?.cancel()"),
                      "A new refresh must cancel any still-running previous one, or an older, "
                          + "slower refresh can overwrite a newer one's result with stale data.")
        XCTAssertTrue(contents.contains("guard let result else { return }"),
                      "A cancelled (nil-returning) walk must leave the existing cache untouched, "
                          + "or cancelling the Task alone won't stop the stale overwrite.")
    }

    func testStrengthProgressViewCancelsSupersededRefresh() throws {
        let contents = try contents("Sources/DeltiqUI/Progress/StrengthProgressView.swift")
        XCTAssertTrue(contents.contains("refreshTask?.cancel()"),
                      "A new refresh must cancel any still-running previous one, or an older, "
                          + "slower refresh can overwrite a newer one's result with stale data.")
        XCTAssertTrue(contents.contains("guard let result else { return }"),
                      "A cancelled (nil-returning) walk must leave the existing cache untouched, "
                          + "or cancelling the Task alone won't stop the stale overwrite.")
    }
}
