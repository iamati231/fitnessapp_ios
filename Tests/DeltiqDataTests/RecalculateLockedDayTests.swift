#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// "Neu rechnen" laesst trainierte und geaenderte Tage stehen. Stehen die Tage danach in anderer Reihenfolge - etwa weil
/// der Plan aus der Zeit stammt, in der der Generator auch Split-Tage nach Haerte gemischt hat (vor Review GE1-08) -, darf
/// der stehen gebliebene Tag nicht ein zweites Mal erscheinen und kein anderer Tag dafuer verschwinden.
///
/// Wie jeder `DeltiqDataTests`-Test lokal nicht ausfuehrbar - die Apple CI ist das Orakel.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class RecalculateLockedDayTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDownWithError() throws {
        container = nil
    }

    private func buildPlan(days: Int) throws -> TrainingPlan {
        let input = PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: days, sessionDurationMinutes: 45, experience: .intermediate
            )],
            equipmentPreferences: [],
            usesFixedWeekdays: false
        )
        return try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: input, in: context, environment: .gym, equipmentProfile: UserEquipmentProfile()
        ))
    }

    private func generatorDays(of plan: TrainingPlan) -> [TrainingDay] {
        plan.days
            .filter { $0.generatorSequenceIndex != nil }
            .sorted { ($0.generatorSequenceIndex ?? 0) < ($1.generatorSequenceIndex ?? 0) }
    }

    /// So liegt ein Plan vor, den der Generator noch gemischt hat: die Tage an den Plaetzen `a` und `b` sind vertauscht
    /// und gelten als unberuehrt.
    private func swapSlots(_ a: Int, _ b: Int, in plan: TrainingPlan) throws {
        let days = generatorDays(of: plan)
        let first = days[a], second = days[b]
        (first.generatorSequenceIndex, second.generatorSequenceIndex) = (second.generatorSequenceIndex, first.generatorSequenceIndex)
        (first.weekday, second.weekday) = (second.weekday, first.weekday)
        first.generationFingerprint = first.currentContentFingerprint
        second.generationFingerprint = second.currentContentFingerprint
        try context.save()
    }

    /// Zug "sehr niedrig": aendert den Inhalt der Woche (mehr Zug).
    private let weakPull = BaselineBands(push: .high, legs: .high, pull: .veryLow, core: .high, cardio: .unknown)

    /// Alte Reihenfolge Ober, Unter, Unter, Ober: sperrt Tag 3 (`lock`), rechnet mit `weakPull` neu und prueft die ganze Woche.
    private func assertNoDayRepeatedOrLost(
        lock: (TrainingDay) -> Void, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let plan = try buildPlan(days: 4)
        try swapSlots(2, 3, in: plan)
        let stored = try XCTUnwrap(plan.generatorInput)
        let expected = PlanGenerator.generate(from: stored.refreshing(baselineBands: weakPull, experienceTrack: nil))
        let locked = generatorDays(of: plan)[2]
        XCTAssertNotEqual(locked.type, expected.days[2].spec.type,
                          "Voraussetzung: auf Platz 3 liegt jetzt eine andere Tag-Art", file: file, line: line)
        lock(locked)
        let lockedExercises = Set(locked.activeExercises.map(\.persistentModelID))

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context, baselineBands: weakPull)

        let days = generatorDays(of: plan)
        XCTAssertEqual(summary.rewrittenCount, 3, file: file, line: line)
        XCTAssertEqual(Set(locked.activeExercises.map(\.persistentModelID)), lockedExercises,
                       "der gesperrte Tag bleibt", file: file, line: line)
        XCTAssertEqual(days.map(\.type.rawValue).sorted(), expected.days.map(\.spec.type.rawValue).sorted(),
                       "keine Tag-Art doppelt, keine weg", file: file, line: line)
        XCTAssertEqual(Set(days.map(\.name)).count, days.count,
                       "kein Tag doppelt: \(days.map(\.name))", file: file, line: line)
    }

    func testATrainedDayIsNotRepeatedWhenTheWeekOrderChanges() throws {
        try assertNoDayRepeatedOrLost { day in
            context.insert(WorkoutSession(isCompleted: true, day: day))
        }
    }

    func testAnEditedDayIsNotRepeatedWhenTheWeekOrderChanges() throws {
        try assertNoDayRepeatedOrLost { day in
            day.activeExercises.first?.sets += 1
        }
    }

    private var dumbbellHome: UserEquipmentProfile {
        let ownedItems: Set<EquipmentItem> = [.dumbbell, .flatBench, .adjustableBench, .pullUpBar]
        var profile = UserEquipmentProfile()
        for item in EquipmentItem.allCases {
            profile.availability[item] = ownedItems.contains(item) ? .available : .unavailable
            if ownedItems.contains(item) && item.supportsCount { profile.counts[item] = 2 }
        }
        return profile
    }

    /// Nach dem ersten "Neu rechnen" steht der trainierte Tag nicht mehr an der Stelle seiner Einheit: welche er haelt,
    /// zeigen die freien Tage.
    func testASecondRecalculationStillFindsTheTrainedDay() throws {
        let plan = try buildPlan(days: 4)
        try swapSlots(2, 3, in: plan)
        let original = try XCTUnwrap(plan.generatorInput)
        let reordered = PlanGenerator.generate(from: original.refreshing(baselineBands: weakPull, experienceTrack: nil))
        let trained = generatorDays(of: plan)[2]
        XCTAssertNotEqual(trained.type, reordered.days[2].spec.type, "Voraussetzung: auf Platz 3 liegt jetzt eine andere Tag-Art")
        context.insert(WorkoutSession(isCompleted: true, day: trained))
        try PlanGeneratorInstantiator.recalculate(plan, in: context, baselineBands: weakPull)

        let stored = try XCTUnwrap(plan.generatorInput)
        let expected = PlanGenerator.generate(from: stored.withEquipmentProfile(dumbbellHome))
        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context, equipmentProfile: dumbbellHome)

        XCTAssertEqual(summary.rewrittenCount, 3)
        let days = generatorDays(of: plan)
        XCTAssertEqual(days.map(\.type.rawValue).sorted(), expected.days.map(\.spec.type.rawValue).sorted(),
                       "keine Tag-Art doppelt, keine weg")
        XCTAssertEqual(Set(days.map(\.name)).count, days.count, "kein Tag doppelt: \(days.map(\.name))")
    }

    /// Alte Reihenfolge und anderes Equipment: der trainierte Pull-Tag auf Platz 1 darf kein zweites Mal entstehen.
    func testATrainedDayIsNotRepeatedAfterAnEquipmentChange() throws {
        let plan = try buildPlan(days: 5)
        try swapSlots(0, 1, in: plan)
        let stored = try XCTUnwrap(plan.generatorInput)
        let expected = PlanGenerator.generate(from: stored.withEquipmentProfile(dumbbellHome))
        let trained = generatorDays(of: plan)[0]
        XCTAssertNotEqual(trained.type, expected.days[0].spec.type, "Voraussetzung: auf Platz 1 liegt jetzt eine andere Tag-Art")
        context.insert(WorkoutSession(isCompleted: true, day: trained))

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context, equipmentProfile: dumbbellHome)

        XCTAssertEqual(summary.rewrittenCount, 4)
        XCTAssertEqual(summary.skippedDueToHistoryCount, 1)
        XCTAssertEqual(generatorDays(of: plan).map(\.type.rawValue).sorted(), expected.days.map(\.spec.type.rawValue).sorted(),
                       "keine Tag-Art doppelt, keine weg")
    }
}
#endif
