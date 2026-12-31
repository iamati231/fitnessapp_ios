#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Integration tests for `PlanGeneratorInstantiator` (README 2.20 "Plan
/// bauen") against a real in-memory `ModelContainer`. `build`/`recalculate`
/// mutate a live SwiftData object graph and are order/identity-sensitive —
/// pure generator logic (day content, ordering, load levels) is covered by
/// `PlanGeneratorTests` in DeltiqCoreTests; these tests only verify the
/// SwiftData boundary: fingerprinting, stable day identity across edits, and
/// archived-exercise preservation.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class PlanGeneratorInstantiatorTests: XCTestCase {

    var container: ModelContainer!

    override func setUpWithError() throws {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: config)
    }

    override func tearDownWithError() throws {
        container = nil
        // Nachbesserung (P2.3-Review, Punkt 1): DI-Seam ist ein STATISCHER
        // Override auf dem Typ, nicht Instanz-State — muss nach jedem Test
        // zurueckgesetzt werden, sonst "leakt" ein in einem Test gesetzter
        // Mock in alle nachfolgenden Tests dieser (oder einer anderen)
        // Testklasse.
        PlanGeneratorInstantiator.fetchAllSessionsOverrideForTesting = nil
        // Nachbesserung (Task #197): gleicher Grund wie oben - statischer
        // Override, muss nach jedem Test zurueckgesetzt werden.
        PlanGeneratorInstantiator.saveOverrideForTesting = nil
        PlanGeneratorInstantiator.fetchActivePlansOverrideForTesting = nil
        // Nachbesserung (zweite Korrekturrunde): gleicher Grund wie oben - statischer Override.
        PlanGeneratorInstantiator.rebindOverrideForTesting = nil
    }

    private var context: ModelContext { container.mainContext }

    private func selection(
        _ kind: TrainingTypeKind,
        days: Int,
        minutes: Int = 45,
        experience: DifficultyLevel = .intermediate
    ) -> PlanGeneratorTypeSelection {
        PlanGeneratorTypeSelection(kind: kind, daysPerWeek: days, sessionDurationMinutes: minutes, experience: experience)
    }

    private func input(_ selections: [PlanGeneratorTypeSelection]) -> PlanGeneratorInput {
        PlanGeneratorInput(selections: selections, equipmentPreferences: [], usesFixedWeekdays: false)
    }

    /// Audit-Korrektur P2.1: `environment`/`equipmentProfile` sind auf
    /// `PlanGeneratorInstantiator.build` bewusst Pflichtparameter ohne
    /// Default (siehe dortige Dokumentation — kein versteckter Default soll
    /// den gerade behobenen `.gym`-Hardcode durch einen anderen ersetzen).
    /// Dieser Test-Wrapper traegt NUR einen neutralen Testwert fuer die
    /// Mehrheit der Tests hier nach, denen Trainingsort/Equipment
    /// gleichgueltig ist (sie pruefen Fingerprinting/Sequencing/Recalculate).
    /// Die environment-/equipment-spezifischen Tests weiter unten rufen
    /// `PlanGeneratorInstantiator.build` direkt mit expliziten Werten auf.
    @discardableResult
    private func buildPlan(
        from input: PlanGeneratorInput,
        environment: EnvironmentType = .gym,
        equipmentProfile: UserEquipmentProfile = UserEquipmentProfile(),
        result precomputed: PlanGenerator.Result? = nil,
        generationSource: GenerationSource = .manual,
        generatorGoal: TrainingGoal? = nil
    ) throws -> TrainingPlan? {
        try PlanGeneratorInstantiator.build(
            from: input, in: context,
            environment: environment, equipmentProfile: equipmentProfile,
            result: precomputed, generationSource: generationSource,
            generatorGoal: generatorGoal
        )
    }

    // MARK: - build()

    func testBuildStampsFingerprintAndSequenceIndexOnEveryWorkoutDay() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 3)])))
        let workoutDays = plan.days.filter { $0.type != .rest }
        XCTAssertEqual(workoutDays.count, 3)
        for day in workoutDays {
            XCTAssertNotNil(day.generationFingerprint)
            XCTAssertNotNil(day.generatorSequenceIndex)
            XCTAssertEqual(day.generationFingerprint, day.currentContentFingerprint)
        }
        let sequenceIndices = Set(workoutDays.compactMap(\.generatorSequenceIndex))
        XCTAssertEqual(sequenceIndices, [1, 2, 3], "jeder Tag muss einen eigenen, eindeutigen sequenceIndex bekommen")
    }

    func testBuildReturnsNilWhenGeneratorProducesNoDays() throws {
        // Kein Selections-Eintrag -> PlanGenerator.generate liefert leer.
        XCTAssertNil(try buildPlan(from: input([])))
    }

    // Handoff "Lauf-Coaching - Machbarkeits-Check": generationSource wird
    // an den frisch instanziierten Plan durchgereicht - CardioFeasibility-
    // CardModel.accept()/.acceptCustom() verlassen sich darauf, dass der so
    // gebaute Plan spaeter als .cardioCoach erkennbar ist. Ohne expliziten
    // Parameter bleibt es beim Default .manual (bestehendes Verhalten aller
    // anderen Tests in dieser Datei).
    func testBuildStampsExplicitGenerationSource() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.running, days: 2)]), generationSource: .cardioCoach
        ))
        XCTAssertEqual(plan.generationSource, .cardioCoach)
    }

    func testBuildDefaultsGenerationSourceToManual() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        XCTAssertEqual(plan.generationSource, .manual)
    }

    /// Nur Langhantel, Anfaenger: die Grunduebungen fuellen die Luecken (`PlanGenerator.barbellBasicNames`). Der
    /// Speicherweg der App (mit `generatorGoal`) uebernimmt sie samt Dosis wie in der Vorschau.
    func testBuildKeepsTheBasicsOfABarbellOnlyBeginnerPlanAsPreviewed() throws {
        let barbellInput = PlanGeneratorInput(
            selections: [selection(.barbell, days: 3, experience: .beginner)], equipmentPreferences: [.barbell],
            usesFixedWeekdays: false, trainingGoal: .strength
        )
        let preview = PlanGenerator.generate(from: barbellInput)

        let plan = try XCTUnwrap(buildPlan(
            from: barbellInput, equipmentProfile: .gymFull, result: preview, generatorGoal: .strength
        ))

        let saved = plan.days.filter { $0.type != .rest }.flatMap(\.activeExercises)
        XCTAssertEqual(
            saved.map { "\($0.name) \($0.sets)x RIR \($0.targetRir)" }.sorted(),
            preview.days.flatMap(\.spec.exercises).map { "\($0.name) \($0.sets)x RIR \($0.targetRir)" }.sorted()
        )
        XCTAssertTrue(saved.contains { $0.name == "Back Squat" })
    }

    /// Bugfix (Nutzer-Feedback, "Neu rechnen"-Shuffle): `build` darf einen
    /// bereits berechneten `PlanGenerator.Result` nicht verwerfen und
    /// stattdessen `input` erneut (und damit wieder deterministisch) neu
    /// rechnen - sonst weicht ein instanziierter Plan von der zuletzt in
    /// der Wizard-Vorschau gezeigten (z.B. gemischten) Variante ab.
    /// `differentResult` kommt bewusst aus einer STRUKTURELL anderen
    /// Auswahl (Kurzhantel statt Langhantel) ueber die oeffentliche
    /// `generate`-API - ohne den Fix wuerden die Tagesnamen zwangslaeufig
    /// den Langhantel-Namen von `barbellInput` entsprechen, nicht denen aus
    /// `differentResult`.
    func testBuildUsesThePrecomputedResultInsteadOfRecomputingFromInput() throws {
        let barbellInput = input([selection(.barbell, days: 2)])
        let differentResult = PlanGenerator.generate(from: input([selection(.dumbbell, days: 2)]))
        XCTAssertFalse(differentResult.days.isEmpty)

        let plan = try XCTUnwrap(buildPlan(from: barbellInput, result: differentResult))
        let workoutDays = plan.days.filter { $0.type != .rest }
        XCTAssertEqual(workoutDays.count, differentResult.days.count)
        XCTAssertEqual(Set(workoutDays.map(\.name)), Set(differentResult.days.map { $0.spec.name }),
                       "build() muss den durchgereichten Result verwenden, nicht `from: input` neu rechnen")

        // `plan.generatorInput` bleibt trotzdem das ECHTE `barbellInput` -
        // ein spaeteres `recalculate` fuer den adoptierten Plan soll
        // weiterhin deterministisch aus dem passenden Input arbeiten, nicht
        // aus der einmaligen Vorschau-Variante.
        XCTAssertEqual(plan.generatorInput, barbellInput)
    }

    // MARK: - recalculate() Grundfaelle

    func testRecalculateIsNoOpForPlansWithoutGeneratorInput() throws {
        let plan = TrainingPlan(name: "Custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Tag 1", weekday: 2, type: .fullBody, plan: plan)
        context.insert(day)
        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary, .init(rewrittenCount: 0, skippedDueToHistoryCount: 0))
    }

    func testRecalculateSkipsDayWithEditedExerciseSets() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        let workoutDays = plan.days.filter { $0.type != .rest }
        XCTAssertEqual(workoutDays.count, 2)
        let editedDay = try XCTUnwrap(workoutDays.first)
        let originalExerciseCount = editedDay.activeExercises.count
        // Simuliert eine User-Aenderung ueber ExerciseEditorView.
        editedDay.activeExercises.first?.sets += 1

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 1, "nur der unangetastete zweite Tag darf neu geschrieben werden")
        XCTAssertEqual(editedDay.activeExercises.count, originalExerciseCount, "editierter Tag bleibt inhaltlich stehen")
    }

    // MARK: - README-2.20-Review-Fund: stabile Tag-Identitaet

    /// Regression: eine fruehere Fassung von `recalculate` matchte generierte
    /// gegen bestehende Tage rein ueber die Position in einer Montag-first-
    /// sortierten "nur Trainingstage"-Liste. Sobald ein Tag ueber
    /// `DayEditorView` zum Ruhetag gemacht (oder auf einen anderen Wochentag
    /// verschoben) wird, verschiebt das die Position JEDES NACHFOLGENDEN
    /// Tages in dieser Liste - die nachfolgenden, eigentlich unangetasteten
    /// Tage bekamen dadurch den Inhalt eines JEWEILS ANDEREN Tages
    /// zugeschrieben. `generatorSequenceIndex` macht das Matching stabil.
    func testRecalculatePreservesCorrectContentAfterEarlierDayBecomesRest() throws {
        // Drei STRUKTURELL verschiedene Trainingsarten, damit sich vertauschter
        // Inhalt zwischen Tagen zweifelsfrei nachweisen laesst.
        let mixedInput = input([
            selection(.kettlebell, days: 1),
            selection(.running, days: 1),
            selection(.cycling, days: 1)
        ])
        let plan = try XCTUnwrap(buildPlan(from: mixedInput))
        let workoutDaysBefore = PlanNavigator.sortByWeekdayMondayFirst(plan.days.filter { $0.type != .rest })
        XCTAssertEqual(workoutDaysBefore.count, 3)

        let nameBySequenceIndex = try Dictionary(
            uniqueKeysWithValues: workoutDaysBefore.map { (try XCTUnwrap($0.generatorSequenceIndex), $0.name) }
        )
        XCTAssertEqual(Set(nameBySequenceIndex.values).count, 3, "die drei Trainingsarten muessen unterscheidbare Tages-Namen erzeugen")

        // User macht den ERSTEN (Montag-first) Tag zum Ruhetag.
        let editedDay = workoutDaysBefore[0]
        editedDay.type = .rest

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 2)

        // Der bearbeitete Tag bleibt Ruhetag - sein Fingerprint (jetzt inkl.
        // `type`) passt nicht mehr, "neu rechnen" darf ihn nicht anfassen.
        XCTAssertEqual(editedDay.type, .rest)

        // Jeder VERBLEIBENDE Trainingstag muss GENAU seinen eigenen,
        // urspruenglichen Inhalt zurueckbekommen - nicht den eines
        // benachbarten Tages.
        for day in workoutDaysBefore.dropFirst() {
            let sequenceIndex = try XCTUnwrap(day.generatorSequenceIndex)
            XCTAssertEqual(day.name, nameBySequenceIndex[sequenceIndex],
                            "Tag mit sequenceIndex \(sequenceIndex) hat den falschen Inhalt bekommen")
        }
    }

    // MARK: - README-2.20-Review-Fund: archivierte Uebungen ueberleben

    /// Regression: eine fruehere Fassung von `apply()` loeschte VOR dem
    /// Neu-Erzeugen die komplette `exercises`-Relationship (aktiv +
    /// archiviert) statt nur `activeExercises`. Das reisst jedes archivierte
    /// Original mit, auf das `PlanEnvironmentMigrator.restoreOriginals` beim
    /// Verlassen des Urlaubs-Modus angewiesen ist.
    ///
    /// Testet gezielt NUR `apply()`s Loesch-Verhalten, nicht das reale
    /// Zusammenspiel mit `PlanEnvironmentMigrator` (dessen genaue Swap-/
    /// Restore-Mechanik ist nicht Gegenstand dieser Datei): der Fingerprint
    /// wird nach dem Archivieren bewusst manuell neu gesetzt, um genau den
    /// Zustand herzustellen, in dem `recalculate` den Tag als unangetastet
    /// einstuft und `apply()` tatsaechlich aufruft.
    func testApplyPreservesArchivedExercisesWhenOverwritingAnUntouchedDay() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 1)])))
        let day = try XCTUnwrap(plan.days.first { $0.type != .rest })

        let archived = try XCTUnwrap(day.activeExercises.first)
        archived.isArchived = true
        day.generationFingerprint = day.currentContentFingerprint

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 1)
        XCTAssertTrue(day.archivedExercises.contains(where: { $0 === archived }),
                       "archivierte Uebung darf beim Neu-Rechnen nicht verloren gehen")
    }

    // MARK: - Audit-Korrektur P2.1: targetEnvironment kommt vom Aufrufer, nie hartcodiert

    /// Die Kern-Regression: `makeTemplate` setzte vorher IMMER `.gym`,
    /// unabhaengig vom tatsaechlichen Trainingsort. Direkter Gegenbeweis mit
    /// einem Wert, der garantiert NICHT der alte Hardcode ist.
    func testBuildUsesTheExplicitlyPassedEnvironmentNotAHardcodedGym() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.barbell, days: 2)]), environment: .homeGym
        ))
        XCTAssertEqual(plan.targetEnvironment, .homeGym)
    }

    /// Szenario 1: Gym mit Kurzhanteln.
    func testBuildGymWithDumbbellsKeepsTheExplicitGymEnvironment() throws {
        var profile = UserEquipmentProfile()
        profile.availability[.dumbbell] = .available
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.dumbbell, days: 3)]), environment: .gym, equipmentProfile: profile
        ))
        XCTAssertEqual(plan.targetEnvironment, .gym)
    }

    /// Szenario 2: Home-Gym mit Langhantel — Vorgabe Punkt 2: eine fuer
    /// "Gym" typische Langhantel darf den explizit gewaehlten Home-Gym-Ort
    /// NICHT stillschweigend auf `.gym` "korrigieren". Equipment ist nur
    /// fuer die Ausfuehrbarkeitspruefung da, nicht fuer die Ortswahl.
    func testBuildHomeGymWithBarbellIsNotReinterpretedAsGym() throws {
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .available
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.barbell, days: 3)]), environment: .homeGym, equipmentProfile: profile
        ))
        XCTAssertEqual(plan.targetEnvironment, .homeGym)
    }

    /// Szenario 3: Bodyweight ohne Geraete.
    func testBuildBodyweightWithoutEquipmentKeepsTheExplicitNoEquipmentEnvironment() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.bodyweight, days: 3)]), environment: .noEquipment, equipmentProfile: UserEquipmentProfile()
        ))
        XCTAssertEqual(plan.targetEnvironment, .noEquipment)
    }

    /// Szenario 4: explizit bestaetigt FEHLENDES Equipment (nicht nur
    /// unbekannt) darf den Trainingsort ebenfalls nicht verfaelschen.
    func testBuildWithExplicitlyMissingEquipmentKeepsTheExplicitEnvironment() throws {
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .unavailable
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.barbell, days: 2)]), environment: .gym, equipmentProfile: profile
        ))
        XCTAssertEqual(plan.targetEnvironment, .gym)
    }

    /// Szenario 5: unbekannte Ausstattung (Default-Profil, kein Item
    /// angefasst) — darf ebenso wenig zu einer anderen Ortswahl fuehren.
    func testBuildWithUnknownEquipmentKeepsTheExplicitEnvironment() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.kettlebell, days: 2)]), environment: .homeGym, equipmentProfile: UserEquipmentProfile()
        ))
        XCTAssertEqual(plan.targetEnvironment, .homeGym)
    }

    // MARK: - P5.2: generatorGoal verbindet PlanSelectionResolver mit dem Builder-Pfad

    /// P5.2: ohne `generatorGoal` (alle drei bestehenden Aufrufer unveraendert
    /// — Onboarding, CardioFeasibilityCard, der preseeded Builder-Handoff)
    /// bleibt das bisherige Verhalten exakt erhalten: eine Uebung, die nicht
    /// zum Profil passt, wird NICHT ersetzt, nur die alte Legacy-Variantenwahl
    /// laeuft (`userEquipmentProfile:` an `ProgramInstantiator.instantiate`).
    func testBuildWithoutGeneratorGoalNeverSubstitutesExercises() throws {
        var profile = UserEquipmentProfile()
        profile.availability[.kettlebell] = .available
        profile.confirmRemainingAsUnavailable()

        let squat = ExerciseSpec(name: "Back Squat", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 90, targetRir: 2)
        let day = DaySpec(name: "Legs", type: .legs, sequenceIndex: 1, exercises: [squat])
        let result = PlanGenerator.Result(days: [.init(spec: day, loadLevel: .medium)])

        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.barbell, days: 1)]), equipmentProfile: profile, result: result
        ))
        let names = Set(plan.days.flatMap { $0.exercises.map(\.name) })
        XCTAssertTrue(names.contains("Back Squat"), "Ohne generatorGoal darf sich am materialisierten Plan nichts aendern")
    }

    /// P5.2: MIT einem echten `generatorGoal` (P3.1s zielorientierter
    /// Builder-Einstieg, `PlanBuilderView.selectedTrainingGoal`) laeuft jetzt
    /// derselbe `PlanSelectionResolver.resolve`-Pfad wie `TemplatePreviewView`
    /// fuer Templates — eine Uebung mit einer reviewten Substitutionsregel
    /// ("Back Squat" -> "Goblet Squat" bei Nicht-Kraft-Ziel + repsMax >= 10,
    /// siehe `ExerciseSubstitutionRules.swift`), die nicht zum Profil passt,
    /// wird jetzt TATSAECHLICH im instanziierten Plan ersetzt, nicht nur in
    /// einer separaten Vorschau (die Spezifikationsluecke, die P5.2 schliesst).
    func testBuildWithGeneratorGoalSubstitutesAnUnavailableExerciseUsingAReviewedRule() throws {
        var profile = UserEquipmentProfile()
        profile.availability[.kettlebell] = .available
        profile.confirmRemainingAsUnavailable()

        let squat = ExerciseSpec(name: "Back Squat", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 90, targetRir: 2)
        let day = DaySpec(name: "Legs", type: .legs, sequenceIndex: 1, exercises: [squat])
        let result = PlanGenerator.Result(days: [.init(spec: day, loadLevel: .medium)])

        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.barbell, days: 1)]), equipmentProfile: profile, result: result,
            generatorGoal: .hypertrophy
        ))
        let names = Set(plan.days.flatMap { $0.exercises.map(\.name) })
        XCTAssertFalse(names.contains("Back Squat"), "Eine Langhantel-Uebung ohne Langhantel-Equipment darf nicht unveraendert bleiben")
        XCTAssertTrue(names.contains("Goblet Squat"), "Die reviewte Ersatzuebung muss tatsaechlich im materialisierten Plan landen")
    }

    // MARK: - P2.3: createPlan(for:) — EIN Einstiegspunkt statt vier Kopien

    private func makeProfile(
        environment: EnvironmentType = .gym,
        equipmentProfile: UserEquipmentProfile = UserEquipmentProfile(),
        equipmentProfileConfirmedComplete: Bool = false
    ) -> UserBodyProfile {
        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 180,
            profile: .male,
            goalWeightKg: 80,
            environment: environment
        )
        profile.equipmentProfile = equipmentProfile
        profile.equipmentProfileConfirmedComplete = equipmentProfileConfirmedComplete
        context.insert(profile)
        return profile
    }

    /// `createPlan(for:)` muss exakt dieselbe Aufloesung liefern wie die
    /// vorher an vier Stellen unabhaengig kopierte Resolve+Build-Sequenz:
    /// `environment` kommt vom Profil, nicht aus dem Equipment hergeleitet
    /// (identische Garantie wie `testBuildUsesTheExplicitlyPassedEnvironmentNotAHardcodedGym`,
    /// hier ueber den neuen konsolidierten Einstiegspunkt).
    func testCreatePlanResolvesEnvironmentFromProfile() throws {
        let profile = makeProfile(environment: .homeGym)
        let plan = try XCTUnwrap(PlanGeneratorInstantiator.createPlan(
            from: input([selection(.barbell, days: 2)]),
            for: profile, generationSource: .cardioCoach, in: context
        ))
        XCTAssertEqual(plan.targetEnvironment, .homeGym)
        XCTAssertEqual(plan.generationSource, .cardioCoach)
    }

    /// Gegenprobe zu `testBuildReturnsNilWhenGeneratorProducesNoDays`, ueber
    /// den neuen Einstiegspunkt: ein leeres Generator-Ergebnis darf auch hier
    /// nichts anlegen.
    func testCreatePlanReturnsNilWhenGeneratorProducesNoDays() throws {
        let profile = makeProfile()
        XCTAssertNil(try PlanGeneratorInstantiator.createPlan(
            from: input([]), for: profile, generationSource: .manual, in: context
        ))
    }

    // MARK: - P2.3-Review Punkt 1: Fetch-Fehler darf NIE als "keine Session" gelten

    /// Kern-Regression des Fail-Safe-Fundes: schlaegt die Session-Pruefung
    /// selbst fehl (hier via DI-Seam simuliert), muss `recalculate` werfen
    /// UND NICHT EINEN EINZIGEN Tag anfassen — ein `(try? ...) ?? []` im
    /// Schutzpfad haette den Fehler still als "keine Session" gewertet und
    /// waere ungebremst weitergelaufen.
    func testRecalculateThrowsAndChangesNothingWhenSessionCheckFails() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        let workoutDays = plan.days.filter { $0.type != .rest }
        let fingerprintsBefore = workoutDays.map(\.generationFingerprint)
        let exerciseIDsBefore = workoutDays.map { Set($0.activeExercises.map(\.persistentModelID)) }

        struct SimulatedFetchFailure: Error {}
        PlanGeneratorInstantiator.fetchAllSessionsOverrideForTesting = { throw SimulatedFetchFailure() }

        XCTAssertThrowsError(try PlanGeneratorInstantiator.recalculate(plan, in: context)) { error in
            XCTAssertEqual(error as? PlanGeneratorInstantiator.RecalculateError, .sessionCheckFailed)
        }

        // Keine Mutation — jeder Tag ist exakt wie vor dem fehlgeschlagenen Aufruf.
        let fingerprintsAfter = workoutDays.map(\.generationFingerprint)
        let exerciseIDsAfter = workoutDays.map { Set($0.activeExercises.map(\.persistentModelID)) }
        XCTAssertEqual(fingerprintsAfter, fingerprintsBefore, "kein Tag darf nach einem fehlgeschlagenen Sicherheits-Check neu gestempelt sein")
        XCTAssertEqual(exerciseIDsAfter, exerciseIDsBefore, "keine Uebung darf nach einem fehlgeschlagenen Sicherheits-Check ersetzt worden sein")
    }

    /// Gegenprobe: ohne Override (echter, erfolgreicher Fetch) bleibt das
    /// bisherige Verhalten erhalten — der Fail-Safe darf den Erfolgspfad
    /// nicht beeintraechtigen.
    ///
    /// Korrektur (Review): die vorherige Fassung erwartete faelschlich
    /// `rewrittenCount: 0` — ein frisch gebauter Tag hat zwar denselben
    /// Fingerprint wie bei der Erzeugung, aber GENAU DAS ist per Vertrag
    /// "unangetastet" (siehe `recalculate`-Doku: "ersetzt NUR unangetastete
    /// Tage") und wird deshalb neu geschrieben, NICHT uebersprungen. Ein
    /// passender Fingerprint ERLAUBT das Ueberschreiben, er verhindert es
    /// nicht — nur ein ABWEICHENDER Fingerprint (= echter User-Edit, siehe
    /// `testRecalculateSkipsDayWithEditedExerciseSets`) blockiert.
    func testRecalculateSucceedsNormallyWithoutOverride() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        let workoutDayCount = plan.days.filter { $0.type != .rest }.count
        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary, .init(rewrittenCount: workoutDayCount, skippedDueToHistoryCount: 0),
                       "unangetastete Tage (passender Fingerprint, keine Session) werden neu geschrieben, nicht uebersprungen")
    }

    // MARK: - P2.3-Review Punkt 2: konservativer Schutz JEDER Session (nicht nur laufender)

    /// Ein Tag mit einer gerade LAUFENDEN (nicht abgeschlossenen) Session
    /// wird komplett uebersprungen, sichtbar ueber `skippedDueToHistoryCount`
    /// — nicht nur inhaltlich unangetastet, sondern im Rueckgabewert auch
    /// als "wegen Historie uebersprungen" auffindbar, nicht nur als
    /// "zufaellig nicht neu geschrieben".
    func testRecalculateSkipsDayWithActiveSessionAndReportsIt() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        let workoutDays = plan.days.filter { $0.type != .rest }
        XCTAssertEqual(workoutDays.count, 2)
        let dayWithActiveSession = try XCTUnwrap(workoutDays.first)
        let originalExerciseIDs = Set(dayWithActiveSession.activeExercises.map(\.persistentModelID))

        let activeSession = WorkoutSession(isCompleted: false, day: dayWithActiveSession)
        context.insert(activeSession)

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 1, "nur der Tag OHNE Session darf neu geschrieben werden")
        XCTAssertEqual(summary.skippedDueToHistoryCount, 1, "muss sichtbar als historienbedingt uebersprungen gemeldet werden")
        XCTAssertEqual(
            Set(dayWithActiveSession.activeExercises.map(\.persistentModelID)),
            originalExerciseIDs,
            "Tag mit laufender Session darf nicht angefasst werden, obwohl sein Fingerprint unveraendert ist"
        )
    }

    /// KORREKTUR (P2.3-Review): die urspruengliche P2.3-Fassung liess eine
    /// ABGESCHLOSSENE Session "neu rechnen" nicht blockieren und bewies nur
    /// "der ExerciseLog wird nicht geloescht" — das ist KEIN Nachweis
    /// unveraenderter Historie, siehe `testExerciseLogDegradesScoringButKeepsIdentityOnceOrphaned`
    /// unten: `localMuscleDamageScore` faellt auf 0.0 zurueck (die CNS-Last
    /// auf eine Schaetzung), sobald `exercise == nil` ist. Konservativ bis zur Inhalts-/
    /// Versionsabsicherung: JEDE Session (auch abgeschlossen) blockiert jetzt
    /// — der Tag bleibt komplett unangetastet, die Log-Referenz bleibt
    /// vollstaendig intakt (nicht nur "ueberlebt orphan").
    func testRecalculateSkipsDayWithCompletedSessionTooAndLogStaysFullyIntact() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 1)])))
        let day = try XCTUnwrap(plan.days.first { $0.type != .rest })
        let originalExercise = try XCTUnwrap(day.activeExercises.first)
        let originalExerciseIDs = Set(day.activeExercises.map(\.persistentModelID))

        let completedSession = WorkoutSession(isCompleted: true, day: day)
        context.insert(completedSession)
        let log = ExerciseLog(date: Date(), setIndex: 0, weight: 60, reps: 8, rir: 2.0,
                               exercise: originalExercise, session: completedSession)
        context.insert(log)

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 0, "ein Tag mit JEDER Session (auch abgeschlossen) darf nicht neu geschrieben werden")
        XCTAssertEqual(summary.skippedDueToHistoryCount, 1)
        XCTAssertEqual(Set(day.activeExercises.map(\.persistentModelID)), originalExerciseIDs,
                       "Uebungen bleiben unveraendert - keine Ersetzung, also auch keine Verwaisung noetig")
        XCTAssertNotNil(log.exercise, "die Log-Referenz bleibt vollstaendig intakt, nicht nur ueberlebend-aber-verwaist")
        XCTAssertTrue(log.exercise === originalExercise, "dieselbe Uebungs-Instanz, keine Ersetzung - Auswertung (CNS-/Muskel-Score) bleibt dadurch unveraendert korrekt")
    }

    /// Begruendet DIREKT, warum Punkt 2 konservativ JEDE Session blockiert
    /// statt nur zu pruefen, ob der `ExerciseLog` die Loeschung ueberlebt:
    /// Name/Cardio/TimeBased-Identitaet ueberleben einen Exercise-Delete
    /// ueber die Snapshot-Felder (`resolvedExerciseName` etc., siehe
    /// `ExerciseLog`-Typ-Doku) — aber `localMuscleDamageScore` (reine
    /// `Auswertung`, kein Snapshot-Wert) faellt auf `0.0` zurueck und
    /// `cnsFatigueScore` nur noch auf eine Schaetzung. "Der Log existiert noch"
    /// ist deshalb ausdruecklich KEIN Beweis fuer unveraenderte Historie.
    func testExerciseLogDegradesScoringButKeepsIdentityOnceOrphaned() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 1)])))
        let day = try XCTUnwrap(plan.days.first { $0.type != .rest })
        let exercise = try XCTUnwrap(day.activeExercises.first)
        XCTAssertGreaterThan(exercise.cnsDemandFactor, 0, "Testvoraussetzung: Faktor muss ungleich 0 sein, sonst beweist der Test nichts")

        let log = ExerciseLog(date: Date(), setIndex: 0, weight: 60, reps: 8, rir: 2.0, exercise: exercise)
        context.insert(log)

        let nameBefore = log.resolvedExerciseName
        let cnsBefore = log.cnsFatigueScore
        XCTAssertGreaterThan(cnsBefore, 0, "Testvoraussetzung: mit Live-Referenz muss ein echter Score herauskommen")

        // Simuliert, was ein Exercise-Delete fuer den Log bedeutet
        // (`.nullify`-Relationship, kein Cascade) — direkt gesetzt statt
        // `context.delete(exercise)`, um unabhaengig von `recalculate` nur
        // diese EINE Eigenschaft von `ExerciseLog` zu pruefen.
        log.exercise = nil

        XCTAssertEqual(log.resolvedExerciseName, nameBefore, "Identitaet bleibt ueber den Snapshot erhalten")
        XCTAssertEqual(log.localMuscleDamageScore, 0.0, "Auswertung degradiert MESSBAR, sobald die Live-Referenz fehlt - genau der Befund, der Punkt 2 rechtfertigt")
        // Review GE2-14: die CNS-Last faellt nicht mehr auf 0, sonst saenke die Last vergangener Wochen nachtraeglich.
        XCTAssertGreaterThan(log.cnsFatigueScore, 0)
    }

    // MARK: - Task #197: Commit-/Speicherfehler-Behandlung

    private struct TestSaveError: Error {}

    /// Kern-Regression: ein fehlgeschlagener Save in `build` darf den
    /// Aufrufer-Context NICHT in einem inkonsistenten Zustand zuruecklassen.
    /// Beweist BEIDE Haelften: der neue Plan verschwindet, UND der VORHER
    /// aktive Plan ist weiterhin aktiv.
    /// Mechanismus (Review nach Task #197): `build` arbeitet auf einem
    /// isolierten Scratch-Context (siehe Typ-Doku Punkt 1) - `planA` (im
    /// Aufrufer-Context) wird vom gescheiterten zweiten Versuch technisch
    /// NIE beruehrt, nicht erst mutiert und dann zurueckgesetzt.
    func testBuildRollsBackNewPlanAndRestoresPreviousActivePlanWhenSaveFails() throws {
        let planA = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        XCTAssertTrue(planA.isActive)

        PlanGeneratorInstantiator.saveOverrideForTesting = { _ in throw TestSaveError() }

        XCTAssertThrowsError(try buildPlan(from: input([selection(.dumbbell, days: 3)]))) { error in
            XCTAssertEqual(error as? PlanGeneratorInstantiator.PlanCreationError, .saveFailed)
        }

        XCTAssertTrue(planA.isActive, "vorheriger aktiver Plan darf durch den gescheiterten Versuch nie beruehrt werden")
        let allPlans = try context.fetch(FetchDescriptor<TrainingPlan>())
        XCTAssertEqual(allPlans.count, 1, "der fehlgeschlagene zweite Plan darf nicht haengen bleiben")
    }

    /// `createPlan` muss denselben Fehler nur durchreichen, nicht
    /// verschlucken — sie ist ein duenner Wrapper um `build`.
    func testCreatePlanPropagatesSaveFailure() throws {
        let profile = makeProfile()
        PlanGeneratorInstantiator.saveOverrideForTesting = { _ in throw TestSaveError() }

        XCTAssertThrowsError(try PlanGeneratorInstantiator.createPlan(
            from: input([selection(.barbell, days: 2)]), for: profile, generationSource: .manual, in: context
        )) { error in
            XCTAssertEqual(error as? PlanGeneratorInstantiator.PlanCreationError, .saveFailed)
        }
    }

    /// Nachbesserung (Review nach Task #197, geforderter Test 4): ein
    /// fehlgeschlagener Versuch darf einen ERNEUTEN, diesmal erfolgreichen
    /// Versuch nicht behindern — kein verwaistes Fragment vom ersten
    /// Versuch.
    /// User-Entscheidung (P0-Audit neue Spezifikation): mehrere gleichzeitig
    /// aktive Plaene sind gewollt - `planA` bleibt deshalb aktiv, auch nachdem
    /// `planB` erfolgreich erstellt wurde (siehe `ProgramInstantiator.instantiate`-
    /// Typ-Doku).
    func testFailedCreationIsRepeatableWithoutOrphanedObjects() throws {
        let planA = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))

        PlanGeneratorInstantiator.saveOverrideForTesting = { _ in throw TestSaveError() }
        XCTAssertThrowsError(try buildPlan(from: input([selection(.dumbbell, days: 3)])))

        PlanGeneratorInstantiator.saveOverrideForTesting = nil
        let planB = try XCTUnwrap(buildPlan(from: input([selection(.dumbbell, days: 3)])))

        XCTAssertTrue(planB.isActive)
        XCTAssertTrue(planA.isActive, "mehrere gleichzeitig aktive Plaene sind gewollt - der neue Plan deaktiviert aeltere nicht")
        let allPlans = try context.fetch(FetchDescriptor<TrainingPlan>())
        XCTAssertEqual(allPlans.count, 2, "genau Plan A und der jetzt erfolgreiche Plan B - kein Fragment vom gescheiterten Versuch")
    }

    /// Nachbesserung (Review nach Task #197, Punkt 3 der Vorgabe): scheitert
    /// die Pruefung, welche Plaene aktiv sind, selbst (z.B. Fetch-Fehler),
    /// darf GAR KEINE Mutation stattgefunden haben - kein `(try? ...) ?? []`.
    func testBuildAbortsBeforeAnyMutationWhenActivePlanCheckFails() throws {
        let planA = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        XCTAssertTrue(planA.isActive)

        PlanGeneratorInstantiator.fetchActivePlansOverrideForTesting = { throw TestSaveError() }

        XCTAssertThrowsError(try buildPlan(from: input([selection(.dumbbell, days: 3)]))) { error in
            XCTAssertEqual(error as? PlanGeneratorInstantiator.PlanCreationError, .activePlanCheckFailed)
        }

        XCTAssertTrue(planA.isActive, "darf unveraendert bleiben, da vor jeder Mutation abgebrochen wurde")
        let allPlans = try context.fetch(FetchDescriptor<TrainingPlan>())
        XCTAssertEqual(allPlans.count, 1, "kein zweiter Plan darf angelegt worden sein")
    }

    /// Nachbesserung (Review nach Task #197, geforderter Test 1): `build`
    /// arbeitet auf einem isolierten Scratch-Context (Typ-Doku Punkt 1) -
    /// eine unabhaengige, im Aufrufer-Context noch NICHT gespeicherte
    /// Aenderung darf dadurch NICHT mitgespeichert werden. Prueft das direkt
    /// gegen einen DRITTEN, frischen Verifikations-Context auf demselben
    /// Container (nicht gegen den Aufrufer-Context selbst, dessen
    /// In-Memory-Zustand die eigene offene Aenderung natuerlich weiterhin
    /// zeigt) - nur so laesst sich zeigen, was TATSAECHLICH auf dem Store
    /// gelandet ist.
    func testBuildDoesNotSaveIndependentPendingChangeInCallerContext() throws {
        let independentProfile = UserBodyProfile(birthDate: Date(), heightCm: 180, profile: .male)
        context.insert(independentProfile)
        XCTAssertTrue(context.hasChanges, "Testvoraussetzung: die unabhaengige Aenderung muss selbst noch ungespeichert sein")

        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        XCTAssertFalse(plan.days.isEmpty)

        let verificationContext = ModelContext(container)
        let savedProfiles = try verificationContext.fetch(FetchDescriptor<UserBodyProfile>())
        XCTAssertTrue(savedProfiles.isEmpty, "unabhaengiges, nicht selbst gespeichertes Profil wurde faelschlich mitgespeichert")
    }

    /// `recalculate` kann (anders als `build`) nicht per Context-Isolation
    /// zurueckbauen — siehe Typ-Doku "Operations-/Fehlervertrag" Punkt 1.
    /// Der Fehler muss trotzdem sichtbar geworfen werden statt in einer
    /// stillen Autosave-Abhaengigkeit zu verschwinden.
    func testRecalculatePropagatesSaveFailureAsThrownError() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        PlanGeneratorInstantiator.saveOverrideForTesting = { _ in throw TestSaveError() }

        XCTAssertThrowsError(try PlanGeneratorInstantiator.recalculate(plan, in: context)) { error in
            XCTAssertEqual(error as? PlanGeneratorInstantiator.RecalculateError, .saveFailed)
        }
    }

    /// Nachbesserung (Review nach Task #197, geforderter Test 2): ein
    /// Save-Fehler bei `recalculate` darf WEDER den dauerhaften (bereits
    /// persistierten) NOCH einen anschliessend erneut gespeicherten Zustand
    /// veraendern. Prueft explizit BEIDE Zeitpunkte - direkt nach dem
    /// Fehler (zeigt den vollstaendigen `revert(...)`) UND nach einem
    /// GENUINEN, spaeteren Save (zeigt, dass nichts vom gescheiterten
    /// Versuch nachtraeglich haengen geblieben ist und still mitgenommen
    /// wird).
    func testRecalculateSaveFailureLeavesNoStructuralChangeEvenAfterLaterSave() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        let day = try XCTUnwrap(plan.days.first { $0.type != .rest })
        let originalExerciseIDs = Set(day.activeExercises.map(\.persistentModelID))
        let originalName = day.name

        PlanGeneratorInstantiator.saveOverrideForTesting = { _ in throw TestSaveError() }
        XCTAssertThrowsError(try PlanGeneratorInstantiator.recalculate(plan, in: context))

        XCTAssertEqual(day.name, originalName, "Tagesfelder muessen sofort nach dem Fehler zurueckgesetzt sein")
        XCTAssertEqual(
            Set(day.activeExercises.map(\.persistentModelID)), originalExerciseIDs,
            "aktive Uebungen muessen sofort nach dem Fehler wieder exakt die urspruenglichen sein"
        )

        // Jetzt ein GENUINER Save (Override entfernt) - darf nichts vom
        // gescheiterten Versuch nachtraeglich uebernehmen, weil `revert`
        // bereits alles zurueckgesetzt hat, bevor dieser Save ueberhaupt
        // startet.
        PlanGeneratorInstantiator.saveOverrideForTesting = nil
        try context.save()
        XCTAssertEqual(day.name, originalName)
        XCTAssertEqual(Set(day.activeExercises.map(\.persistentModelID)), originalExerciseIDs)
    }

    /// Begrenzter Commit-Scope: wenn kein einziger Tag neu geschrieben wurde
    /// (hier: jeder Tag durch eine Session blockiert), darf `recalculate`
    /// erst gar keinen Save versuchen — der auf "immer werfen" gesetzte
    /// Override darf in diesem Fall NICHT feuern.
    func testRecalculateSkipsSaveEntirelyWhenNothingWasRewritten() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        for day in plan.days where day.type != .rest {
            context.insert(WorkoutSession(isCompleted: true, day: day))
        }

        PlanGeneratorInstantiator.saveOverrideForTesting = { _ in throw TestSaveError() }

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 0)
        XCTAssertEqual(summary.skippedDueToHistoryCount, 2)
    }

    // MARK: - Task #197, zweite Korrekturrunde: drei eng begrenzte Vertragsluecken

    /// Nachbesserung (zweite Korrekturrunde, geforderter Test "Erfolgreiche Aktivierung ist auch im
    /// aufrufenden Context korrekt sichtbar"): ein eigener, expliziter Beweis fuer die
    /// Scratch-Context-Rueckbindung auf dem GLUECKSPFAD (kein Fehler) - nicht nur ein Nebeneffekt
    /// anderer Tests, die dasselbe implizit mitpruefen.
    func testBuildReturnsAPlanThatIsVisibleAndActiveInTheCallerContext() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        XCTAssertTrue(plan.isActive)

        let fetchedPlans = try context.fetch(FetchDescriptor<TrainingPlan>())
        XCTAssertEqual(fetchedPlans.count, 1)
        let fetchedPlan = try XCTUnwrap(fetchedPlans.first)
        XCTAssertEqual(fetchedPlan.persistentModelID, plan.persistentModelID)
        XCTAssertTrue(fetchedPlan.isActive)
        XCTAssertTrue(fetchedPlan === plan, "muss dasselbe, im Aufrufer-Context lebende Objekt sein")
    }

    /// Nachbesserung (zweite Korrekturrunde, Punkt B): ein TRANSIENTER Rueckbindungsfehler (z.B.
    /// eine kurze Stoerung) darf nicht sofort den Aufrufer erreichen - `createPlan` versucht GENAU
    /// EINMAL erneut aufzuloesen, BEVOR irgendein Fehler nach aussen dringt. Gelingt der zweite
    /// Versuch, kehrt `createPlan` ganz normal mit dem Plan zurueck - der Aufrufer bemerkt nichts.
    func testCreatePlanTransparentlyRecoversFromATransientRebindFailure() throws {
        let profile = makeProfile()
        var rebindAttempts = 0
        PlanGeneratorInstantiator.rebindOverrideForTesting = { id, ctx in
            rebindAttempts += 1
            // Erster Versuch (innerhalb von `build`) schlaegt fehl, zweiter (`createPlan`s
            // interner Retry) nutzt die echte Aufloesung.
            return rebindAttempts == 1 ? nil : (ctx.model(for: id) as? TrainingPlan)
        }

        let plan = try XCTUnwrap(PlanGeneratorInstantiator.createPlan(
            from: input([selection(.barbell, days: 2)]), for: profile, generationSource: .manual, in: context
        ))
        XCTAssertTrue(plan.isActive)
        XCTAssertEqual(rebindAttempts, 2, "genau ein automatischer Wiederholungsversuch, kein weiterer")

        let allPlans = try context.fetch(FetchDescriptor<TrainingPlan>())
        XCTAssertEqual(allPlans.count, 1, "trotz des transienten Fehlers darf nur EIN Plan existieren")
    }

    /// Nachbesserung (zweite Korrekturrunde, geforderter Test "Commit erfolgreich + Rueckbindung
    /// fehlgeschlagen -> Retry ohne Duplikat"): scheitert auch `createPlan`s interner
    /// Wiederholungsversuch, muss `createdButRebindFailed` (NICHT `saveFailed`) geworfen werden -
    /// der Plan ist trotzdem bereits echt persistiert (Beweis ueber einen DRITTEN, frischen
    /// Context). Eine SPAETERE Wiederaufnahme ueber dieselbe ID (nachdem die Stoerung behoben ist)
    /// darf NIEMALS einen zweiten Plan anlegen.
    func testCreatePlanThrowsCreatedButRebindFailedAndLaterResolvesWithoutDuplicate() throws {
        let profile = makeProfile()
        PlanGeneratorInstantiator.rebindOverrideForTesting = { _, _ in nil }

        var capturedPlanID: PersistentIdentifier?
        XCTAssertThrowsError(try PlanGeneratorInstantiator.createPlan(
            from: input([selection(.barbell, days: 2)]), for: profile, generationSource: .manual, in: context
        )) { error in
            guard let creationError = error as? PlanGeneratorInstantiator.PlanCreationError,
                  case .createdButRebindFailed(let planID) = creationError else {
                XCTFail("falscher Fehlertyp, erwartet .createdButRebindFailed: \(error)")
                return
            }
            capturedPlanID = planID
        }
        let planID = try XCTUnwrap(capturedPlanID)

        // Der Plan EXISTIERT bereits persistiert, trotz des geworfenen Fehlers - ueber einen
        // DRITTEN, frischen Context nachgewiesen (nicht den Aufrufer-Context, dessen In-Memory-
        // Zustand hier nichts ueber den tatsaechlichen Store-Inhalt beweist).
        let verificationContext = ModelContext(container)
        let persistedPlans = try verificationContext.fetch(FetchDescriptor<TrainingPlan>())
        XCTAssertEqual(persistedPlans.count, 1, "der Plan muss trotz createdButRebindFailed bereits gespeichert sein")

        // "Retry": die Stoerung ist vorbei, erneut ueber DIESELBE ID aufloesen - OHNE
        // build/createPlan nochmal aufzurufen.
        PlanGeneratorInstantiator.rebindOverrideForTesting = nil
        let resolved = PlanGeneratorInstantiator.resolveCreatedPlan(id: planID, in: context)
        XCTAssertEqual(resolved?.persistentModelID, planID, "Wiederaufnahme ueber dieselbe ID muss nach Behebung gelingen")

        let allPlansAfterRetry = try context.fetch(FetchDescriptor<TrainingPlan>())
        XCTAssertEqual(allPlansAfterRetry.count, 1, "die Wiederaufnahme darf NIE einen zweiten Plan anlegen")
    }

    /// Nachbesserung (zweite Korrekturrunde, geforderter Test "Fremde offene Aenderung ueberlebt
    /// recalculate ungespeichert"): eine Aenderung an einem voellig unabhaengigen Objekt (hier ein
    /// frisch inserted `UserBodyProfile`, ohne jede Beziehung zu `plan`) muss `recalculate` VOR
    /// jeder eigenen Mutation blockieren - und darf von einem danach versuchten Save nicht
    /// mitgenommen worden sein.
    func testRecalculateBlocksWhenAnUnrelatedIndependentChangeIsPending() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        let day = try XCTUnwrap(plan.days.first { $0.type != .rest })
        let originalName = day.name
        let originalExerciseIDs = Set(day.activeExercises.map(\.persistentModelID))

        let independentProfile = UserBodyProfile(birthDate: Date(), heightCm: 180, profile: .male)
        context.insert(independentProfile)
        XCTAssertTrue(context.hasChanges, "Testvoraussetzung: die fremde Aenderung muss selbst noch ungespeichert sein")

        XCTAssertThrowsError(try PlanGeneratorInstantiator.recalculate(plan, in: context)) { error in
            XCTAssertEqual(error as? PlanGeneratorInstantiator.RecalculateError, .independentChangesPending)
        }

        XCTAssertEqual(day.name, originalName, "keine Mutation am Plan")
        XCTAssertEqual(Set(day.activeExercises.map(\.persistentModelID)), originalExerciseIDs)

        // Die fremde Aenderung ist WEITERHIN nur im Aufrufer-Context pending, nicht gespeichert -
        // Gegenprobe ueber einen DRITTEN, frischen Context auf demselben Container.
        let verificationContext = ModelContext(container)
        let savedProfiles = try verificationContext.fetch(FetchDescriptor<UserBodyProfile>())
        XCTAssertTrue(savedProfiles.isEmpty, "unabhaengige Aenderung darf von recalculate nicht gespeichert worden sein")
    }

    /// Regressionsschutz (zweite Korrekturrunde): eine noch nicht autogespeicherte Aenderung AM
    /// SELBEN Plan (z.B. ein in `PlanEditorView` gerade editiertes `customName` -
    /// `TrainingPlan` ist dort ein `@Bindable`-Autosave-Screen) ist KEIN "fremder" Zustand und
    /// darf `recalculate` NICHT blockieren - siehe `hasIndependentPendingChanges`-Doku. Ein
    /// simples `context.hasChanges` haette hier faelschlich abgebrochen.
    func testRecalculateIsNotBlockedByAPendingEditOnTheSamePlan() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.barbell, days: 2)])))
        plan.customName = "Noch nicht gespeicherte Umbenennung"
        XCTAssertTrue(context.hasChanges, "Testvoraussetzung: die eigene Aenderung muss selbst noch ungespeichert sein")

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertGreaterThan(summary.rewrittenCount, 0, "eine ausstehende Aenderung AM SELBEN Plan darf recalculate nicht blockieren")
        XCTAssertEqual(plan.customName, "Noch nicht gespeicherte Umbenennung", "recalculate ruehrt plan.customName (Plan-Ebene) nicht an")
    }

    // MARK: - Audit-Fund (Plan/Programm-Persistenz): enduranceSportKind-Sync

    /// Regression: `apply()` (ueber `recalculate` aufgerufen) uebernahm bislang alle
    /// Ausdauer-Felder vom neu generierten `DaySpec` ausser `enduranceSportKind` - das Feld blieb
    /// unberuehrt stehen, selbst wenn der Tag laut Fingerprint-Vergleich als unveraendert galt und
    /// `apply()` daher ganz normal durchlief (vgl. `ProgramInstantiator.swift`, das beim
    /// Ersterzeugen korrekt setzt). Dieser Test simuliert genau diesen Zustand: ein
    /// unveraenderter (Fingerprint passt) Tag, dessen gespeicherter `enduranceSportKind` nicht mehr
    /// zum frisch generierten Spec passt (z.B. historisch falsch geschrieben) - `recalculate` muss
    /// ihn korrigieren, nicht stehen lassen.
    func testRecalculateSyncsEnduranceSportKindFromRegeneratedSpec() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.running, days: 1)])))
        let day = try XCTUnwrap(plan.days.first { $0.type != .rest })
        XCTAssertEqual(day.enduranceSportKind, .running, "Testvoraussetzung: Lauf-Selection erzeugt enduranceSportKind .running")

        // Simuliert einen historisch falsch/veraltet gespeicherten Wert - der Fingerprint wird
        // direkt mit re-gestempelt, damit der Tag weiterhin als "unveraendert" durchgeht
        // (enduranceSportKind ist Teil von `currentContentFingerprint`, siehe dort).
        day.enduranceSportKind = .cycling
        day.generationFingerprint = day.currentContentFingerprint

        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context)
        XCTAssertEqual(summary.rewrittenCount, 1, "Tag muss als unveraendert durchgehen und neu geschrieben werden")
        XCTAssertEqual(day.enduranceSportKind, .running, "apply() muss enduranceSportKind aus dem neuen Spec uebernehmen, nicht den alten Wert stehen lassen")
    }

    /// Spiegelbild zum Test oben: schlaegt der Save NACH `apply()` fehl, macht `revert(...)` alle
    /// Feldaenderungen rueckgaengig - das muss symmetrisch auch fuer `enduranceSportKind` gelten,
    /// sonst bliebe nach einem fehlgeschlagenen `recalculate` ausgerechnet dieses eine Feld auf dem
    /// (eigentlich schon verworfenen) neuen Wert stehen.
    func testRecalculateRevertRestoresPreviousEnduranceSportKindOnSaveFailure() throws {
        let plan = try XCTUnwrap(buildPlan(from: input([selection(.running, days: 1)])))
        let day = try XCTUnwrap(plan.days.first { $0.type != .rest })

        day.enduranceSportKind = .cycling
        day.generationFingerprint = day.currentContentFingerprint

        PlanGeneratorInstantiator.saveOverrideForTesting = { _ in throw TestSaveError() }
        XCTAssertThrowsError(try PlanGeneratorInstantiator.recalculate(plan, in: context))

        XCTAssertEqual(day.enduranceSportKind, .cycling, "revert() muss enduranceSportKind auf den Stand VOR apply() zuruecksetzen")
    }

    // MARK: - Phase-2-Spezifikation (Issue #308), Punkt 10: "neu rechnen" muss
    // seither geaendertes Equipment beruecksichtigen, nicht das im Plan
    // eingefrorene `generatorInput.equipmentProfile` wiederholen.

    /// Beweis ueber die tatsaechliche Verdrahtung, nicht ueber eine konkrete
    /// Uebungsauswahl (die vom Scoring abhinge): das Ergebnis muss exakt dem
    /// entsprechen, was `PlanGenerator.generate` liefert, wenn man dasselbe
    /// gespeicherte `input` manuell mit dem frisch uebergebenen Profil
    /// ueberschreibt - der Plan selbst wurde bewusst mit einem ANDEREN
    /// (uneingeschraenkten) Profil erzeugt, damit ein Test, der die alte,
    /// ungefixte Verdrahtung (einfach `PlanGenerator.generate(from: input)`
    /// mit dem gespeicherten Profil) simulieren wuerde, hier nachweislich
    /// ein anderes Ergebnis produzieren wuerde.
    func testRecalculateUsesFreshlyPassedEquipmentProfileInsteadOfStaleStoredOne() throws {
        var restrictedProfile = UserEquipmentProfile()
        restrictedProfile.availability[.barbell] = .available
        restrictedProfile.confirmRemainingAsUnavailable()

        var fullProfile = UserEquipmentProfile()
        for item in EquipmentItem.allCases {
            fullProfile.availability[item] = .available
            if item.supportsCount { fullProfile.counts[item] = 2 }
        }

        let originalInput = input([selection(.barbell, days: 4, experience: .advanced)])
        let plan = try XCTUnwrap(buildPlan(from: originalInput, equipmentProfile: fullProfile))

        let expected = PlanGenerator.generate(from: originalInput.withEquipmentProfile(restrictedProfile))
        let expectedNamesBySequenceIndex = Dictionary(
            uniqueKeysWithValues: expected.days.map { ($0.spec.sequenceIndex, Set($0.spec.exercises.map(\.name))) }
        )

        try PlanGeneratorInstantiator.recalculate(plan, in: context, equipmentProfile: restrictedProfile)

        let workoutDays = plan.days.filter { $0.type != .rest }
        XCTAssertFalse(workoutDays.isEmpty)
        for day in workoutDays {
            let sequenceIndex = try XCTUnwrap(day.generatorSequenceIndex)
            XCTAssertEqual(Set(day.activeExercises.map(\.name)), expectedNamesBySequenceIndex[sequenceIndex] ?? [],
                           "recalculate muss mit dem frisch uebergebenen Profil rechnen, nicht mit dem im Plan eingefrorenen `fullProfile`")
        }
    }

    /// `equipmentProfile: nil` (kein Aufrufer liefert ein frisches Profil) darf
    /// das bisherige Verhalten nicht veraendern - identisch zum Aufruf ganz
    /// ohne den neuen Parameter (alle anderen Tests in dieser Datei).
    func testRecalculateWithNilEquipmentProfileOverrideKeepsStoredProfileBehavior() throws {
        var restrictedProfile = UserEquipmentProfile()
        restrictedProfile.availability[.barbell] = .available
        restrictedProfile.confirmRemainingAsUnavailable()

        let originalInput = input([selection(.barbell, days: 4, experience: .advanced)])
        let plan = try XCTUnwrap(buildPlan(from: originalInput, equipmentProfile: restrictedProfile))

        try PlanGeneratorInstantiator.recalculate(plan, in: context, equipmentProfile: nil)

        let usedNames = Set(plan.days.flatMap { $0.activeExercises.map(\.name) })
        XCTAssertFalse(usedNames.contains("T-Bar Row"), "ohne Override muss weiterhin das gespeicherte (restriktive) Profil gelten")
        XCTAssertFalse(usedNames.contains("Trap Bar Deadlift"), "ohne Override muss weiterhin das gespeicherte (restriktive) Profil gelten")
    }

    /// Review PR #309 ("Recalculate und Persistenz", Punkt 4): ein ERFOLGREICHER
    /// Equipment-Wechsel muss den NEUEN Stand auch fuer eine ZWEITE, override-lose
    /// Recalculate persistieren - sonst faellt genau dieser zweite Aufruf still auf das
    /// laengst ueberholte Erzeugungs-Profil zurueck, obwohl der erste Aufruf das neue
    /// Profil bereits erfolgreich angewandt hat. Barbell→Band→(kein Override): muss bei
    /// Band bleiben, NIE zu Barbell zurueckspringen.
    func testRecalculateWithoutOverrideReusesTheMostRecentlyAppliedProfileNotTheOriginal() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.barbell, days: 2)]), equipmentProfile: equipmentProfile(only: [.barbell])
        ))
        XCTAssertEqual(equipmentCategories(in: plan), [.barbell])

        let bandProfile = equipmentProfile(only: [.resistanceBand])
        let firstSummary = try PlanGeneratorInstantiator.recalculate(plan, in: context, equipmentProfile: bandProfile)
        assertEquipmentSwitchInvariants(plan: plan, summary: firstSummary, target: .band, profile: bandProfile)

        // Zweiter Aufruf OHNE Override darf nicht auf das urspruengliche Barbell-Profil
        // zurueckfallen - dieselben Invarianten (insbesondere `isSubset(of: [.band,
        // .bodyweight])`) schliessen ein Wiederauftauchen von `.barbell` aus.
        let secondSummary = try PlanGeneratorInstantiator.recalculate(plan, in: context, equipmentProfile: nil)
        assertEquipmentSwitchInvariants(plan: plan, summary: secondSummary, target: .band, profile: bandProfile)
    }

    // MARK: - Unabhaengiges Review PR #309 ("Equipment-Wechsel bei Recalculate", Issue #308):
    // `withEquipmentProfile` muss `selections[].kind`/`.equipmentPool` zielorientiert aus dem
    // NEUEN Profil neu ableiten statt nur `equipmentProfile` selbst auszutauschen - siehe
    // dortige Dokumentation fuer die genaue Herleitung des Fehlerbilds.

    /// Deterministisches Profil fuer die Tests unten - GENAU die uebergebenen Items
    /// `.available` (Stueckzahl 2, falls zaehlbar), alles andere explizit `.unavailable` (nie
    /// `.unknown` - das wuerde ueber die Kleene-Logik in `ExerciseRequirement.evaluate` zu
    /// unentschiedenen statt eindeutig ausgeschlossenen Kandidaten fuehren und die Tests nicht
    /// deterministisch machen).
    private func equipmentProfile(only items: [EquipmentItem]) -> UserEquipmentProfile {
        var profile = UserEquipmentProfile()
        for item in items {
            profile.availability[item] = .available
            if item.supportsCount { profile.counts[item] = 2 }
        }
        profile.confirmRemainingAsUnavailable()
        return profile
    }

    /// Grobe Equipment-Kategorien, die in den aktuell aktiven Uebungen eines Plans tatsaechlich
    /// vorkommen - `Exercise` traegt selbst kein `.equipment`-Feld, nur den Katalog-Namen
    /// (siehe `Exercise.name`-Dokumentation), daher der Ruecklookup ueber `ExerciseLibraryData`.
    private func equipmentCategories(in plan: TrainingPlan) -> Set<Equipment> {
        Set(plan.days.flatMap { day in
            day.activeExercises.compactMap { exercise in
                ExerciseLibraryData.all.first { $0.name == exercise.name }?.equipment
            }
        })
    }

    /// Review PR #309 ("CI-Fix substanziell korrekt lösen", Punkt 1): eine aktive Uebung OHNE
    /// eigenes `equipmentRequirement` (z.B. eine reine Koerpergewicht-Uebung) erfuellt dieses
    /// vacuous - es gibt nichts, das sie verletzen koennte. NUR eine Uebung MIT Requirement,
    /// das gegen `profile` nicht `.isSatisfied` ist, zaehlt als Verletzung.
    private func allActiveExercisesSatisfyRequirements(in plan: TrainingPlan, against profile: UserEquipmentProfile) -> Bool {
        let specs = ProgramInstantiator.libraryLookupSpecs()
        return plan.days.flatMap(\.activeExercises).allSatisfy { exercise in
            guard let requirement = specs[exercise.name]?.equipmentRequirement else { return true }
            return requirement.evaluate(against: profile).isSatisfied
        }
    }

    /// Review PR #309 woertlich: "Bodyweight-Ergaenzungsuebungen sind AUSDRUECKLICH ERLAUBT" -
    /// `legacyEquipmentPreferences` nimmt IMMER `.bodyweight` mit in den Equipment-Pool auf
    /// (siehe dortige Dokumentation), der Generator darf also legitim mit der Zielkategorie
    /// mischen. Eine strikte Kategorie-Gleichheit (die alte Pruefung) verletzt das faelschlich;
    /// diese fuenf Pruefungen pruefen stattdessen exakt das, was der Review verlangt: (a)
    /// gewuenschte Ausstattung tatsaechlich genutzt, (b) keine nicht verfuegbare Ausstattung
    /// genutzt (nur Ziel + Bodyweight erlaubt), (c) kein unbeabsichtigter Rein-Bodyweight-Plan,
    /// (d) exakte Tagesanzahl, (e) alle EquipmentRequirements erfuellt.
    private func assertEquipmentSwitchInvariants(
        plan: TrainingPlan, summary: PlanGeneratorInstantiator.RecalculateSummary, target: Equipment, profile: UserEquipmentProfile,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let categories = equipmentCategories(in: plan)
        XCTAssertEqual(summary.rewrittenCount, 2, "beide Tage muessen umgeschrieben werden, nicht stillschweigend uebersprungen", file: file, line: line)
        XCTAssertEqual(summary.skippedDueToUnresolvableEquipmentCount, 0, file: file, line: line)
        XCTAssertTrue(categories.contains(target), "die gewuenschte Ausstattung (\(target)) muss tatsaechlich genutzt werden, nicht nur Bodyweight", file: file, line: line)
        XCTAssertTrue(categories.isSubset(of: [target, .bodyweight]), "nur Zielkategorie + erlaubte Bodyweight-Ergaenzung, keine andere/nicht verfuegbare Ausstattung: \(categories)", file: file, line: line)
        XCTAssertNotEqual(categories, [.bodyweight], "ohne jede Nutzung der gewuenschten Ausstattung waere das ein unbeabsichtigter Rein-Bodyweight-Plan", file: file, line: line)
        XCTAssertTrue(allActiveExercisesSatisfyRequirements(in: plan, against: profile), "jede aktive Uebung muss ihr eigenes EquipmentRequirement gegen das neue Profil erfuellen", file: file, line: line)
    }

    func testRecalculateReDerivesDumbbellToBand() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.dumbbell, days: 2)]), equipmentProfile: equipmentProfile(only: [.dumbbell])
        ))
        XCTAssertEqual(equipmentCategories(in: plan), [.dumbbell])

        let bandProfile = equipmentProfile(only: [.resistanceBand])
        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context, equipmentProfile: bandProfile)
        assertEquipmentSwitchInvariants(plan: plan, summary: summary, target: .band, profile: bandProfile)
    }

    func testRecalculateReDerivesBarbellToMachine() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.barbell, days: 2)]), equipmentProfile: equipmentProfile(only: [.barbell])
        ))
        XCTAssertEqual(equipmentCategories(in: plan), [.barbell])

        let machineProfile = equipmentProfile(only: [.machineStation])
        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context, equipmentProfile: machineProfile)
        assertEquipmentSwitchInvariants(plan: plan, summary: summary, target: .machine, profile: machineProfile)
    }

    func testRecalculateReDerivesMachineToCable() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.machine, days: 2)]), equipmentProfile: equipmentProfile(only: [.machineStation])
        ))
        XCTAssertEqual(equipmentCategories(in: plan), [.machine])

        let cableProfile = equipmentProfile(only: [.cableStation])
        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context, equipmentProfile: cableProfile)
        assertEquipmentSwitchInvariants(plan: plan, summary: summary, target: .cable, profile: cableProfile)
    }

    func testRecalculateReDerivesGymEquipmentToNoEquipment() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.barbell, days: 2)]), equipmentProfile: equipmentProfile(only: [.barbell])
        ))
        XCTAssertEqual(equipmentCategories(in: plan), [.barbell])

        let summary = try PlanGeneratorInstantiator.recalculate(
            plan, in: context, equipmentProfile: equipmentProfile(only: [])
        )
        XCTAssertEqual(summary.rewrittenCount, 2)
        XCTAssertEqual(summary.skippedDueToUnresolvableEquipmentCount, 0)
        XCTAssertEqual(equipmentCategories(in: plan), [.bodyweight],
                       "ohne jede Ausstattung muss auf Koerpergewicht zurueckgefallen werden, nicht leer bleiben")
    }

    /// "Erweiterung statt Einschraenkung der Ausstattung" (Review woertlich): ohne die
    /// Neuableitung bliebe die Selection bei `.dumbbell` eingefroren stehen, ganz gleich was
    /// das neue, GROESSERE Profil zusaetzlich erlaubt - eine Equipment-ERWEITERUNG haette dann
    /// (anders als eine Einschraenkung, die immerhin leere Kandidaten-Pools sichtbar macht)
    /// ueberhaupt keinen beobachtbaren Effekt gehabt.
    func testRecalculateReDerivesOnEquipmentExpansion() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.dumbbell, days: 2)]), equipmentProfile: equipmentProfile(only: [.dumbbell])
        ))
        XCTAssertEqual(equipmentCategories(in: plan), [.dumbbell])

        let expandedProfile = equipmentProfile(only: [.dumbbell, .barbell])
        let summary = try PlanGeneratorInstantiator.recalculate(plan, in: context, equipmentProfile: expandedProfile)
        let categories = equipmentCategories(in: plan)
        XCTAssertEqual(summary.rewrittenCount, 2)
        XCTAssertEqual(summary.skippedDueToUnresolvableEquipmentCount, 0)
        XCTAssertTrue(categories.contains(.barbell),
                       "eine Equipment-ERWEITERUNG muss sich auswirken (Barbell tatsaechlich genutzt), nicht nur eine Einschraenkung")
        XCTAssertTrue(categories.isSubset(of: [.dumbbell, .barbell, .bodyweight]),
                       "nur die erweiterte Ausstattung + erlaubte Bodyweight-Ergaenzung, keine andere: \(categories)")
        XCTAssertTrue(allActiveExercisesSatisfyRequirements(in: plan, against: expandedProfile),
                       "jede aktive Uebung muss ihr eigenes EquipmentRequirement gegen das erweiterte Profil erfuellen")
    }

    /// Hybrid-artige Auswahl (Kraft + Ausdauer in derselben `PlanGeneratorInput`): die
    /// Equipment-Neuableitung betrifft ausschliesslich Nicht-Cardio-Selections - die
    /// Ausdauerdisziplin (hier Laufen) muss unveraendert erhalten bleiben.
    func testRecalculateHybridPlanOnlyReDerivesStrengthNotEndurance() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.dumbbell, days: 2), selection(.running, days: 1)]),
            equipmentProfile: equipmentProfile(only: [.dumbbell])
        ))
        XCTAssertEqual(plan.days.filter { $0.type != .rest }.count, 3)
        XCTAssertTrue(equipmentCategories(in: plan).contains(.dumbbell))

        let summary = try PlanGeneratorInstantiator.recalculate(
            plan, in: context, equipmentProfile: equipmentProfile(only: [.resistanceBand])
        )
        XCTAssertEqual(summary.rewrittenCount, 3)
        XCTAssertEqual(summary.skippedDueToUnresolvableEquipmentCount, 0)
        XCTAssertTrue(equipmentCategories(in: plan).contains(.band), "Kraft-Selection muss auf Band umgestellt werden")
        XCTAssertFalse(equipmentCategories(in: plan).contains(.dumbbell), "Kurzhantel darf nach dem Wechsel nicht mehr vorkommen")
        XCTAssertTrue(plan.days.contains { $0.enduranceSportKind == .running },
                      "Ausdauer-Selection bleibt von der Equipment-Neuableitung unberuehrt")
    }

    /// "Kein ausfuehrbarer Kandidatenpool": eine FREIE (nicht fixierte) Selection kann das
    /// praktisch nie erreichen - `preferredStrengthKind(s)` faellt immer auf `.bodyweight`
    /// zurueck, und der Katalog hat immer mindestens eine Koerpergewichts-Uebung. Der real
    /// erreichbare Fall ist ein MANUELL FIXIERTER Tag (Fingerprint weicht ab, "neu rechnen"
    /// darf ihn nie anfassen), dessen BEREITS EINGETRAGENE Uebungen das neue Profil nicht mehr
    /// erfuellen - siehe `recalculate`s "Fall 'fixierte Trainingstage'"-Kommentar.
    func testRecalculateReportsUnresolvableEquipmentForManuallyFixedDay() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.barbell, days: 1)]), equipmentProfile: equipmentProfile(only: [.barbell])
        ))
        let day = try XCTUnwrap(plan.days.first { $0.type != .rest })
        // Simuliert eine manuelle Fixierung ueber ExerciseEditorView.
        day.activeExercises.first?.sets += 1
        XCTAssertNotEqual(day.generationFingerprint, day.currentContentFingerprint,
                          "Testvoraussetzung: der Tag muss als manuell fixiert gelten")

        let summary = try PlanGeneratorInstantiator.recalculate(
            plan, in: context, equipmentProfile: equipmentProfile(only: [.resistanceBand])
        )
        XCTAssertEqual(summary.rewrittenCount, 0, "fixierter Tag darf nicht neu geschrieben werden")
        XCTAssertEqual(summary.skippedDueToUnresolvableEquipmentCount, 1,
                       "fixierter Tag, dessen Uebungen das neue Profil nicht mehr erfuellen, muss sichtbar gemeldet werden")
    }

    /// Fixierte UND bereits trainierte Tage bleiben BEIDE unangetastet - mit je eigener,
    /// unterscheidbarer sichtbarer Erklaerung im `RecalculateSummary`.
    func testRecalculateProtectsFixedAndHistoriedDaysAcrossEquipmentChange() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.barbell, days: 3)]), equipmentProfile: equipmentProfile(only: [.barbell])
        ))
        let workoutDays = plan.days.filter { $0.type != .rest }
        XCTAssertEqual(workoutDays.count, 3)

        let fixedDay = workoutDays[0]
        let fixedDayOriginalExerciseIDs = Set(fixedDay.activeExercises.map(\.persistentModelID))
        fixedDay.activeExercises.first?.sets += 1

        let historiedDay = workoutDays[1]
        let historiedDayOriginalExerciseIDs = Set(historiedDay.activeExercises.map(\.persistentModelID))
        context.insert(WorkoutSession(isCompleted: true, day: historiedDay))

        let summary = try PlanGeneratorInstantiator.recalculate(
            plan, in: context, equipmentProfile: equipmentProfile(only: [.resistanceBand])
        )

        XCTAssertEqual(summary.rewrittenCount, 1, "nur der dritte, unangetastete Tag darf umgestellt werden")
        XCTAssertEqual(summary.skippedDueToHistoryCount, 1)
        XCTAssertEqual(summary.skippedDueToUnresolvableEquipmentCount, 1,
                       "der fixierte Tag erfuellt das neue Profil nicht mehr - muss sichtbar sein")
        XCTAssertEqual(Set(fixedDay.activeExercises.map(\.persistentModelID)), fixedDayOriginalExerciseIDs)
        XCTAssertEqual(Set(historiedDay.activeExercises.map(\.persistentModelID)), historiedDayOriginalExerciseIDs)
    }

    /// Spiegelbild zu `testRecalculateRevertRestoresPreviousEnduranceSportKindOnSaveFailure`
    /// oben, hier gezielt fuer einen durch eine ECHTE Equipment-Aenderung ausgeloesten
    /// Tagesinhalts-Wechsel: schlaegt der Save fehl, muss `revert(...)` auch diese Uebungs-
    /// Ersetzung vollstaendig zuruecknehmen, nicht nur die bisher getesteten Einzelfelder.
    func testRecalculateEquipmentChangeFullyRollsBackOnSaveFailure() throws {
        let plan = try XCTUnwrap(buildPlan(
            from: input([selection(.dumbbell, days: 2)]), equipmentProfile: equipmentProfile(only: [.dumbbell])
        ))
        let originalExerciseIDsByDay = Dictionary(uniqueKeysWithValues: plan.days.filter { $0.type != .rest }.map {
            ($0.persistentModelID, Set($0.activeExercises.map(\.persistentModelID)))
        })
        let originalCategories = equipmentCategories(in: plan)

        PlanGeneratorInstantiator.saveOverrideForTesting = { _ in throw TestSaveError() }
        XCTAssertThrowsError(try PlanGeneratorInstantiator.recalculate(
            plan, in: context, equipmentProfile: equipmentProfile(only: [.resistanceBand])
        ))

        XCTAssertEqual(equipmentCategories(in: plan), originalCategories,
                       "nach einem fehlgeschlagenen Save muss der alte Equipment-Stand vollstaendig wiederhergestellt sein")
        // Review PR #309 Runde 5 (Issue #308), Punkt 4: `plan.generatorInput` selbst ist Teil
        // dieses Rollbacks - ein gescheiterter Versuch darf es nicht auf das NEUE (nie
        // gespeicherte) Profil stehen lassen, sonst faellt ein spaeterer, diesmal
        // erfolgreicher Override-loser Aufruf auf einen Stand zurueck, der nie wirklich galt.
        XCTAssertEqual(plan.generatorInput?.equipmentProfile?.availability(for: .dumbbell), .available,
                       "generatorInput muss nach dem Rollback weiterhin das urspruengliche Dumbbell-Profil tragen")
        XCTAssertEqual(plan.generatorInput?.equipmentProfile?.availability(for: .resistanceBand), .unavailable,
                       "generatorInput darf das gescheiterte Band-Profil nicht uebernommen haben")
        for day in plan.days.filter({ $0.type != .rest }) {
            XCTAssertEqual(Set(day.activeExercises.map(\.persistentModelID)), originalExerciseIDsByDay[day.persistentModelID],
                           "kein Tag darf nach dem Rollback eine andere Uebungs-Identitaet haben")
        }
    }
}
#endif
