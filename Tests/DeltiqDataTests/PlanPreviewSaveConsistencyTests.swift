#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Phase 5 (#312, "Preview-/Save-Konsistenz"): was der Nutzer in der Vorschau sieht
/// und bestaetigt, muss EXAKT so im gespeicherten Plan landen - Tage, Titel,
/// Uebungen in Reihenfolge, Saetze/Wiederholungen/Pause/RIR, Wochentage.
///
/// Zwei Wege, beide ueber dieselben Einstiegspunkte wie die App:
///  - Builder (Onboarding-Ziel-Pfad + "Plan bauen"): `PlanGenerator.Result` ->
///    `PlanGeneratorInstantiator.createPlan` (mit und ohne `generatorGoal`, also mit
///    und ohne erneute Aufloesung durch `PlanSelectionResolver`).
///  - Katalog-Template: `PlanSelectionResolver.resolve(...).withBaselineSubstitution`
///    -> `ProgramInstantiator.instantiate(resolvedSelection:)` (OnboardingView.finish).
///
/// Wie `OnboardingPlanMatrixTests` werden ALLE Abweichungen je Code aggregiert (ein
/// roter Lauf liefert die vollstaendige Liste) und die Zaehler immer ausgegeben.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class PlanPreviewSaveConsistencyTests: XCTestCase {

    // MARK: - Szenario-Bausteine

    private struct Shape {
        let name: String
        let environment: EnvironmentType
        let profile: UserEquipmentProfile
        let confirmed: Bool
    }

    private static func profile(_ items: [EquipmentItem], counts: [EquipmentItem: Int] = [:]) -> UserEquipmentProfile {
        var profile = UserEquipmentProfile()
        for item in items { profile.availability[item] = .available }
        for (item, count) in counts { profile.counts[item] = count }
        profile.confirmRemainingAsUnavailable()
        return profile
    }

    private static let shapes: [Shape] = [
        Shape(name: "Gym (Standardannahme)", environment: .gym, profile: UserEquipmentProfile(), confirmed: false),
        Shape(
            name: "Home-Gym KH+KB", environment: .homeGym,
            profile: profile([.dumbbell, .kettlebell], counts: [.dumbbell: 2, .kettlebell: 1]), confirmed: true
        ),
        Shape(name: "Ohne Equipment", environment: .noEquipment, profile: profile([]), confirmed: true),
        Shape(name: "Gym nur Maschinen", environment: .gym, profile: profile([.machineStation]), confirmed: true),
    ]

    /// Der Container muss die Kontexte ueberleben (SwiftData-Vorgabe) - deshalb bis `tearDown` gehalten.
    private var containers: [ModelContainer] = []

    override func tearDownWithError() throws { containers = [] }

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(AppSchema.types), configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        containers.append(container)
        return container.mainContext
    }

    private func makeUser(_ shape: Shape, in context: ModelContext) -> UserBodyProfile {
        let user = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000), heightCm: 180, profile: .male,
            goalWeightKg: 80, environment: shape.environment
        )
        user.equipmentProfile = shape.profile
        user.equipmentProfileConfirmedComplete = shape.confirmed
        user.experienceTrack = .experienced
        context.insert(user)
        return user
    }

    // MARK: - Vergleich Vorschau <-> gespeicherter Plan

    private func differences(
        plan: TrainingPlan, specs: [DaySpec], expectedWeekdays: Set<Int>
    ) -> [(code: String, detail: String)] {
        var found: [(code: String, detail: String)] = []
        if plan.days.count != 7 { found.append(("weekLength", "\(plan.days.count) statt 7 Tage")) }
        let saved = PlanNavigator.sortByWeekdayMondayFirst(plan.days.filter { $0.type != .rest })
        guard saved.count == specs.count else {
            found.append(("dayCount", "Vorschau \(specs.count) Tage, gespeichert \(saved.count)"))
            return found
        }
        if Set(saved.map(\.weekday)) != expectedWeekdays {
            found.append(("weekdays", "erwartet \(expectedWeekdays.sorted()), gespeichert \(saved.map(\.weekday).sorted())"))
        }
        let specsBySequence = specs.sorted { $0.sequenceIndex < $1.sequenceIndex }
        for (day, spec) in zip(saved, specsBySequence) {
            let label = "Tag \(spec.sequenceIndex) '\(spec.name)'"
            if day.name != spec.name { found.append(("dayName", "\(label) gespeichert als '\(day.name)'")) }
            if day.localizationKey != spec.localizationKey {
                found.append(("dayKey", "\(label): \(spec.localizationKey ?? "nil") -> \(day.localizationKey ?? "nil")"))
            }
            if day.type != spec.type { found.append(("dayType", "\(label): \(spec.type) -> \(day.type)")) }
            if day.timeFormat != spec.timeFormat || day.timeCapMinutes != spec.timeCapMinutes
                || day.circuitRounds != spec.circuitRounds || day.circuitRestSeconds != spec.circuitRestSeconds
                || day.circuitMode != spec.circuitMode {
                found.append(("timeFormat", "\(label): Zeitformat/Zirkel-Felder weichen ab"))
            }
            if day.enduranceSportKind != spec.enduranceSportKind
                || day.enduranceWarmupDurationSeconds != spec.enduranceWarmupDurationSeconds
                || day.enduranceCooldownDurationSeconds != spec.enduranceCooldownDurationSeconds
                || day.enduranceIntervalRounds != spec.enduranceIntervalRounds
                || day.enduranceWorkDurationSeconds != spec.enduranceWorkDurationSeconds
                || day.enduranceWorkDistanceKm != spec.enduranceWorkDistanceKm
                || day.enduranceRestDurationSeconds != spec.enduranceRestDurationSeconds {
                found.append(("endurance", "\(label): Ausdauer-Felder weichen ab"))
            }
            let exercises = day.exercises.sorted { $0.orderIndex < $1.orderIndex }
            guard exercises.map(\.name) == spec.exercises.map(\.name) else {
                found.append(("exercises", "\(label): Vorschau \(spec.exercises.map(\.name)) -> gespeichert \(exercises.map(\.name))"))
                continue
            }
            for (exercise, exerciseSpec) in zip(exercises, spec.exercises) {
                if exercise.sets != exerciseSpec.sets || exercise.repsMin != exerciseSpec.repsMin
                    || exercise.repsMax != exerciseSpec.repsMax || exercise.restSeconds != exerciseSpec.restSeconds
                    || exercise.targetRir != exerciseSpec.targetRir {
                    found.append((
                        "prescription",
                        "\(label) '\(exercise.name)': \(exerciseSpec.sets)x\(exerciseSpec.repsMin)-\(exerciseSpec.repsMax)/\(exerciseSpec.restSeconds)s/RIR\(exerciseSpec.targetRir)"
                            + " -> \(exercise.sets)x\(exercise.repsMin)-\(exercise.repsMax)/\(exercise.restSeconds)s/RIR\(exercise.targetRir)"
                    ))
                }
                // Phase 5: Sekunden oder Wiederholungen - die Einheit der Vorschau-Vorgabe steht so im Plan.
                if exercise.isTimeBased != exerciseSpec.isTimeBased {
                    found.append((
                        "unit",
                        "\(label) '\(exercise.name)': \(exerciseSpec.isTimeBased ? "Sek." : "Wdh.") -> \(exercise.isTimeBased ? "Sek." : "Wdh.")"
                    ))
                }
                if exercise.isCardio != exerciseSpec.isCardio
                    || exercise.targetDistanceKm != exerciseSpec.targetDistanceKm
                    || exercise.targetDurationMinutes != exerciseSpec.targetDurationMinutes
                    || exercise.role != exerciseSpec.role {
                    found.append(("cardioFields", "\(label) '\(exercise.name)': Cardio-/Rollen-Felder weichen ab"))
                }
            }
        }
        return found
    }

    private func report(_ title: String, builds: Int, findings: [String: [String]]) {
        let counts = findings.keys.sorted().map { "\($0)=\(findings[$0]!.count)" }.joined(separator: ", ")
        print("[PlanPreviewSaveConsistency] \(title): \(builds) Plaene geprueft, Abweichungen: \(counts.isEmpty ? "keine" : counts)")
        XCTAssertGreaterThan(builds, 100, "Die Matrix muss tatsaechlich Plaene erzeugen")
        let message = findings.keys.sorted().map { code in
            "\(code) (\(findings[code]!.count)x):\n  " + findings[code]!.prefix(4).joined(separator: "\n  ")
        }.joined(separator: "\n")
        XCTAssertTrue(findings.isEmpty, "Vorschau und gespeicherter Plan weichen ab:\n\(message)")
    }

    // MARK: - Builder-Pfad

    func testBuilderPlansArePersistedExactlyAsPreviewed() throws {
        var findings: [String: [String]] = [:]
        var builds = 0
        for shape in Self.shapes {
            let context = try makeContext()
            let user = makeUser(shape, in: context)
            let planning = EquipmentPlanningResolver.resolve(
                environment: shape.environment, individualProfile: shape.profile, confirmedComplete: shape.confirmed
            )
            let preferences = planning.builderEquipmentPreferences
            for goal in TrainingGoal.allCases {
                let modality: EnduranceModality? = goal == .endurance || goal == .hybrid ? .running : nil
                for days in 1...7 {
                    let weekdayVariants: [[Int]?] = [nil, Array(([1] + Array(2...7)).prefix(days))]
                    for fixedWeekdays in weekdayVariants {
                        let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
                            goal: goal, enduranceModality: modality, totalDaysPerWeek: days,
                            sessionDurationMinutes: 45, experience: .intermediate, equipmentPreferences: preferences
                        )
                        let input = PlanGeneratorInput(
                            selections: selections, equipmentPreferences: preferences,
                            usesFixedWeekdays: fixedWeekdays != nil, fixedWeekdays: fixedWeekdays ?? [],
                            trainingGoal: goal, equipmentProfile: planning.effectiveProfile, experienceTrack: .experienced
                        )
                        let result = PlanGenerator.generate(from: input)
                        guard !result.days.isEmpty else { continue }
                        let expectedWeekdays = Set(fixedWeekdays ?? ProgramInstantiator.defaultWeekdays(for: result.days.count))
                        for generatorGoal in [goal, nil] as [TrainingGoal?] {
                            let path = generatorGoal == nil ? "ohneResolver" : "mitResolver"
                            let label = "\(shape.name) / \(goal) / \(days)T / feste Wochentage=\(fixedWeekdays != nil) / \(path)"
                            guard let plan = try PlanGeneratorInstantiator.createPlan(
                                from: input, result: result, for: user, generationSource: .planBuilder,
                                in: context, generatorGoal: generatorGoal
                            ) else {
                                findings["noPlan", default: []].append(label); continue
                            }
                            builds += 1
                            for difference in differences(plan: plan, specs: result.days.map(\.spec), expectedWeekdays: expectedWeekdays) {
                                findings[difference.code, default: []].append("\(label): \(difference.detail)")
                            }
                            if plan.generatorInput?.selections != input.selections {
                                findings["storedInput", default: []].append("\(label): gespeicherte Auswahl weicht ab")
                            }
                        }
                    }
                }
            }
        }
        report("Builder", builds: builds, findings: findings)
    }

    // MARK: - Template-Pfad

    func testTemplatePlansArePersistedExactlyAsPreviewed() throws {
        var findings: [String: [String]] = [:]
        var builds = 0
        let bandVariants: [(name: String, bands: BaselineBands)] = [
            ("ohneTest(conservative)", .conservative),
            ("veryLow", BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: .veryLow)),
        ]
        for shape in Self.shapes {
            let context = try makeContext()
            let planning = EquipmentPlanningResolver.resolve(
                environment: shape.environment, individualProfile: shape.profile, confirmedComplete: shape.confirmed
            )
            for template in ProgramTemplates.all {
                for goal in [TrainingGoal.hypertrophy, .weightLoss] {
                    for variant in bandVariants {
                        // Exakt OnboardingView.finishOnboarding: Resolver + Baseline-Substitution,
                        // dann Instanziierung der freigegebenen Auswahl OHNE erneute Baseline.
                        let selection = PlanSelectionResolver.resolve(
                            template: template, profile: planning.effectiveProfile,
                            context: SubstitutionContext(goal: goal, experienceTrack: .experienced)
                        ).withBaselineSubstitution(bands: variant.bands)
                        let plan = ProgramInstantiator.instantiate(
                            template, in: context, selectedWeekdays: nil, resolvedSelection: selection, baselineBands: nil
                        )
                        builds += 1
                        let label = "\(shape.name) / \(template.id) / \(goal) / \(variant.name)"
                        let expected = Set(ProgramInstantiator.defaultWeekdays(for: template.daysPerWeek))
                        for difference in differences(plan: plan, specs: selection.days, expectedWeekdays: expected) {
                            findings[difference.code, default: []].append("\(label): \(difference.detail)")
                        }
                    }
                }
            }
        }
        report("Template", builds: builds, findings: findings)
    }
}
#endif
