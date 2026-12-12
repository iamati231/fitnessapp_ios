#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// P0 Onboarding-Planempfehlung: der im Onboarding aus den Antworten erzeugte Plan (`OnboardingPlanRecommender`,
/// inkl. aktiver Erholungstage) landet EXAKT so im gespeicherten Plan, wie ihn die Empfehlungskarte zeigt - und
/// ueberlebt App-Start-Migrationen und "Neu rechnen" unveraendert. Derselbe Abschluss wie
/// `OnboardingView.finishOnboarding`: `PlanGeneratorInstantiator.createPlan(from: input, result: result, ...,
/// generationSource: .planBuilder, generatorGoal: input.trainingGoal)`.
///
/// Wie `PlanPreviewSaveConsistencyTests` werden alle Abweichungen je Code aggregiert (ein roter Lauf liefert die
/// vollstaendige Liste) und die Zaehler immer ausgegeben.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class OnboardingGeneratedPlanPersistenceTests: XCTestCase {

    // MARK: - Bausteine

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
        Shape(name: "Ohne Equipment", environment: .noEquipment, profile: profile([]), confirmed: true)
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

    private func makeUser(_ shape: Shape, track: ExperienceTrack, in context: ModelContext) -> UserBodyProfile {
        let user = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000), heightCm: 180, profile: .male,
            goalWeightKg: 80, environment: shape.environment
        )
        user.equipmentProfile = shape.profile
        user.equipmentProfileConfirmedComplete = shape.confirmed
        user.experienceTrack = track
        context.insert(user)
        return user
    }

    /// Die Eingabe der Empfehlung - dieselbe Struktur wie `OnboardingView.planRequest` (Antworten ohne Start-Check).
    private static func request(
        _ shape: Shape, _ goal: TrainingGoal, _ track: ExperienceTrack, days: Int
    ) -> OnboardingPlanRequest {
        OnboardingPlanRequest(
            goal: goal, track: track, days: days, environment: shape.environment,
            equipmentContext: EquipmentPlanningResolver.resolve(
                environment: shape.environment, individualProfile: shape.profile, confirmedComplete: shape.confirmed
            ),
            confirmedLegacyEquipment: shape.confirmed ? shape.profile.legacyEquipmentPreferences : [],
            enduranceModality: goal == .endurance || goal == .hybrid ? .running : nil
        )
    }

    private static func isRecoveryDay(_ day: TrainingDay) -> Bool {
        day.type == .custom && day.localizationKey == ActiveRecoveryDay.localizationKey
    }

    // MARK: - Vergleich Karte <-> gespeicherter Plan

    private func differences(
        plan: TrainingPlan, specs: [DaySpec], expectedWeekdays: Set<Int>
    ) -> [(code: String, detail: String)] {
        var found: [(code: String, detail: String)] = []
        if plan.days.count != 7 { found.append(("weekLength", "\(plan.days.count) statt 7 Tage")) }
        let saved = PlanNavigator.sortByWeekdayMondayFirst(plan.days.filter { $0.type != .rest })
        guard saved.count == specs.count else {
            found.append(("dayCount", "Karte \(specs.count) Tage, gespeichert \(saved.count)"))
            return found
        }
        if Set(saved.map(\.weekday)) != expectedWeekdays {
            found.append(("weekdays", "erwartet \(expectedWeekdays.sorted()), gespeichert \(saved.map(\.weekday).sorted())"))
        }
        for (day, spec) in zip(saved, specs.sorted { $0.sequenceIndex < $1.sequenceIndex }) {
            let label = "Tag \(spec.sequenceIndex) '\(spec.name)'"
            if day.name != spec.name { found.append(("dayName", "\(label) gespeichert als '\(day.name)'")) }
            if day.localizationKey != spec.localizationKey {
                found.append(("dayKey", "\(label): \(spec.localizationKey ?? "nil") -> \(day.localizationKey ?? "nil")"))
            }
            if day.type != spec.type { found.append(("dayType", "\(label): \(spec.type) -> \(day.type)")) }
            if day.timeFormat != spec.timeFormat || day.timeCapMinutes != spec.timeCapMinutes {
                found.append(("timeFormat", "\(label): Zeitformat weicht ab"))
            }
            if day.enduranceSportKind != spec.enduranceSportKind {
                found.append(("endurance", "\(label): Ausdauerart \(String(describing: spec.enduranceSportKind)) -> \(String(describing: day.enduranceSportKind))"))
            }
            // "Neu rechnen" ARCHIVIERT die alten Uebungen (`isArchived`), sie bleiben in `exercises` - der Plan des Nutzers
            // sind die aktiven (`TrainingDay.activeExercises`).
            let exercises = day.activeExercises.sorted { $0.orderIndex < $1.orderIndex }
            guard exercises.map(\.name) == spec.exercises.map(\.name) else {
                found.append(("exercises", "\(label): Karte \(spec.exercises.map(\.name)) -> gespeichert \(exercises.map(\.name))"))
                continue
            }
            for (exercise, exerciseSpec) in zip(exercises, spec.exercises)
            where exercise.sets != exerciseSpec.sets || exercise.repsMin != exerciseSpec.repsMin
                || exercise.repsMax != exerciseSpec.repsMax || exercise.restSeconds != exerciseSpec.restSeconds
                || exercise.targetRir != exerciseSpec.targetRir {
                found.append((
                    "prescription",
                    "\(label) '\(exercise.name)': \(exerciseSpec.sets)x\(exerciseSpec.repsMin)-\(exerciseSpec.repsMax)/\(exerciseSpec.restSeconds)s/RIR\(exerciseSpec.targetRir)"
                        + " -> \(exercise.sets)x\(exercise.repsMin)-\(exercise.repsMax)/\(exercise.restSeconds)s/RIR\(exercise.targetRir)"
                ))
            }
        }
        return found
    }

    // MARK: - Tests

    /// Alle Onboarding-Antworten, fuer die kein Katalogplan passt und der eigene Plan entsteht: Gym/Home-Gym/ohne
    /// Equipment x alle Ziele x Starter/Wiedereinsteiger/Erfahren x 1-7 Tage.
    func testGeneratedOnboardingPlansArePersistedExactlyAsRecommended() throws {
        var findings: [String: [String]] = [:]
        var builds = 0
        var withRecovery = 0
        for shape in Self.shapes {
            let context = try makeContext()
            for track in ExperienceTrack.allCases {
                let user = makeUser(shape, track: track, in: context)
                for goal in TrainingGoal.allCases {
                    for days in 1...7 {
                        let label = "\(shape.name) / \(goal) / \(track) / \(days)T"
                        guard case let .generated(generated) = OnboardingPlanRecommender.generate(
                            Self.request(shape, goal, track, days: days)
                        ) else { continue }
                        guard let plan = try PlanGeneratorInstantiator.createPlan(
                            from: generated.input, result: generated.result, for: user,
                            generationSource: .planBuilder, in: context, generatorGoal: generated.input.trainingGoal
                        ) else {
                            findings["noPlan", default: []].append(label); continue
                        }
                        builds += 1
                        let expectedWeekdays = Set(ProgramInstantiator.defaultWeekdays(for: generated.result.days.count))
                        for difference in differences(
                            plan: plan, specs: generated.result.days.map(\.spec), expectedWeekdays: expectedWeekdays
                        ) {
                            findings[difference.code, default: []].append("\(label): \(difference.detail)")
                        }
                        let savedRecovery = plan.days.filter(Self.isRecoveryDay).count
                        if savedRecovery != generated.recoveryDayCount {
                            findings["recoveryDays", default: []]
                                .append("\(label): Karte \(generated.recoveryDayCount) Erholungstage, gespeichert \(savedRecovery)")
                        }
                        if savedRecovery > 0 { withRecovery += 1 }
                        if plan.generatorInput?.activeRecoveryDays != generated.input.activeRecoveryDays {
                            findings["storedInput", default: []].append("\(label): gespeicherte Erholungstage weichen ab")
                        }
                        if plan.generatorInput?.selections != generated.input.selections {
                            findings["storedInput", default: []].append("\(label): gespeicherte Auswahl weicht ab")
                        }
                    }
                }
            }
        }
        let counts = findings.keys.sorted().map { "\($0)=\(findings[$0]!.count)" }.joined(separator: ", ")
        print("[OnboardingGeneratedPlanPersistence] \(builds) erzeugte Plaene geprueft (davon \(withRecovery) mit Erholungstagen), "
              + "Abweichungen: \(counts.isEmpty ? "keine" : counts)")
        XCTAssertGreaterThan(builds, 100, "Die Matrix muss tatsaechlich erzeugte Plaene speichern")
        XCTAssertGreaterThan(withRecovery, 20, "Plaene mit Erholungstagen muessen dabei sein (5-7 Tage)")
        let message = findings.keys.sorted().map { code in
            "\(code) (\(findings[code]!.count)x):\n  " + findings[code]!.prefix(4).joined(separator: "\n  ")
        }.joined(separator: "\n")
        XCTAssertTrue(findings.isEmpty, "Karte und gespeicherter Plan weichen ab:\n\(message)")
    }

    /// Produktionsreihenfolge: Plan anlegen -> App-Start-Migrationen -> "Neu rechnen". Die Erholungstage behalten ihren
    /// Systemnamen (kein eingefrorener `customName`), bleiben unveraendert und werden mitgerechnet.
    func testRecoveryDaysSurviveLaunchMigrationsAndRecalculate() throws {
        let shape = Self.shapes[0]
        let context = try makeContext()
        let user = makeUser(shape, track: .returner, in: context)
        try context.save()
        guard case let .generated(generated) = OnboardingPlanRecommender.generate(
            Self.request(shape, .hypertrophy, .returner, days: 6)
        ) else { return XCTFail("Muskelaufbau, 6 Tage, Wiedereinsteiger: erzeugter Plan erwartet") }
        XCTAssertEqual(generated.trainingDayCount, 3, "Wiedereinsteiger: drei harte Tage empfohlen (WeeklyLoadPolicy)")
        XCTAssertEqual(generated.recoveryDayCount, 3)

        let plan = try XCTUnwrap(PlanGeneratorInstantiator.createPlan(
            from: generated.input, result: generated.result, for: user,
            generationSource: .planBuilder, in: context, generatorGoal: generated.input.trainingGoal
        ))
        _ = LibrarySeeder.backfillPlanLocalizationKeysIfNeeded(in: context)
        _ = LibrarySeeder.backfillCustomNamesIfNeeded(in: context)
        _ = LibrarySeeder.restampLegacyGenerationFingerprintsIfNeeded(in: context)
        try context.save()

        let recoveryDays = plan.days.filter(Self.isRecoveryDay)
        XCTAssertEqual(recoveryDays.count, 3)
        for day in recoveryDays {
            XCTAssertNil(day.customName, "'\(day.name)' darf nicht als customName festgeschrieben werden")
            XCTAssertEqual(day.generationFingerprint, day.currentContentFingerprint)
        }

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 6, "alle sechs Tage (3 hart + 3 Erholung) werden neu geschrieben")
        XCTAssertEqual(summary.skippedDueToHistoryCount, 0)
        let expectedWeekdays = Set(ProgramInstantiator.defaultWeekdays(for: generated.result.days.count))
        let afterRecalc = differences(plan: plan, specs: generated.result.days.map(\.spec), expectedWeekdays: expectedWeekdays)
        XCTAssertTrue(
            afterRecalc.isEmpty,
            "nach \"Neu rechnen\" ist es weiterhin der Plan der Empfehlungskarte: " + afterRecalc.map { "\($0.code): \($0.detail)" }.joined(separator: "; ")
        )
        XCTAssertEqual(plan.generatorInput?.activeRecoveryDays, 3)
    }
}
#endif
