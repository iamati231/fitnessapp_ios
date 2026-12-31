import Testing
import Foundation
@testable import DeltiqCore

struct StrengthProgressCalculatorTests {

    typealias SPC = StrengthProgressCalculator
    typealias Log = StrengthProgressCalculator.StrengthLog
    typealias Period = StrengthProgressCalculator.Period

    let now: Date = {
        var c = DateComponents()
        c.year = 2026; c.month = 11; c.day = 16
        return Calendar.current.date(from: c)!
    }()

    func makeLog(
        sessionDate: Date? = nil,
        name: String = "Squat",
        templateID: UUID? = nil,
        weightKg: Double = 100,
        reps: Int = 5,
        rpe: Double = 8,
        rir: Float = 2,
        isCardio: Bool = false,
        isTimeBased: Bool = false,
        isPlaceholder: Bool = false,
        isWorkingSet: Bool = true,
        logID: String? = nil
    ) -> Log {
        Log(sessionStartTime: sessionDate ?? now, exerciseName: name, templateID: templateID,
            weightKg: weightKg, reps: reps, rpe: rpe, rir: rir,
            isCardio: isCardio, isTimeBased: isTimeBased, isPlaceholder: isPlaceholder,
            isWorkingSet: isWorkingSet, logID: logID)
    }

