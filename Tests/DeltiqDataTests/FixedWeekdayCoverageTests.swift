#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Phase 5 (#312, "feste Wochentage"): der Nutzer waehlt Trainingstage, und genau diese Tage muessen im
/// gespeicherten Plan stehen - mit Ruhetagen auf allen uebrigen, in der Reihenfolge Montag zuerst.
/// `PlanPreviewSaveConsistencyTests` prueft je Tageszahl nur EINE Auswahl; hier sind es ALLE 127 nichtleeren
/// Wochentag-Mengen (Apple-Kalender: 1 = So ... 7 = Sa) ueber jeden Weg, auf dem die Auswahl wirkt:
/// Builder-Erzeugung, "Neu rechnen", jede Vorlage, eine umsortierte Entwurfs-Woche, Backup/Wiederherstellung
/// (letzteres in `PrescriptionUnitLifecycleTests`).
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class FixedWeekdayCoverageTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDownWithError() throws { container = nil }

    /// Alle 127 nichtleeren Wochentag-Mengen, aufsteigend nach Kalender-Nummer.
    private static let allWeekdaySets: [[Int]] = (1..<128).map { mask in
        (1...7).filter { mask & (1 << ($0 - 1)) != 0 }
    }

    /// Montag zuerst, Sonntag zuletzt - die Reihenfolge, in der die Vorlagen-/Plan-Tage verteilt werden.
    private func mondayFirst(_ weekdays: [Int]) -> [Int] {
        weekdays.sorted { ($0 == 1 ? 8 : $0) < ($1 == 1 ? 8 : $1) }
    }

    private func makeUser() -> UserBodyProfile {
        let user = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000), heightCm: 180, profile: .male,
            goalWeightKg: 80, environment: .gym
        )
        context.insert(user)
        return user
    }

    private func weekFindings(of plan: TrainingPlan, training expected: [Int], label: String) -> [String] {
        var found: [String] = []
        let all = plan.days.map(\.weekday)
        if plan.days.count != 7 || Set(all) != Set(1...7) {
            found.append("\(label): Woche hat Tage \(all.sorted()) statt 1...7 je einmal")
        }
        let training = plan.days.filter { $0.type != .rest }.map(\.weekday)
        if training.count != expected.count || Set(training) != Set(expected) {
            found.append("\(label): Trainingstage \(training.sorted()) statt \(expected.sorted())")
        }
        let rest = Set(plan.days.filter { $0.type == .rest }.map(\.weekday))
        if rest != Set(1...7).subtracting(expected) {
            found.append("\(label): Ruhetage \(rest.sorted()) passen nicht zur Auswahl")
        }
        return found
    }

    // MARK: - Builder: Erzeugen und Neu rechnen, alle 127 Mengen

    func testEveryFixedWeekdaySelectionSurvivesBuildAndRecalculate() throws {
        var findings: [String] = []
        var builds = 0
        for weekdays in Self.allWeekdaySets {
            let label = "Wochentage \(weekdays)"
            let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
                goal: .hypertrophy, enduranceModality: nil, totalDaysPerWeek: weekdays.count,
                sessionDurationMinutes: 45, experience: .intermediate, equipmentPreferences: []
            )
            let input = PlanGeneratorInput(
                selections: selections, equipmentPreferences: [], usesFixedWeekdays: true,
                fixedWeekdays: weekdays, trainingGoal: .hypertrophy
            )
            let preview = PlanGenerator.generate(from: input)
            guard preview.days.count == weekdays.count else {
                findings.append("\(label): Generator liefert \(preview.days.count) statt \(weekdays.count) Trainingstage")
                continue
            }
            guard let plan = try PlanGeneratorInstantiator.build(
                from: input, in: context, environment: .gym, equipmentProfile: UserEquipmentProfile()
            ) else {
                findings.append("\(label): kein Plan erzeugt")
                continue
            }
            builds += 1
            findings += weekFindings(of: plan, training: weekdays, label: label)

            // Der i-te gewaehlte Wochentag (Montag zuerst) traegt den i-ten Tag der Vorschau.
            let saved = PlanNavigator.sortByWeekdayMondayFirst(plan.days.filter { $0.type != .rest })
            let specs = preview.days.map(\.spec).sorted { $0.sequenceIndex < $1.sequenceIndex }
            for (day, spec) in zip(saved, specs) where day.name != spec.name {
                findings.append("\(label): Wochentag \(day.weekday) traegt '\(day.name)' statt '\(spec.name)'")
            }
            if plan.generatorInput?.usesFixedWeekdays != true || plan.generatorInput?.fixedWeekdays != weekdays {
                findings.append("\(label): gespeicherte Eingabe verliert die feste Auswahl")
            }

            // "Neu rechnen" schreibt Inhalte neu - die Wochentage bleiben unveraendert.
            let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
            if summary.rewrittenCount != weekdays.count {
                findings.append("\(label): Neu rechnen schrieb \(summary.rewrittenCount) von \(weekdays.count) Tagen")
            }
            findings += weekFindings(of: plan, training: weekdays, label: "\(label) nach Neu rechnen")
        }
        print("[FixedWeekdayCoverage] Builder: \(builds) Wochentag-Mengen gebaut und neu gerechnet, Abweichungen: \(findings.count)")
        XCTAssertEqual(builds, 127, "alle 127 Wochentag-Mengen muessen einen Plan ergeben")
        XCTAssertTrue(findings.isEmpty, "feste Wochentage:\n" + findings.prefix(12).joined(separator: "\n"))
    }

    // MARK: - Vorlagen: jede Menge passender Groesse

    func testEveryTemplateHonoursEverySelectionOfItsDayCount() throws {
        var findings: [String] = []
        var instantiations = 0
        for template in ProgramTemplates.all {
            let ordered = template.days.sorted { $0.sequenceIndex < $1.sequenceIndex }
            for weekdays in Self.allWeekdaySets where weekdays.count == template.daysPerWeek {
                let label = "\(template.id) \(weekdays)"
                let plan = ProgramInstantiator.instantiate(template, in: context, selectedWeekdays: weekdays)
                instantiations += 1
                findings += weekFindings(of: plan, training: weekdays, label: label)
                for (weekday, spec) in zip(mondayFirst(weekdays), ordered) {
                    let day = plan.days.first { $0.weekday == weekday && $0.type != .rest }
                    if day?.name != spec.name {
                        findings.append("\(label): Wochentag \(weekday) traegt '\(day?.name ?? "-")' statt '\(spec.name)'")
                    }
                }
            }
        }
        print("[FixedWeekdayCoverage] Vorlagen: \(instantiations) Instanziierungen, Abweichungen: \(findings.count)")
        XCTAssertGreaterThan(instantiations, 300)
        XCTAssertTrue(findings.isEmpty, "feste Wochentage (Vorlagen):\n" + findings.prefix(12).joined(separator: "\n"))
    }

    /// Mehr, weniger, doppelte und ungueltige Wunschtage verhalten sich wie dokumentiert
    /// (`ProgramInstantiator.normalize`): Ueberschuss -> die ersten Wunschtage (Montag zuerst), zu wenige oder
    /// nichts Gueltiges -> Standardtage, Doppelte/Ungueltige fallen weg, Sonntag zaehlt zuletzt.
    func testSurplusMissingDuplicateAndInvalidSelectionsFallBackAsDocumented() throws {
        let template = try XCTUnwrap(ProgramTemplates.all.first { $0.daysPerWeek == 3 })
        func trainingWeekdays(_ raw: [Int]?) -> [Int] {
            let plan = ProgramInstantiator.instantiate(template, in: context, selectedWeekdays: raw)
            return mondayFirst(plan.days.filter { $0.type != .rest }.map(\.weekday))
        }
        XCTAssertEqual(trainingWeekdays(nil), [2, 4, 6], "ohne Auswahl: Mo/Mi/Fr")
        XCTAssertEqual(trainingWeekdays([1, 2, 3, 4, 5, 6, 7]), [2, 3, 4], "Ueberschuss: die ersten Wunschtage (Montag zuerst) bleiben")
        XCTAssertEqual(trainingWeekdays([3, 5]), [2, 4, 6], "zu wenige Wunschtage: Standardtage")
        XCTAssertEqual(trainingWeekdays([0, 9, 3, 3, 5, 7]), [3, 5, 7], "ungueltige und doppelte Werte fallen weg")
        XCTAssertEqual(trainingWeekdays([0, 8]), [2, 4, 6], "nichts Gueltiges uebrig: Standardtage")
        XCTAssertEqual(trainingWeekdays([1, 2, 4]), [2, 4, 1], "Sonntag zaehlt zuletzt: Mo, Mi, So")
    }

    // MARK: - Umsortierter Entwurf

    /// Im Builder-Entwurf verschobene Tage landen in genau dieser Reihenfolge auf den gewaehlten Wochentagen.
    func testAReorderedDraftIsPlacedOnTheChosenWeekdaysInDraftOrder() throws {
        let weekdays = [3, 5, 7]
        let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
            goal: .hypertrophy, enduranceModality: nil, totalDaysPerWeek: 3,
            sessionDurationMinutes: 45, experience: .intermediate, equipmentPreferences: []
        )
        let input = PlanGeneratorInput(
            selections: selections, equipmentPreferences: [], usesFixedWeekdays: true,
            fixedWeekdays: weekdays, trainingGoal: .hypertrophy
        )
        var draft = PlanDraft(generated: PlanGenerator.generate(from: input).days.map(\.spec))
        XCTAssertEqual(draft.days.count, 3)
        XCTAssertTrue(draft.moveDay(draft.days[2].id, toIndex: 0))
        let levels = Dictionary(uniqueKeysWithValues: draft.days.map { ($0.id, PlanLoadLevel.medium) })
        guard case let .ready(result) = PlanAdoptionReadiness.evaluate(draft: draft, loadLevels: levels, explanationKey: nil) else {
            return XCTFail("der umsortierte Entwurf muss uebernehmbar sein")
        }
        let plan = try XCTUnwrap(PlanGeneratorInstantiator.createPlan(
            from: input, result: result, for: makeUser(), generationSource: .planBuilder, in: context
        ))
        XCTAssertEqual(weekFindings(of: plan, training: weekdays, label: "umsortierter Entwurf"), [])
        let saved = PlanNavigator.sortByWeekdayMondayFirst(plan.days.filter { $0.type != .rest })
        XCTAssertEqual(saved.map(\.weekday), mondayFirst(weekdays))
        XCTAssertEqual(saved.map(\.name), draft.days.map(\.name), "Tage stehen in der Entwurfs-Reihenfolge auf den Wochentagen")
    }
}
#endif
