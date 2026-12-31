import Foundation

/// DEL-Progress-02C: Pure, SwiftData-free muscle-group volume analytics.
/// Mirror of `CardioProgressCalculator` for the Trainingsvolumen-Fortschritt view.
/// The view layer projects WorkoutSession → [MuscleLoggedSet] before calling here.
public enum MuscleGroupProgressCalculator {

    // MARK: - Input type

    /// One already-extracted, SwiftData-free logged working set.
    /// Cardio flag must be pre-resolved (snapshot-first, same as ExerciseLog.resolvedIsCardio).
    public struct MuscleLoggedSet: Sendable {
        public let date: Date
        /// Name of the executed exercise (snapshot-first from ExerciseLog).
        public let exerciseName: String
        /// Primary muscle group — nil when neither snapshot nor live-ref carries the data.
        public let muscleGroup: MuscleGroup?
        public let isCardio: Bool
        /// startTime of the WorkoutSession this set belongs to — used for session counting
        /// (two workouts on the same calendar day remain distinct sessions).
        public let sessionTimestamp: Date

        public init(date: Date, exerciseName: String, muscleGroup: MuscleGroup?, isCardio: Bool, sessionTimestamp: Date) {
            self.date = date
            self.exerciseName = exerciseName
            self.muscleGroup = muscleGroup
            self.isCardio = isCardio
            self.sessionTimestamp = sessionTimestamp
        }
    }

    // MARK: - Value types

    public enum Period: String, CaseIterable, Identifiable, Hashable, Sendable {
        case fourWeeks, twelveWeeks, oneYear, allTime
        public var id: String { rawValue }

        /// Wie `CardioProgressCalculator.Period.cutoff`: Beginn ist der Anfang der Woche des Stichtags (Review AN2-02).
        public func cutoff(now: Date = .init(), calendar: Calendar = .current) -> Date? {
            let exact: Date?
            switch self {
            case .fourWeeks:   exact = calendar.date(byAdding: .weekOfYear, value: -4, to: now)
            case .twelveWeeks: exact = calendar.date(byAdding: .weekOfYear, value: -12, to: now)
            case .oneYear:     exact = calendar.date(byAdding: .year, value: -1, to: now)
            case .allTime:     exact = nil
            }
            return exact.map { calendar.dateInterval(of: .weekOfYear, for: $0)?.start ?? $0 }
        }
    }

    public struct WeeklyMusclePoint: Identifiable, Equatable, Sendable {
        public let weekStart: Date
        /// Working-set count per muscle group for this week.
        public let setsByMuscle: [MuscleGroup: Int]
        /// Sets whose exercise had no muscle assigned this week.
        public let unassignedSets: Int

        public var id: Date { weekStart }
        public var totalSets: Int { setsByMuscle.values.reduce(0, +) + unassignedSets }

        public init(weekStart: Date, setsByMuscle: [MuscleGroup: Int], unassignedSets: Int = 0) {
            self.weekStart = weekStart
            self.setsByMuscle = setsByMuscle
            self.unassignedSets = unassignedSets
        }
    }

    public struct OverviewStats: Equatable, Sendable {
        public let totalWorkingSets: Int
        /// Sets in the period whose exercise had no muscle assigned.
        public let unassignedSetCount: Int
        public let mostTrainedMuscle: MuscleGroup?
        public let mostTrainedMuscleSets: Int
        /// weekStart of the highest-volume week; nil when no sets logged.
        public let busiestWeekStart: Date?
        public let busiestWeekSets: Int
        public let sessionCount: Int

        public init(
            totalWorkingSets: Int,
            unassignedSetCount: Int,
            mostTrainedMuscle: MuscleGroup?,
            mostTrainedMuscleSets: Int,
            busiestWeekStart: Date?,
            busiestWeekSets: Int,
            sessionCount: Int
        ) {
            self.totalWorkingSets = totalWorkingSets
            self.unassignedSetCount = unassignedSetCount
            self.mostTrainedMuscle = mostTrainedMuscle
            self.mostTrainedMuscleSets = mostTrainedMuscleSets
            self.busiestWeekStart = busiestWeekStart
            self.busiestWeekSets = busiestWeekSets
            self.sessionCount = sessionCount
        }
    }

