#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Phase 5 (#312, "Neuberechnung" + "bestehende gespeicherte Trainingsplaene"): Regressionen aus
/// dem Audit des Wizard-Plan-Lebenszyklus. Jeder Test bildet die Produktionsreihenfolge nach
/// (Plan bauen -> App-Start-Migrationen aus `RootView` -> "Neu rechnen"), weil die Fehler genau
/// an den Nahtstellen zwischen diesen Schritten sassen — die Einzelschritte waren je fuer sich
/// getestet.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class GeneratedPlanRecalcRegressionTests: XCTestCase {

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

    private func input(_ kind: TrainingTypeKind, days: Int) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: kind, daysPerWeek: days, sessionDurationMinutes: 45, experience: .intermediate
            )],
            equipmentPreferences: [],
            usesFixedWeekdays: false
        )
    }

    private func buildPlan(
        _ kind: TrainingTypeKind = .barbell, days: Int = 3, profile: UserEquipmentProfile = UserEquipmentProfile()
    ) throws -> TrainingPlan {
        try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: input(kind, days: days), in: context, environment: .gym, equipmentProfile: profile
        ))
    }

    private func workoutDays(of plan: TrainingPlan) -> [TrainingDay] {
        plan.days.filter { $0.type != .rest }
    }

    /// App-Start-Migrationen in der Reihenfolge aus `RootView`.
    private func runLaunchMigrations() throws {
        _ = LibrarySeeder.backfillPlanLocalizationKeysIfNeeded(in: context)
        _ = LibrarySeeder.backfillCustomNamesIfNeeded(in: context)
        _ = LibrarySeeder.restampLegacyGenerationFingerprintsIfNeeded(in: context)
        try context.save()
    }

    // MARK: - App-Start-Backfill darf Wizard-Namen nicht einfrieren

    /// Vor dem Fix schrieb `backfillCustomNamesIfNeeded` beim naechsten Start `customName = name`
    /// auf jeden Wizard-Tag (Template-Origin unbekannt -> "Custom"): EN/TR sahen dauerhaft den
    /// deutschen Namen, und weil `customName` im Fingerprint steckt, galt jeder Tag als editiert.
    func testLaunchMigrationsKeepGeneratedPlanAndDayNamesSystemOwned() throws {
        let plan = try buildPlan()
        try runLaunchMigrations()

        XCTAssertNil(plan.customName, "der Wizard-Planname ist ein System-Default, keine Umbenennung")
        XCTAssertEqual(plan.localizationKey, TrainingPlan.generatedPlanLocalizationKey)
        let days = workoutDays(of: plan)
        XCTAssertEqual(days.count, 3)
        for day in days {
            XCTAssertNil(day.customName, "'\(day.name)' darf nicht als customName festgeschrieben werden")
            XCTAssertEqual(day.generationFingerprint, day.currentContentFingerprint)
        }
    }

    func testRecalculateStillRewritesEveryWizardDayAfterLaunchMigrations() throws {
        let plan = try buildPlan()
        try runLaunchMigrations()

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 3,
                       "nach dem App-Start muss \"Neu rechnen\" unveraenderte Wizard-Tage weiterhin neu schreiben")
        XCTAssertEqual(summary.skippedDueToHistoryCount, 0)
    }

    /// Altbestand: Plaene, die der fruehere Backfill bereits eingefroren hat (`customName == name`,
    /// kein Plan-Katalogschluessel) werden verlustfrei zurueckgebaut.
    func testLaunchMigrationsUnfreezeNamesFrozenByEarlierLaunches() throws {
        let plan = try buildPlan()
        plan.localizationKey = nil
        plan.customName = plan.name
        for day in workoutDays(of: plan) { day.customName = day.name }
        try context.save()

        try runLaunchMigrations()

        XCTAssertEqual(plan.localizationKey, TrainingPlan.generatedPlanLocalizationKey)
        XCTAssertNil(plan.customName)
        for day in workoutDays(of: plan) {
            XCTAssertNil(day.customName)
            XCTAssertEqual(day.generationFingerprint, day.currentContentFingerprint,
                           "nach dem Entfrieren muss der Stempel wieder zum Live-Inhalt passen")
        }
        XCTAssertEqual(try PlanGeneratorInstantiator.recalculate(plan, in: context).rewrittenCount, 3)
    }

    /// Eine ECHTE Umbenennung (Plan wie Tag) bleibt erhalten, und der umbenannte Tag gilt
    /// weiterhin als vom Nutzer bearbeitet.
    func testLaunchMigrationsKeepRealUserRenames() throws {
        let plan = try buildPlan()
        let days = workoutDays(of: plan)
        days[0].customName = "Mein Brusttag"
        plan.customName = "Mein Plan"
        try runLaunchMigrations()

        XCTAssertEqual(days[0].customName, "Mein Brusttag")
        XCTAssertEqual(plan.customName, "Mein Plan")
        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 2, "der umbenannte Tag bleibt unangetastet")
    }

    // MARK: - Fingerprint-Formel vor #227

    /// Pinnt beide Formeln gegen eine unabhaengig geschriebene Feldliste: die Legacy-Variante
    /// muss EXAKT die Formel vor 16fd3188 sein (sonst findet die Migration keinen Treffer), die
    /// aktuelle darf sich nicht versehentlich aendern (sonst gelten alle Stempel als alt).
    func testFingerprintFormulasMatchTheirFieldLists() throws {
        let day = TrainingDay(name: "Test", weekday: 1, type: .fullBody)
        context.insert(day)
        let exercise = Exercise(name: "Kniebeugen", sets: 3, day: day)
        exercise.repsMin = 8
        exercise.repsMax = 12
        exercise.restSeconds = 90
        exercise.targetRir = 2
        exercise.orderIndex = 0
        exercise.isCompound = true
        exercise.smartProgressionEnabled = false
        exercise.progressionStep = 5
        context.insert(exercise)

        let tail = "#-#-#-#1#fullBody#-|-|-#-|-|-|-|-|-|-"
        XCTAssertEqual(day.legacyContentFingerprintBeforeExerciseEditorFields,
                       "Kniebeugen|-|0|3|8|12|90|2.0|-|-|-|-" + tail)
        XCTAssertEqual(day.currentContentFingerprint,
                       "Kniebeugen|-|0|3|8|12|90|2.0|-|-|-|-|true|false|5.0|-" + tail)
    }

    /// Vor 2026-11-29 gestempelte Plaene: ohne Umstempeln sieht "Neu rechnen" jeden Tag als
    /// editiert und meldet still "nichts umgeschrieben".
    func testRestampMakesPreEditorFieldPlansRecalculableAgain() throws {
        let plan = try buildPlan()
        for day in workoutDays(of: plan) {
            day.generationFingerprint = day.legacyContentFingerprintBeforeExerciseEditorFields
            XCTAssertNotEqual(day.generationFingerprint, day.currentContentFingerprint, "Testvoraussetzung")
        }
        XCTAssertEqual(try PlanGeneratorInstantiator.recalculate(plan, in: context).rewrittenCount, 0,
                       "Ausgangslage des Fehlers: alle Tage gelten als editiert")

        XCTAssertEqual(LibrarySeeder.restampLegacyGenerationFingerprintsIfNeeded(in: context), 3)
        XCTAssertEqual(LibrarySeeder.restampLegacyGenerationFingerprintsIfNeeded(in: context), 0, "idempotent")
        XCTAssertEqual(try PlanGeneratorInstantiator.recalculate(plan, in: context).rewrittenCount, 3)
    }

    /// Ein Tag, den der Nutzer nach der Erzeugung editiert hat, passt auf KEINE der beiden
    /// Formeln und bleibt "editiert" — die Migration darf nie Nutzer-Aenderungen freigeben.
    func testRestampLeavesRealUserEditsAsEdited() throws {
        let plan = try buildPlan()
        let days = workoutDays(of: plan)
        for day in days { day.generationFingerprint = day.legacyContentFingerprintBeforeExerciseEditorFields }
        let edited = days[0]
        edited.activeExercises.first?.sets += 1

        XCTAssertEqual(LibrarySeeder.restampLegacyGenerationFingerprintsIfNeeded(in: context), 2)
        XCTAssertNotEqual(edited.generationFingerprint, edited.currentContentFingerprint)
        XCTAssertEqual(try PlanGeneratorInstantiator.recalculate(plan, in: context).rewrittenCount, 2)
    }

    // MARK: - Neuberechnung mit unveraendertem Equipment-Profil

    /// `PlanEditorView` uebergibt IMMER das aktuelle globale Profil. Vor dem Fix leitete
    /// `withEquipmentProfile` damit `kind`/`equipmentPool` jeder Selection neu ab — auch bei
    /// unveraendertem Profil: ein bewusst als Koerpergewicht gebauter Plan eines Gym-Nutzers
    /// wurde beim ersten "Neu rechnen" zum Langhantelplan, dauerhaft (generatorInput wird
    /// ueberschrieben).
    func testRecalculateWithUnchangedProfileKeepsTheChosenTrainingKind() throws {
        var gymProfile = UserEquipmentProfile()
        for item in EquipmentItem.allCases {
            gymProfile.availability[item] = .available
            if item.supportsCount { gymProfile.counts[item] = 2 }
        }
        let plan = try buildPlan(.bodyweight, days: 3, profile: gymProfile)
        let selectionsBefore = try XCTUnwrap(plan.generatorInput).selections

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context, equipmentProfile: gymProfile)

        XCTAssertEqual(summary.rewrittenCount, 3)
        XCTAssertEqual(try XCTUnwrap(plan.generatorInput).selections, selectionsBefore,
                       "ohne Profilwechsel darf die gewaehlte Trainingsart nicht neu abgeleitet werden")
        let categories = Set(workoutDays(of: plan).flatMap { $0.activeExercises }.compactMap { exercise in
            ExerciseLibraryData.all.first { $0.name == exercise.name }?.equipment
        })
        XCTAssertEqual(categories, [.bodyweight], "der Koerpergewichtsplan darf kein Studio-Equipment bekommen")
    }

    // MARK: - Preview-/Save-Konsistenz ueber den Plan-Entwurf

    /// Der Wizard speichert nicht die rohe Generator-Ausgabe, sondern den Weg Generator ->
    /// `PlanDraft` -> `PlanDraftResultAdapter` -> `build(result:)`. `DraftDay` spiegelte die
    /// tagesweiten Ausdauer-Felder nicht - jeder so gespeicherte Cardio-Tag verlor seine Sportart.
    func testCardioDaysKeepTheirSportKindOnTheWizardPathThroughThePlanDraft() throws {
        let planInput = input(.running, days: 3)
        let generated = PlanGenerator.generate(from: planInput)
        XCTAssertTrue(generated.days.allSatisfy { $0.spec.enduranceSportKind == .running },
                      "Voraussetzung: der Generator setzt die Sportart auf jedem Lauftag")

        let draft = PlanDraft(generated: generated.days.map(\.spec))
        let sorted = generated.days.sorted { $0.spec.sequenceIndex < $1.spec.sequenceIndex }
        let levels = Dictionary(uniqueKeysWithValues: zip(draft.days, sorted).map { ($0.id, $1.loadLevel) })
        let result = try XCTUnwrap(
            try PlanDraftResultAdapter.makeResult(from: draft, loadLevels: levels, explanationKey: generated.explanationKey)
        )

        let plan = try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: planInput, in: context, environment: .gym, equipmentProfile: UserEquipmentProfile(), result: result
        ))
        let days = workoutDays(of: plan)
        XCTAssertEqual(days.count, 3)
        XCTAssertTrue(days.allSatisfy { $0.enduranceSportKind == .running },
                      "die Sportart eines Cardio-Tages muss den Weg ueber den Entwurf ueberleben")
    }

    // MARK: - Audit A3: Wizard-Anpassungen ueberleben "Neu rechnen"

    /// Wizard-Weg: Generator -> `PlanDraft` -> (Nutzer-Edit) -> `PlanDraftResultAdapter` -> `build(result:)`.
    private func adoptViaDraft(_ planInput: PlanGeneratorInput, edit: (inout PlanDraft) -> Void = { _ in }) throws -> TrainingPlan {
        let generated = PlanGenerator.generate(from: planInput)
        var draft = PlanDraft(generated: generated.days.map(\.spec))
        edit(&draft)
        let sorted = generated.days.sorted { $0.spec.sequenceIndex < $1.spec.sequenceIndex }
        let levels = Dictionary(uniqueKeysWithValues: zip(draft.days, sorted).map { ($0.id, $1.loadLevel) })
        let result = try XCTUnwrap(
            try PlanDraftResultAdapter.makeResult(from: draft, loadLevels: levels, explanationKey: nil)
        )
        return try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: planInput, in: context, environment: .gym, equipmentProfile: UserEquipmentProfile(), result: result
        ))
    }

    func testAnUneditedDraftAdoptionStaysFullyRecalculable() throws {
        let plan = try adoptViaDraft(input(.barbell, days: 3))
        XCTAssertTrue(workoutDays(of: plan).allSatisfy { $0.generationFingerprint != nil })
        XCTAssertEqual(try PlanGeneratorInstantiator.recalculate(plan, in: context).rewrittenCount, 3)
    }

    func testAnExerciseSwapMadeInTheWizardSurvivesRecalculate() throws {
        let swapped = ExerciseSpec(name: "Wizard-Test-Uebung", sets: 3, repsMin: 8, repsMax: 10, restSeconds: 90)
        let plan = try adoptViaDraft(input(.barbell, days: 3)) { draft in
            let first = draft.days[0]
            draft.replaceExercise(dayID: first.id, exerciseID: first.exercises[0].id, with: swapped)
        }
        let customised = try XCTUnwrap(workoutDays(of: plan).first { $0.exercises.contains { $0.name == "Wizard-Test-Uebung" } })
        XCTAssertNil(customised.generationFingerprint, "ein im Wizard veraenderter Tag ist ein User-Edit")
        XCTAssertEqual(workoutDays(of: plan).filter { $0.generationFingerprint != nil }.count, 2)

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 2, "nur die unveraenderten Tage werden neu geschrieben")
        XCTAssertTrue(customised.activeExercises.contains { $0.name == "Wizard-Test-Uebung" },
                      "\"Neu rechnen\" darf die Wizard-Anpassung nicht zuruecksetzen")
    }

    func testDaysMovedInTheWizardKeepTheirOrderOnRecalculate() throws {
        let planInput = input(.barbell, days: 3)
        let generated = PlanGenerator.generate(from: planInput).days.sorted { $0.spec.sequenceIndex < $1.spec.sequenceIndex }
        let plan = try adoptViaDraft(planInput) { draft in
            draft.moveDay(draft.days[1].id, toIndex: 2) // Tag 2 und 3 tauschen
        }
        let namesBefore = PlanNavigator.sortByWeekdayMondayFirst(workoutDays(of: plan)).map(\.name)
        XCTAssertEqual(namesBefore, [generated[0].spec.name, generated[2].spec.name, generated[1].spec.name])

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 1, "nur der unverschobene Tag 1 ist noch unangetastet")
        XCTAssertEqual(PlanNavigator.sortByWeekdayMondayFirst(workoutDays(of: plan)).map(\.name), namesBefore)
    }

    // MARK: - Audit A4: Neu rechnen frischt Baseline und Track auf

    func testRecalculateRefreshesBaselineAndTrackAndStoresThem() throws {
        let plan = try buildPlan()
        XCTAssertNil(plan.generatorInput?.baselineBands)
        let bands = BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .unknown)

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context, baselineBands: bands, experienceTrack: .returner)

        XCTAssertEqual(summary.rewrittenCount, 3)
        XCTAssertEqual(plan.generatorInput?.baselineBands, bands, "der neue Start-Check muss dauerhaft im Plan stehen")
        XCTAssertEqual(plan.generatorInput?.experienceTrack, .returner)
    }

    func testRecalculateWithoutNewStateKeepsTheStoredBaselineAndTrack() throws {
        let stored = PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .intermediate)],
            equipmentPreferences: [], usesFixedWeekdays: false,
            baselineBands: .conservative, experienceTrack: .experienced
        )
        let plan = try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: stored, in: context, environment: .gym, equipmentProfile: UserEquipmentProfile()
        ))

        try PlanGeneratorInstantiator.recalculate(plan, in: context)

        XCTAssertEqual(plan.generatorInput?.baselineBands, .conservative, "kein neuer Check -> der gespeicherte Stand bleibt")
        XCTAssertEqual(plan.generatorInput?.experienceTrack, .experienced)
    }

    // MARK: - Schwerpunkt bleibt im gespeicherten Input

    /// `build` hielt das Profil fest, indem es den Input feldweise neu aufbaute, und liess dabei den Schwerpunkt weg.
    /// Der Zweig laeuft nur bei vollstaendig entschiedenem Profil - das leere Profil der anderen Tests trifft ihn nie.
    func testBuildWithADecidedProfileKeepsTheTrainingFocusInTheStoredInput() throws {
        var profile = UserEquipmentProfile.gymFull
        profile.confirmRemainingAsUnavailable()
        let planInput = PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .intermediate)],
            equipmentPreferences: [.barbell], usesFixedWeekdays: false, trainingFocus: .lowerBody
        )

        let plan = try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: planInput, in: context, environment: .gym, equipmentProfile: profile
        ))

        XCTAssertEqual(plan.generatorInput?.equipmentProfile, profile, "Voraussetzung: das entschiedene Profil wurde festgehalten")
        XCTAssertEqual(plan.generatorInput?.trainingFocus, .lowerBody)
    }

    // MARK: - Audit A7: ueberzaehlige Wunsch-Wochentage

    func testSurplusFixedWeekdaysKeepTheFirstChosenDaysInsteadOfFallingBackToDefaults() throws {
        // Di, Do, Sa, So fuer einen Plan mit drei Trainingstagen (Apple-Kalender: 1 = So ... 7 = Sa).
        let planInput = PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 45, experience: .intermediate)],
            equipmentPreferences: [], usesFixedWeekdays: true, fixedWeekdays: [3, 5, 7, 1]
        )
        let plan = try XCTUnwrap(PlanGeneratorInstantiator.build(
            from: planInput, in: context, environment: .gym, equipmentProfile: UserEquipmentProfile()
        ))
        XCTAssertEqual(Set(workoutDays(of: plan).map(\.weekday)), [3, 5, 7])
    }

    // MARK: - Audit A8: nicht lesbare Vorgabe

    func testAnUnreadableGeneratorInputFailsVisiblyInsteadOfDoingNothing() throws {
        let plan = try buildPlan()
        plan.generatorInputRaw = "{ not json"
        XCTAssertTrue(plan.hasUnreadableGeneratorInput)
        XCTAssertThrowsError(try PlanGeneratorInstantiator.recalculate(plan, in: context)) { error in
            XCTAssertEqual(error as? PlanGeneratorInstantiator.RecalculateError, .inputUnreadable)
        }
    }

    func testAPlanWithoutGeneratorInputIsNotReportedAsUnreadable() throws {
        let plan = TrainingPlan(name: "Manuell")
        context.insert(plan)
        XCTAssertFalse(plan.hasUnreadableGeneratorInput)
        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 0)
    }
}
#endif
