#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// "Neu rechnen" ersetzt Name, Zeitformat und Uebungen eines unberuehrten Tages durch den Tag, den der Generator heute auf
/// demselben `sequenceIndex` liefert. Die Haerte-Reihenfolge (`PlanGenerator.spreadByHardness`) kann bei geaendertem
/// Profil/Start-Check aber andere Tag-Arten (z.B. Ober-/Unterkoerper) auf einen Index legen - die Art (`type`) muss mitziehen,
/// sonst traegt ein `.upper`-Tag Unterkoerper-Inhalt.
///
/// Wie jeder `DeltiqDataTests`-Test nur lokal kompiliert, nicht ausgefuehrt - das CI (macOS) ist das Orakel.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class RecalculateDayTypeTests: XCTestCase {

    private struct SaveFailure: Error {}

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDownWithError() throws {
        PlanGeneratorInstantiator.saveOverrideForTesting = nil
        container = nil
    }

    /// 4 Tage Langhantel: der Generator legt Ober- und Unterkoerpertage abwechselnd an (`splitDayType`).
    private var input: PlanGeneratorInput {
        PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: 4, sessionDurationMinutes: 45, experience: .intermediate
            )],
            equipmentPreferences: [],
            usesFixedWeekdays: false
        )
    }

    /// Ein Plan, dessen gespeicherte Tag-Arten auf zwei Plaetzen vertauscht sind - so liegt er vor, wenn sich die
    /// Haerte-Reihenfolge seit der Erzeugung verschoben hat. Der Fingerprint wird neu gestempelt: die Tage bleiben
    /// "unberuehrt" und kommen bei "Neu rechnen" an die Reihe. `expected`: die Art je `sequenceIndex`, die der Generator
    /// heute liefert; `swapped`: die tatsaechlich gespeicherten Arten.
    private func planWithSwappedDayTypes() throws -> (plan: TrainingPlan, expected: [Int: DayType], swapped: [Int: DayType]) {
        let plan = try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: input, in: context, environment: .gym, equipmentProfile: UserEquipmentProfile()
        ))
        // Aus der GESPEICHERTEN Vorgabe - dieselbe, mit der `recalculate` rechnet.
        let stored = try XCTUnwrap(plan.generatorInput)
        var expected: [Int: DayType] = [:]
        for day in PlanGenerator.generate(from: stored).days { expected[day.spec.sequenceIndex] = day.spec.type }

        let generatedDays = plan.days
            .compactMap { day in day.generatorSequenceIndex.map { (index: $0, day: day) } }
            .sorted { $0.index < $1.index }
        let first = try XCTUnwrap(generatedDays.first)
        let other = try XCTUnwrap(
            generatedDays.first { $0.day.type != first.day.type }, "ein 4-Tage-Plan hat Ober- und Unterkoerpertage"
        )
        let firstType = first.day.type
        first.day.type = other.day.type
        other.day.type = firstType
        first.day.generationFingerprint = first.day.currentContentFingerprint
        other.day.generationFingerprint = other.day.currentContentFingerprint
        try context.save()

        var swapped: [Int: DayType] = [:]
        for item in generatedDays { swapped[item.index] = item.day.type }
        return (plan, expected, swapped)
    }

    /// Nach "Neu rechnen" passt die Art jedes ersetzten Tages zu seinem neuen Inhalt - und der Tag bleibt unberuehrt
    /// (der Fingerprint enthaelt die Art, `apply` stempelt ihn nach dem Setzen).
    func testRecalculateGivesEveryRewrittenDayTheTypeOfItsNewContent() throws {
        let (plan, expected, swapped) = try planWithSwappedDayTypes()
        XCTAssertNotEqual(swapped, expected, "Ausgangslage: die gespeicherten Arten weichen vom Generator ab")

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)

        let generatedDays = plan.days.filter { $0.generatorSequenceIndex != nil }
        XCTAssertEqual(summary.rewrittenCount, generatedDays.count, "alle Tage unberuehrt und ohne Historie")
        for day in generatedDays {
            let index = try XCTUnwrap(day.generatorSequenceIndex)
            XCTAssertEqual(day.type, expected[index], "Tag \(index) '\(day.name)'")
            XCTAssertEqual(day.generationFingerprint, day.currentContentFingerprint, "Tag \(index) bleibt unberuehrt")
        }
    }

    /// Ein gescheiterter Save macht ALLES rueckgaengig - auch die Art (der Context landet exakt im Zustand davor).
    func testAFailedRecalculateRestoresTheDayTypesToo() throws {
        let (plan, _, swapped) = try planWithSwappedDayTypes()
        PlanGeneratorInstantiator.saveOverrideForTesting = { _ in throw SaveFailure() }

        XCTAssertThrowsError(try PlanGeneratorInstantiator.recalculate(plan, in: context))

        for day in plan.days {
            guard let index = day.generatorSequenceIndex else { continue }
            XCTAssertEqual(day.type, swapped[index], "Tag \(index): Art nach dem gescheiterten Save unveraendert")
        }
    }
}
#endif