    // MARK: - Public API

    /// Overview stats for a given period.
    /// - Parameters:
    ///   - sets: All projected working sets (all time). Filtered internally.
    ///   - period: The time window to aggregate.
    ///   - now: Reference date; also excludes future-dated sets.
    public static func overviewStats(
        sets: [MuscleLoggedSet],
        period: Period,
        now: Date = .init()
    ) -> OverviewStats {
        overviewStats(inPeriod: filtered(sets: sets, period: period, now: now))
    }

    /// `MuscleVolumeProgressView` called `overviewStats`,
    /// `weeklyPoints` and `muscleRanking` with the SAME `sets`/`period` every
    /// render - each filtered the same array by period independently, 3 full
    /// passes for one render. This overload takes the already-filtered result
    /// so a caller that needs more than one of these can filter once (via the
    /// now-public `filtered(sets:period:now:)`) and reuse it.
    public static func overviewStats(inPeriod: [MuscleLoggedSet]) -> OverviewStats {
        var totalByMuscle: [MuscleGroup: Int] = [:]
        var sessionTimestamps: Set<Date> = []
        var unassigned = 0
        for s in inPeriod {
            // All non-cardio sets count for session tracking.
            sessionTimestamps.insert(s.sessionTimestamp)
            guard let m = s.muscleGroup else { unassigned += 1; continue }
            totalByMuscle[m, default: 0] += 1
        }

        let assigned = totalByMuscle.values.reduce(0, +)
        let total = assigned + unassigned
        let top = totalByMuscle.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key.rawValue > $1.key.rawValue) })

        // Busiest week — same total definition as chart bars (assigned + unassigned).
        var weekTotals: [Date: Int] = [:]
        for s in inPeriod {
            let ws = weekStart(for: s.date, calendar: .current)
            weekTotals[ws, default: 0] += 1
        }
        // Gleiche nicht-deterministische Dictionary.max(by:)-Falle wie bei `top`
        // oben (siehe Commit 069fa3a) - Tie-Breaker ueber das Datum ergaenzt,
        // sonst flackert `busiestWeekStart` bei echtem Gleichstand zwischen
        // zwei Wochen je nach Dictionary-Iterationsreihenfolge.
        let busiest = weekTotals.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key < $1.key) })

        return OverviewStats(
            totalWorkingSets: total,
            unassignedSetCount: unassigned,
            mostTrainedMuscle: top?.key,
            mostTrainedMuscleSets: top?.value ?? 0,
            busiestWeekStart: busiest?.key,
            busiestWeekSets: busiest?.value ?? 0,
            sessionCount: sessionTimestamps.count
        )
    }

    /// Weekly set-volume per muscle group for the given period.
    /// Returns a gap-free array — every week in the window gets an entry,
    /// even when `totalSets == 0`.
    /// For `.allTime`, window starts at the earliest qualifying set.
    public static func weeklyPoints(
        sets: [MuscleLoggedSet],
        period: Period,
        now: Date = .init(),
        calendar: Calendar = .current
    ) -> [WeeklyMusclePoint] {
        weeklyPoints(inPeriod: filtered(sets: sets, period: period, now: now, calendar: calendar),
                     period: period, now: now, calendar: calendar)
    }

    /// See `overviewStats(inPeriod:)` - same "filter once, reuse" rationale.
    public static func weeklyPoints(
        inPeriod: [MuscleLoggedSet],
        period: Period,
        now: Date = .init(),
        calendar: Calendar = .current
    ) -> [WeeklyMusclePoint] {
        var buckets: [Date: [MuscleGroup: Int]] = [:]
        var unassignedBuckets: [Date: Int] = [:]
        for s in inPeriod {
            let ws = weekStart(for: s.date, calendar: calendar)
            if let m = s.muscleGroup {
                buckets[ws, default: [:]][m, default: 0] += 1
            } else {
                unassignedBuckets[ws, default: 0] += 1
            }
        }

        let windowStart: Date
        if let cutoff = period.cutoff(now: now, calendar: calendar) {
            windowStart = cutoff
        } else {
            // allTime: anchor at earliest qualifying set so no data is silently dropped.
            windowStart = inPeriod.map(\.date).min() ?? now
        }

        var result: [WeeklyMusclePoint] = []
        var cursor = weekStart(for: windowStart, calendar: calendar)
        let upper = weekStart(for: now, calendar: calendar)
        // Hang-Fix: fuer .allTime ist windowStart der fruehste SET-eigene Termin
        // (siehe oben) - ein einzelner korrupter/absurd alter Timestamp (z.B.
        // ein Epoch- oder distantPast-Datum) schickt diese Schleife in
        // Millionen Iterationen und haengt den Hauptthread dauerhaft. Deckel
        // bei 1560 Wochen (30 Jahre) - weit mehr als jede reale Trainings-
        // historie, aber endlich. Behalten werden die NEUESTEN Wochen, sonst
        // waere gerade die laufende nicht dabei (Review AN2-09).
        if let earliest = calendar.date(byAdding: .weekOfYear, value: -(Self.maxWeeksInWindow - 1), to: upper),
           cursor < earliest {
            cursor = weekStart(for: earliest, calendar: calendar)
        }
        var weeksEmitted = 0
        while cursor <= upper, weeksEmitted < Self.maxWeeksInWindow {
            result.append(WeeklyMusclePoint(
                weekStart: cursor,
                setsByMuscle: buckets[cursor] ?? [:],
                unassignedSets: unassignedBuckets[cursor] ?? 0
            ))
            weeksEmitted += 1
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    /// Safety cap for the weekly-bucketing loop in `weeklyPoints` - see the
    /// hang-fix comment there.
    private static let maxWeeksInWindow = 1560

    /// Per-muscle totals over the period — sorted descending by set count.
    /// Used for the muscle-group list in `MuscleVolumeProgressView`.
    public static func muscleRanking(
        sets: [MuscleLoggedSet],
        period: Period,
        now: Date = .init()
    ) -> [(muscle: MuscleGroup, totalSets: Int)] {
        muscleRanking(inPeriod: filtered(sets: sets, period: period, now: now))
    }

    /// See `overviewStats(inPeriod:)` - same "filter once, reuse" rationale.
    public static func muscleRanking(inPeriod: [MuscleLoggedSet]) -> [(muscle: MuscleGroup, totalSets: Int)] {
        var totals: [MuscleGroup: Int] = [:]
        for s in inPeriod {
            guard let m = s.muscleGroup else { continue }
            totals[m, default: 0] += 1
        }
        return MuscleGroup.allCases
            .map { (muscle: $0, totalSets: totals[$0] ?? 0) }
            .sorted { $0.totalSets > $1.totalSets }
    }

    /// Weekly set history for a single muscle group.
    /// Used by `MuscleGroupDetailView`.
    public static func weeklyPointsForMuscle(
        _ muscle: MuscleGroup,
        sets: [MuscleLoggedSet],
        period: Period,
        now: Date = .init(),
        calendar: Calendar = .current
    ) -> [(weekStart: Date, sets: Int)] {
        weeklyPoints(sets: sets, period: period, now: now, calendar: calendar)
            .map { (weekStart: $0.weekStart, sets: $0.setsByMuscle[muscle] ?? 0) }
    }

    // MARK: - Helpers

    /// Public so a caller needing more than one of
    /// `overviewStats`/`weeklyPoints`/`muscleRanking` for the same `sets`/
    /// `period` can filter once and pass the result to their `(inPeriod:)`
    /// overloads, instead of each one re-filtering the same array.
    public static func filtered(
        sets: [MuscleLoggedSet],
        period: Period,
        now: Date = .init(),
        calendar: Calendar = .current
    ) -> [MuscleLoggedSet] {
        let cutoff = period.cutoff(now: now, calendar: calendar)
        return sets.filter { s in
            guard !s.isCardio else { return false }
            if let c = cutoff, s.date < c { return false }
            return s.date <= now
        }
    }

    private static func weekStart(for date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
    }
}