    func daysAgo(_ n: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -n, to: now)!
    }

    // MARK: - overviewStats

    @Test func regularStrengthSession() {
        let logs = [makeLog(weightKg: 100, reps: 5), makeLog(weightKg: 80, reps: 8)]
        let stats = SPC.overviewStats(logs: logs, strengthSessionDates: [now], prDates: [], period: .allTime, now: now)
        #expect(stats.sessionCount == 1)
        #expect(stats.workSetCount == 2)
        #expect(stats.volumeKg == 100*5 + 80*8)
        #expect(stats.prCount == 0)
    }

    @Test func mixedSessionExcludesCardio() {
        let logs = [makeLog(weightKg: 100, reps: 5), makeLog(name: "Run", isCardio: true)]
        let stats = SPC.overviewStats(logs: logs, strengthSessionDates: [now], prDates: [], period: .allTime, now: now)
        #expect(stats.workSetCount == 1)
        #expect(stats.volumeKg == 500)
    }

    @Test func placeholderSetsExcluded() {
        let logs = [makeLog(weightKg: 0, reps: 0, isPlaceholder: true), makeLog(weightKg: 100, reps: 5)]
        let stats = SPC.overviewStats(logs: logs, strengthSessionDates: [now], prDates: [], period: .allTime, now: now)
        #expect(stats.workSetCount == 1)
        #expect(stats.volumeKg == 500)
    }

    // Audit-Fund (Modul 13): warmup/cooldown sets had no isWorkingSet field at
    // all before this fix and leaked into workSetCount/volumeKg/exerciseSummaries/
    // bestSets — the same gap `WorkoutSession.workingSetLogs` already closes
    // for Dashboard/History.
    @Test func warmupAndCooldownSetsExcludedFromOverviewStats() {
        let logs = [makeLog(weightKg: 60, reps: 10, isWorkingSet: false), makeLog(weightKg: 100, reps: 5)]
        let stats = SPC.overviewStats(logs: logs, strengthSessionDates: [now], prDates: [], period: .allTime, now: now)
        #expect(stats.workSetCount == 1)
        #expect(stats.volumeKg == 500)
    }

    @Test func warmupSetsExcludedFromExerciseSummariesAndBestSets() {
        let logs = [
            makeLog(weightKg: 140, reps: 3, isWorkingSet: false),
            makeLog(weightKg: 100, reps: 5),
        ]
        let summaries = SPC.exerciseSummaries(logs: logs)
        #expect(summaries.first?.best1RMKg == ExerciseCalculations.estimate1RMAverage(weightKg: 100, reps: 5))

        let best = SPC.bestSets(logs: logs, exerciseName: "Squat", templateID: nil)
        #expect(best.count == 1)
        #expect(best.first?.weightKg == 100)
    }

    @Test func periodFilterFourWeeksCutsOldSets() {
        let recent = makeLog(sessionDate: daysAgo(10))
        let old    = makeLog(sessionDate: daysAgo(50))
        let stats = SPC.overviewStats(
            logs: [recent, old],
            strengthSessionDates: [daysAgo(10)],
            prDates: [],
            period: .fourWeeks,
            now: now
        )
        #expect(stats.workSetCount == 1)
        #expect(stats.sessionCount == 1)
    }

    // Audit-Fund (Modul 13): inPeriod hatte keine Obergrenze - ein
    // zukunftsdatiertes sessionStartTime (fehlerhafte Verlaufs-Bearbeitung,
    // Zeitzonen-Sprung) floss so in jede Periode ein, auch .fourWeeks.
    @Test func futureDatedSetExcludedFromEveryPeriod() {
        let future = makeLog(sessionDate: daysAgo(-5))
        let stats = SPC.overviewStats(
            logs: [future],
            strengthSessionDates: [daysAgo(-5)],
            prDates: [],
            period: .fourWeeks,
            now: now
        )
        #expect(stats.workSetCount == 0)
        #expect(stats.sessionCount == 0)

        let allTime = SPC.overviewStats(
            logs: [future], strengthSessionDates: [daysAgo(-5)], prDates: [], period: .allTime, now: now
        )
        #expect(allTime.workSetCount == 0)
        #expect(allTime.sessionCount == 0)
    }

    // MARK: - filteredLogs

    // Audit-Fund (Modul UI-Reste): StrengthProgressView.filteredLogs checked only the
    // lower bound (sessionStartTime >= cutoff), so a future-dated log that overviewStats
    // already excludes still fed exerciseSummaries/oneRMHistory/bestSets. filteredLogs
    // now shares overviewStats' two-sided inPeriod check.
    @Test func filteredLogsExcludesFutureDatedSetForEveryPeriod() {
        let future = makeLog(sessionDate: daysAgo(-5), logID: "future")
        let recent = makeLog(sessionDate: daysAgo(10), logID: "recent")

        let fourWeeks = SPC.filteredLogs([future, recent], period: .fourWeeks, now: now)
        #expect(fourWeeks.map(\.logID) == ["recent"])

        let allTime = SPC.filteredLogs([future, recent], period: .allTime, now: now)
        #expect(allTime.map(\.logID) == ["recent"])
    }

    @Test func filteredLogsKeepsInPeriodSetsForFourWeeks() {
        let recent = makeLog(sessionDate: daysAgo(10), logID: "recent")
        let old = makeLog(sessionDate: daysAgo(50), logID: "old")
        let result = SPC.filteredLogs([recent, old], period: .fourWeeks, now: now)
        #expect(result.map(\.logID) == ["recent"])
    }

    /// Four sessions at the four canonical test dates from Issue #26 QA.
    /// now = Nov 16, 2026:
    ///   daysAgo(0)   → within 4W (28 d cutoff)
    ///   daysAgo(57)  → within 12W (84 d) but NOT 4W  → Sep 20, 2026
    ///   daysAgo(168) → within 1Y (365 d) but NOT 12W → Jun 1, 2026
    ///   daysAgo(411) → allTime only                   → Oct 1, 2025
    /// Expected session counts: 4W=1, 12W=2, 1Y=3, All=4.
    @Test func periodFilterAllFourPeriodsDistinctCounts() {
        let d4W  = daysAgo(0)
        let d12W = daysAgo(57)
        let d1Y  = daysAgo(168)
        let dAll = daysAgo(411)
        let logs = [makeLog(sessionDate: d4W), makeLog(sessionDate: d12W),
                    makeLog(sessionDate: d1Y),  makeLog(sessionDate: dAll)]
        let sessionDates = [d4W, d12W, d1Y, dAll]

        let s4W  = SPC.overviewStats(logs: logs, strengthSessionDates: sessionDates, prDates: [], period: .fourWeeks,   now: now)
        let s12W = SPC.overviewStats(logs: logs, strengthSessionDates: sessionDates, prDates: [], period: .twelveWeeks, now: now)
        let s1Y  = SPC.overviewStats(logs: logs, strengthSessionDates: sessionDates, prDates: [], period: .oneYear,     now: now)
        let sAll = SPC.overviewStats(logs: logs, strengthSessionDates: sessionDates, prDates: [], period: .allTime,     now: now)

        #expect(s4W.sessionCount  == 1)
        #expect(s12W.sessionCount == 2)
        #expect(s1Y.sessionCount  == 3)
        #expect(sAll.sessionCount == 4)
        #expect(s4W.workSetCount  == 1)
        #expect(s12W.workSetCount == 2)
        #expect(s1Y.workSetCount  == 3)
        #expect(sAll.workSetCount == 4)
    }

    @Test func prCountFilteredByPeriod() {
        let prDates = [daysAgo(5), daysAgo(50)]
        let stats = SPC.overviewStats(logs: [], strengthSessionDates: [], prDates: prDates,
                                      period: .fourWeeks, now: now)
        #expect(stats.prCount == 1)
    }

    @Test func volumeZeroForBodyweightSets() {
        // weightKg == 0 → no volume contribution
        let logs = [Log(sessionStartTime: now, exerciseName: "Pull-up", templateID: nil,
                        weightKg: 0, reps: 10, rpe: 7, rir: 3, isCardio: false,
                        isTimeBased: false, isPlaceholder: false)]
        let stats = SPC.overviewStats(logs: logs, strengthSessionDates: [now], prDates: [], period: .allTime, now: now)
        #expect(stats.workSetCount == 1)
        #expect(stats.volumeKg == 0)
    }

    // MARK: - exerciseSummaries

    @Test func groupsByTemplateIDForRenamedExercise() {
        let id = UUID()
        // Different sessionDates so exerciseSummaries counts 2 unique sessions.
        let logs = [makeLog(sessionDate: daysAgo(1), name: "Squat", templateID: id),
                    makeLog(sessionDate: daysAgo(2), name: "Back Squat", templateID: id)]
        let summaries = SPC.exerciseSummaries(logs: logs)
        #expect(summaries.count == 1)
        #expect(summaries[0].sessionCount == 2)
    }

    @Test func multipleSetsSameSessionCountsOnce() {
        let id = UUID()
        let logs = [makeLog(name: "Squat", templateID: id, weightKg: 100, reps: 5),
                    makeLog(name: "Squat", templateID: id, weightKg: 90, reps: 3)]
        let summaries = SPC.exerciseSummaries(logs: logs)
        #expect(summaries.count == 1)
        #expect(summaries[0].sessionCount == 1)
    }

    @Test func groupsByNameWhenNoTemplateID() {
        let logs = [makeLog(name: "Squat"), makeLog(name: "Squat"), makeLog(name: "Bench Press")]
        let summaries = SPC.exerciseSummaries(logs: logs)
        #expect(summaries.count == 2)
    }

    /// Review-Fund (PR #299): the live-reproduced snapshot-divergence bug
    /// (progress_tab_watchdog_crash_saga, attempt 13) involved two genuinely
    /// distinct ExerciseTemplates that happen to share a display name (two
    /// separate "Back Squat" entries, confirmed on a real account). These must
    /// stay two separate summaries, and oneRMHistory/bestSets keyed by
    /// templateID must never mix the two templates' logs just because the
    /// names collide.
    @Test func sameNameDifferentTemplateIDsStayDistinct() {
        let idA = UUID()
        let idB = UUID()
        let logs = [
            makeLog(sessionDate: daysAgo(1), name: "Back Squat", templateID: idA, weightKg: 100, reps: 5),
            makeLog(sessionDate: daysAgo(2), name: "Back Squat", templateID: idB, weightKg: 60, reps: 8)
        ]

        let summaries = SPC.exerciseSummaries(logs: logs)
        #expect(summaries.count == 2)

        let pointsA = SPC.oneRMHistory(logs: logs, exerciseName: "Back Squat", templateID: idA)
        let pointsB = SPC.oneRMHistory(logs: logs, exerciseName: "Back Squat", templateID: idB)
        #expect(pointsA.count == 1 && pointsA[0].weightKg == 100)
        #expect(pointsB.count == 1 && pointsB[0].weightKg == 60)

        let bestA = SPC.bestSets(logs: logs, exerciseName: "Back Squat", templateID: idA)
        let bestB = SPC.bestSets(logs: logs, exerciseName: "Back Squat", templateID: idB)
        #expect(bestA.count == 1 && bestA[0].weightKg == 100)
        #expect(bestB.count == 1 && bestB[0].weightKg == 60)
    }

    @Test func deletedExerciseAppearsViaSnapshotName() {
        // Deleted exercise: no templateID, name from snapshot
        let logs = [makeLog(name: "Deleted Old Exercise", templateID: nil)]
        let summaries = SPC.exerciseSummaries(logs: logs)
        #expect(summaries.count == 1)
        #expect(summaries[0].name == "Deleted Old Exercise")
    }

    @Test func timeBasedExerciseHasNo1RM() {
        let logs = [makeLog(name: "Plank", weightKg: 0, reps: 60, isTimeBased: true)]
        let summaries = SPC.exerciseSummaries(logs: logs)
        #expect(summaries.count == 1)
        #expect(summaries[0].best1RMKg == nil)
    }

    @Test func sortedBySessionCountDescending() {
        let d1 = daysAgo(1); let d2 = daysAgo(2); let d3 = daysAgo(3)
        let logs = [
            makeLog(sessionDate: d1, name: "Bench Press"),
            makeLog(sessionDate: d1, name: "Squat"),
            makeLog(sessionDate: d2, name: "Squat"),
            makeLog(sessionDate: d3, name: "Squat"),
        ]
        let summaries = SPC.exerciseSummaries(logs: logs)
        #expect(summaries[0].name == "Squat") // 3 sessions > 1 session
    }

    /// Sibling bug to Commit 069fa3a / PR #58: `groups.values` iteration order is not
    /// insertion-order-stable, so a genuine sessionCount tie needs an explicit tie-breaker.
    @Test func sessionCountTieBreaksAlphabeticallyRegardlessOfInsertionOrder() {
        let d1 = daysAgo(1)
        let orderA = [makeLog(sessionDate: d1, name: "Bench Press"), makeLog(sessionDate: d1, name: "Squat")]
        let orderB = [makeLog(sessionDate: d1, name: "Squat"), makeLog(sessionDate: d1, name: "Bench Press")]

        let summariesA = SPC.exerciseSummaries(logs: orderA)
        let summariesB = SPC.exerciseSummaries(logs: orderB)

        #expect(summariesA.map(\.name) == ["Bench Press", "Squat"])
        #expect(summariesB.map(\.name) == ["Bench Press", "Squat"])
    }

    // MARK: - oneRMHistory

    @Test func bestPerSessionReturnsOnePointPerSession() {
        let d1 = daysAgo(10)
        let logs = [makeLog(sessionDate: d1, weightKg: 100, reps: 5),
                    makeLog(sessionDate: d1, weightKg: 90, reps: 3)]
        let points = SPC.oneRMHistory(logs: logs, exerciseName: "Squat", templateID: nil)
        #expect(points.count == 1)
        let est100x5 = ExerciseCalculations.estimate1RMAverage(weightKg: 100, reps: 5)!
        #expect(abs(points[0].estimatedKg - est100x5) < 0.01)
    }

    @Test func singleSessionYieldsOnePoint() {
        let logs = [makeLog(weightKg: 80, reps: 8)]
        let points = SPC.oneRMHistory(logs: logs, exerciseName: "Squat", templateID: nil)
        #expect(points.count == 1)
    }

    @Test func noPointsForTimeBasedExercise() {
        let logs = [makeLog(name: "Plank", weightKg: 0, reps: 60, isTimeBased: true)]
        let points = SPC.oneRMHistory(logs: logs, exerciseName: "Plank", templateID: nil)
        #expect(points.isEmpty)
    }

    /// Pure-bodyweight exercise (weightKg=0, NOT time-based): no 1RM chart point.
    /// Covers Issue #26 QA: "Reine Bodyweight-/Halteübung ohne 1RM".
    @Test func oneRMHistoryEmptyForPureBodyweightExercise() {
        let logs = [makeLog(name: "Pull-up", weightKg: 0, reps: 10, isTimeBased: false),
                    makeLog(name: "Pull-up", weightKg: 0, reps: 8,  isTimeBased: false)]
        let points = SPC.oneRMHistory(logs: logs, exerciseName: "Pull-up", templateID: nil)
        #expect(points.isEmpty, "weightKg=0 sets must not produce 1RM chart points")
    }

    /// P0 regression: 4 sessions × 3-4 sets, all bodyweight (mirrors Liegestütze data).
    /// exerciseSummaries must report nil best1RMKg; oneRMHistory must remain empty across
    /// all sessions; bestSets must include one best set per session.
    @Test func multiSessionPureBodyweightExerciseHasNil1RMAndNonEmptyBestSets() {
        let d1 = daysAgo(10); let d2 = daysAgo(20); let d3 = daysAgo(30); let d4 = daysAgo(40)
        let logs: [Log] = [
            makeLog(sessionDate: d1, name: "Push-Up", weightKg: 0, reps: 15),
            makeLog(sessionDate: d1, name: "Push-Up", weightKg: 0, reps: 12),
            makeLog(sessionDate: d1, name: "Push-Up", weightKg: 0, reps: 10),
            makeLog(sessionDate: d2, name: "Push-Up", weightKg: 0, reps: 20),
            makeLog(sessionDate: d2, name: "Push-Up", weightKg: 0, reps: 18),
            makeLog(sessionDate: d3, name: "Push-Up", weightKg: 0, reps: 22),
            makeLog(sessionDate: d3, name: "Push-Up", weightKg: 0, reps: 20),
            makeLog(sessionDate: d4, name: "Push-Up", weightKg: 0, reps: 25),
        ]
        let points = SPC.oneRMHistory(logs: logs, exerciseName: "Push-Up", templateID: nil)
        #expect(points.isEmpty, "4-session bodyweight exercise must yield zero 1RM chart points")

        let summaries = SPC.exerciseSummaries(logs: logs)
        #expect(summaries.count == 1)
        #expect(summaries[0].best1RMKg == nil, "bodyweight exercise must have nil best1RMKg in list")

        let best = SPC.bestSets(logs: logs, exerciseName: "Push-Up", templateID: nil)
        #expect(!best.isEmpty, "bodyweight exercise must still produce best sets (reps-based)")
    }

    /// P0 regression: weighted exercise with midnight-UTC session timestamps (`.000Z`
    /// precision, as in Rumänisches Kreuzheben's anomalous import data). The filteredLogs
    /// upper-bound `sessionStartTime <= now` must include past midnight-UTC sessions, and
    /// oneRMHistory must return one point per session.
    @Test func weightedExerciseWithMidnightUTCTimestampsPassesPeriodFilter() {
        var c1 = DateComponents(); c1.year = 2026; c1.month = 4; c1.day = 26
        c1.hour = 0; c1.minute = 0; c1.second = 0
        var c2 = DateComponents(); c2.year = 2026; c2.month = 5; c2.day = 9
        c2.hour = 0; c2.minute = 0; c2.second = 0
        let cal = Calendar(identifier: .gregorian)
        guard let midnight1 = cal.date(from: c1), let midnight2 = cal.date(from: c2) else {
            Issue.record("Could not construct midnight dates"); return
        }
        let logs = [
            makeLog(sessionDate: midnight1, name: "RDL", weightKg: 30, reps: 8),
            makeLog(sessionDate: midnight2, name: "RDL", weightKg: 30, reps: 8),
        ]
        let filtered = SPC.filteredLogs(logs, period: .allTime, now: now)
        #expect(filtered.count == 2, "midnight-UTC sessions in the past must pass the .allTime filter")
        let points = SPC.oneRMHistory(logs: filtered, exerciseName: "RDL", templateID: nil)
        #expect(points.count == 2, "two distinct midnight-UTC sessions must yield two 1RM points")
    }

    /// Mixed session: weighted and bodyweight sets for the same exercise.
    /// 1RM history uses only the weighted sets; bodyweight sets still appear in bestSets.
    @Test func oneRMHistoryIgnoresBodyweightSetsInMixedSession() {
        let bw      = makeLog(name: "Pull-up", weightKg: 0,  reps: 10)
        let weighted = makeLog(name: "Pull-up", weightKg: 10, reps: 5)  // 10kg added
        let points = SPC.oneRMHistory(logs: [bw, weighted], exerciseName: "Pull-up", templateID: nil)
        #expect(points.count == 1, "Only the weighted set contributes a 1RM point")
        let sets = SPC.bestSets(logs: [bw, weighted], exerciseName: "Pull-up", templateID: nil)
        #expect(sets.count == 2, "Both sets appear in Best Sets list")
    }

    /// Deleted exercise (no templateID, name via snapshot): still appears in summaries
    /// with correct best1RMKg from its logs. Covers Issue #26 QA:
    /// "Historische oder gelöschte Übung mit Snapshot".
    @Test func deletedExerciseKeepsBest1RMFromSnapshotLogs() {
        let id: UUID? = nil  // templateID gone — grouping falls back to name
        let log = Log(sessionStartTime: now, exerciseName: "Old Exercise", templateID: id,
                      weightKg: 100, reps: 5, rpe: 8, rir: 2,
                      isCardio: false, isTimeBased: false, isPlaceholder: false)
        let summaries = SPC.exerciseSummaries(logs: [log])
        #expect(summaries.count == 1)
        #expect(summaries[0].name == "Old Exercise")
        #expect(summaries[0].best1RMKg != nil, "Deleted exercise must still expose estimated 1RM")
        let expected = ExerciseCalculations.estimate1RMAverage(weightKg: 100, reps: 5)
        #expect(abs(summaries[0].best1RMKg! - expected!) < 0.01)
    }

    // MARK: - bestSets

    @Test func bestSetsLimitRespected() {
        let logs = (1...8).map { makeLog(weightKg: Double($0 * 10), reps: 5) }
        let sets = SPC.bestSets(logs: logs, exerciseName: "Squat", templateID: nil, limit: 5)
        #expect(sets.count == 5)
    }

    @Test func bestSetsOrderedByVolumeDescending() {
        let logs = [makeLog(weightKg: 60, reps: 10), makeLog(weightKg: 100, reps: 5)]
        let sets = SPC.bestSets(logs: logs, exerciseName: "Squat", templateID: nil)
        // 60×10=600 > 100×5=500
        #expect(sets[0].weightKg == 60)
    }

    // Bugfix (Audit): negative weightKg × negative reps multiply to a
    // positive, misleadingly high "volume" (e.g. a corrupted import) — unlike
    // overviewStats/oneRMHistory, bestSets had no positivity guard and could
    // rank + display such a set as the "best set" with negative weight/reps.
    @Test func negativeWeightOrRepsExcludedFromBestSets() {
        let logs = [
            makeLog(weightKg: 100, reps: 5),
            makeLog(weightKg: -50, reps: -3), // product = 150, would outrank a real 40kg×5 set
            makeLog(weightKg: 40, reps: 5),
        ]
        let sets = SPC.bestSets(logs: logs, exerciseName: "Squat", templateID: nil)
        #expect(sets.count == 2)
        #expect(sets.allSatisfy { $0.weightKg > 0 && $0.reps > 0 })
    }

    /// Regression guard for the fix above: weightKg == 0 is a legitimate
    /// bodyweight set (e.g. pull-ups) and must stay included — only a truly
    /// negative weight is a corrupt value. See also
    /// `oneRMHistoryIgnoresBodyweightSetsInMixedSession`, which already
    /// asserts bodyweight sets belong in bestSets.
    @Test func zeroWeightBodyweightSetStillIncludedInBestSets() {
        let logs = [makeLog(name: "Pull-up", weightKg: 0, reps: 10)]
        let sets = SPC.bestSets(logs: logs, exerciseName: "Pull-up", templateID: nil)
        #expect(sets.count == 1)
    }

    /// Review AN2-11: sobald ein Satz mit Gewicht vorkommt, zaehlen Saetze ohne Gewicht nicht mehr nach ihren Wiederholungen.
    @Test func weightedSetsRankAboveBodyweightSetsOfTheSameExercise() {
        let logs = [makeLog(name: "Pull-up", weightKg: 0, reps: 20),
                    makeLog(name: "Pull-up", weightKg: 5, reps: 3),
                    makeLog(name: "Pull-up", weightKg: 0, reps: 12)]
        let sets = SPC.bestSets(logs: logs, exerciseName: "Pull-up", templateID: nil)
        #expect(sets.map(\.reps) == [3, 20, 12])
    }

    @Test func nonPositiveDurationExcludedFromBestSetsForTimeBasedExercise() {
        let logs = [
            makeLog(name: "Plank", weightKg: 0, reps: 30, isTimeBased: true),
            makeLog(name: "Plank", weightKg: 0, reps: -10, isTimeBased: true),
        ]
        let sets = SPC.bestSets(logs: logs, exerciseName: "Plank", templateID: nil)
        #expect(sets.count == 1)
        #expect(sets.first?.reps == 30)
    }

    @Test func identicalSetsHaveUniqueIDs() {
        // Two sets with same weight+reps in same session must not produce duplicate SwiftUI ids.
        let logs = [makeLog(weightKg: 100, reps: 5), makeLog(weightKg: 100, reps: 5)]
        let sets = SPC.bestSets(logs: logs, exerciseName: "Squat", templateID: nil)
        #expect(sets.count == 2)
        #expect(Set(sets.map { $0.id }).count == 2)
    }

    @Test func kgUnitsUnchangedInCore() {
        // Core always works in kg; formatting/conversion is view responsibility
        let stats = SPC.overviewStats(
            logs: [makeLog(weightKg: 100, reps: 5)],
            strengthSessionDates: [now], prDates: [],
            period: .allTime, now: now
        )
        #expect(stats.volumeKg == 500)
    }

    // MARK: - isStrengthPRKind (Issue #24 regression)

    @Test func strengthKindsAccepted() {
        for raw in ["heaviestWeight", "bestSet", "estimated1RM",
                    "maxReps", "maxHoldSeconds", "mostRounds", "fastestTime"] {
            #expect(SPC.isStrengthPRKind(raw) == true, "Expected \(raw) to be a strength kind")
        }
    }

    @Test func cardioKindsRejected() {
        #expect(SPC.isStrengthPRKind("longestDistance") == false)
        #expect(SPC.isStrengthPRKind("fastestPace") == false)
    }

    @Test func unknownKindRejected() {
        // Legacy or future unknown rawValues must not inflate the strength PR count.
        #expect(SPC.isStrengthPRKind("") == false)
        #expect(SPC.isStrengthPRKind("someFutureKind") == false)
    }

    /// End-to-end: legacy cardio PRs (longestDistance/fastestPace) must not appear
    /// in the strength PR count. Covers Issue #26 QA: "Legacy-Cardio-PR ohne Equipment-Snapshot".
    ///
    /// Flow mirrors StrengthProgressView: pre-filter prEntries with isStrengthPRKind,
    /// then pass the remaining dates to overviewStats — cardio dates never enter.
    @Test func cardioLegacyPRNotCountedInStrengthOverview() {
        typealias Entry = (kind: String, date: Date)
        let prEntries: [Entry] = [
            ("longestDistance", now),     // cardio — must be excluded
            ("fastestPace",     now),     // cardio — must be excluded
            ("heaviestWeight",  now),     // strength — must be counted
            ("estimated1RM",    daysAgo(5)), // strength — must be counted
        ]
        let strengthPRDates = prEntries
            .filter { SPC.isStrengthPRKind($0.kind) }
            .map(\.date)
        let stats = SPC.overviewStats(logs: [], strengthSessionDates: [],
                                      prDates: strengthPRDates, period: .allTime, now: now)
        #expect(stats.prCount == 2, "longestDistance and fastestPace must not inflate strength PR count")
    }

    // MARK: - SetDetail.id stability (Issue #24 regression)

    @Test func setIDStableAfterResort() {
        // Set A: 100kg×5 = volume 500 → initially rank 1
        let logA = makeLog(sessionDate: daysAgo(10), weightKg: 100, reps: 5, logID: "log-A")
        // Set B: 80kg×6  = volume 480 → rank 2
        let logB = makeLog(sessionDate: daysAgo(5),  weightKg: 80,  reps: 6, logID: "log-B")

        let sets1 = SPC.bestSets(logs: [logA, logB], exerciseName: "Squat", templateID: nil)
        let idA_before = sets1.first(where: { $0.logID == "log-A" })!.id

        // Set C: 100kg×6 = volume 600 → displaces A to rank 2
        let logC = makeLog(sessionDate: daysAgo(1), weightKg: 100, reps: 6, logID: "log-C")
        let sets2 = SPC.bestSets(logs: [logA, logB, logC], exerciseName: "Squat", templateID: nil)
        let idA_after = sets2.first(where: { $0.logID == "log-A" })!.id

        #expect(idA_before == idA_after, "SetDetail.id must not change when a heavier set enters and shifts rank")
    }

    // MARK: - PR-Cache-Regressionstests (PR #302)
    // StrengthProgressView previously computed prDates in the view body by accessing
    // PersonalRecordEntry model properties, causing ObservationRegistrar subscription
    // cascades. The fix caches prDates in refreshCache(). These tests guard the
    // calculator's handling of the cached [Date] value under all relevant conditions.
    // "Identical data must not cause unnecessary state updates" is a view-layer invariant
    // — not testable via unit tests; verified manually during device testing.

    @Test func noPRsDatesYieldsZeroPRCount() {
        let stats = SPC.overviewStats(logs: [makeLog()], strengthSessionDates: [now],
                                      prDates: [], period: .allTime, now: now)
        #expect(stats.prCount == 0)
    }

    @Test func manyPRDatesAllCountedInAllTime() {
        let dates = (1...100).map { daysAgo($0) }
        let stats = SPC.overviewStats(logs: [], strengthSessionDates: [],
                                      prDates: dates, period: .allTime, now: now)
        #expect(stats.prCount == 100)
    }

    // PR date exactly on the period cutoff boundary — must be included (>= cutoff).
    @Test func prDateOnCutoffBoundaryIsIncluded() {
        guard let cutoff = Period.fourWeeks.cutoff(now: now) else {
            Issue.record("fourWeeks cutoff unexpectedly nil"); return
        }
        let stats = SPC.overviewStats(logs: [], strengthSessionDates: [],
                                      prDates: [cutoff], period: .fourWeeks, now: now)
        #expect(stats.prCount == 1, "PR exactly on cutoff must count")
    }

    // PR date one day before cutoff — must be excluded.
    @Test func prDateJustBeforeCutoffIsExcluded() {
        guard let cutoff = Period.fourWeeks.cutoff(now: now) else {
            Issue.record("fourWeeks cutoff unexpectedly nil"); return
        }
        let dayBefore = Calendar.current.date(byAdding: .second, value: -1, to: cutoff)!
        let stats = SPC.overviewStats(logs: [], strengthSessionDates: [],
                                      prDates: [dayBefore], period: .fourWeeks, now: now)
        #expect(stats.prCount == 0, "PR just before cutoff must not count")
    }

    // PR date filter for all four period tiers — mirrors periodFilterAllFourPeriodsDistinctCounts.
    @Test func prCountFilteredByAllFourPeriods() {
        let prDates = [daysAgo(0), daysAgo(57), daysAgo(168), daysAgo(411)]
        let s4W  = SPC.overviewStats(logs: [], strengthSessionDates: [], prDates: prDates,
                                     period: .fourWeeks,   now: now)
        let s12W = SPC.overviewStats(logs: [], strengthSessionDates: [], prDates: prDates,
                                     period: .twelveWeeks, now: now)
        let s1Y  = SPC.overviewStats(logs: [], strengthSessionDates: [], prDates: prDates,
                                     period: .oneYear,     now: now)
        let sAll = SPC.overviewStats(logs: [], strengthSessionDates: [], prDates: prDates,
                                     period: .allTime,     now: now)
        #expect(s4W.prCount  == 1)
        #expect(s12W.prCount == 2)
        #expect(s1Y.prCount  == 3)
        #expect(sAll.prCount == 4)
    }

    // Future-dated PR — excluded from every period including allTime (mirrors the log test).
    @Test func futureDatedPRExcludedFromEveryPeriod() {
        let future = daysAgo(-3)
        for period in Period.allCases {
            let stats = SPC.overviewStats(logs: [], strengthSessionDates: [],
                                          prDates: [future], period: period, now: now)
            #expect(stats.prCount == 0, "\(period.rawValue) must exclude future PR")
        }
    }

    // MARK: - ExerciseSummary.Hashable (Crash-Fix: required by .navigationDestination(item:))

    @Test func exerciseSummaryHashableMatchesEquatable() {
        let templateID = UUID()
        let a = SPC.ExerciseSummary(name: "Bench Press", templateID: templateID, best1RMKg: 100, sessionCount: 3)
        let b = SPC.ExerciseSummary(name: "Bench Press", templateID: templateID, best1RMKg: 100, sessionCount: 3)
        let c = SPC.ExerciseSummary(name: "Squat", templateID: nil, best1RMKg: 140, sessionCount: 5)

        #expect(a == b)
        #expect(Set([a, b, c]).count == 2, "equal summaries must hash to the same bucket")
    }
}
