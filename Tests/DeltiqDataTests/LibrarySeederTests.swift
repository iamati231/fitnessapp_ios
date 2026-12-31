#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// README 2.35: `LibrarySeeder` selbst hatte bisher keine Tests - genau das
/// liess den Bug durchrutschen, den der Review vor dem Commit gefunden hat
/// (`seedIfNeeded` seedet nur ein komplett leeres Library-Set; neue
/// `ExerciseLibraryData.all`-Eintraege wie "Run Interval"/"Cycling Interval"
/// waren fuer jeden Bestandsnutzer dauerhaft unsichtbar im Bibliotheks-
/// Picker, weil der ausschliesslich die persistierte `ExerciseTemplate`-
/// Tabelle abfragt, nicht `ExerciseLibraryData.all` direkt).
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class LibrarySeederTests: XCTestCase {

    var container: ModelContainer!

    override func setUpWithError() throws {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: config)
    }

    override func tearDownWithError() throws {
        container = nil
    }

    private var context: ModelContext { container.mainContext }

    private func systemTemplateNames() -> Set<String> {
        let descriptor = FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.isCustom == false })
        return Set(((try? context.fetch(descriptor)) ?? []).map(\.name))
    }

    // MARK: - seedIfNeeded

    func testSeedIfNeededPopulatesEmptyLibrary() {
        XCTAssertTrue(LibrarySeeder.seedIfNeeded(in: context))
        XCTAssertEqual(systemTemplateNames(), Set(ExerciseLibraryData.all.map(\.name)))
    }

    func testSeedIfNeededIsNoOpWhenSystemTemplatesAlreadyExist() {
        XCTAssertTrue(LibrarySeeder.seedIfNeeded(in: context))
        XCTAssertFalse(LibrarySeeder.seedIfNeeded(in: context), "zweiter Aufruf darf nicht erneut seeden")
        XCTAssertEqual(systemTemplateNames().count, ExerciseLibraryData.all.count, "keine Duplikate durch doppeltes Seeden")
    }

    // MARK: - README 2.35: backfillNewLibraryEntriesIfNeeded

    /// Simuliert einen Bestandsnutzer: die persistierte Library wurde vor
    /// "Run Interval"/"Cycling Interval" geseedet (beide Namen fehlen), der
    /// Rest ist wie gewohnt vorhanden. `seedIfNeeded` wuerde hier nichts tun
    /// (`existing > 0`) - genau der Bug, den der Backfill beheben muss.
    private func seedLibraryMissing(_ missingNames: Set<String>) {
        for spec in ExerciseLibraryData.all where !missingNames.contains(spec.name) {
            context.insert(ExerciseTemplate(
                name: spec.name,
                equipment: spec.equipment,
                primaryMuscle: spec.primaryMuscle,
                isCustom: false,
                difficultyLevel: spec.difficultyLevel,
                isSystemCompound: spec.isSystemCompound,
                isTimeBased: spec.isTimeBased,
                isCardio: spec.isCardio,
                localizationKey: spec.localizationKey,
                isSystemProvided: true
            ))
        }
    }

    func testBackfillAddsExerciseMissingSinceLastSeed() {
        seedLibraryMissing(["Run Interval", "Cycling Interval"])
        XCTAssertFalse(systemTemplateNames().contains("Run Interval"))

        let updated = LibrarySeeder.backfillNewLibraryEntriesIfNeeded(in: context)

        XCTAssertEqual(updated, 2)
        XCTAssertEqual(systemTemplateNames(), Set(ExerciseLibraryData.all.map(\.name)), "Bestandsnutzer muss nach dem Backfill die volle aktuelle Library haben")
    }

    /// Regressionsschutz fuer den konkreten README-2.35-Fall: nicht nur der
    /// Name muss ankommen, sondern auch `isTimeBased`/`isCardio` - sonst
    /// zeigt `TimedWorkoutPlayerView` "Wdh." statt "Sek." fuer die neue
    /// wiederholte Cardio-Runde.
    func testBackfilledEntryCarriesIsTimeBasedAndIsCardioFlags() {
        seedLibraryMissing(["Run Interval"])
        LibrarySeeder.backfillNewLibraryEntriesIfNeeded(in: context)

        let descriptor = FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.name == "Run Interval" })
        let template = try? context.fetch(descriptor).first
        XCTAssertEqual(template?.isTimeBased, true)
        XCTAssertEqual(template?.isCardio, true)
    }

    func testBackfillIsIdempotent() {
        seedLibraryMissing(["Run Interval", "Cycling Interval"])
        LibrarySeeder.backfillNewLibraryEntriesIfNeeded(in: context)
        let secondPassUpdated = LibrarySeeder.backfillNewLibraryEntriesIfNeeded(in: context)

        XCTAssertEqual(secondPassUpdated, 0, "zweiter Aufruf darf nichts mehr finden")
        XCTAssertEqual(systemTemplateNames().count, ExerciseLibraryData.all.count, "keine Duplikate durch doppelten Backfill")
    }

    func testBackfillIsNoOpRightAfterAFreshSeed() {
        LibrarySeeder.seedIfNeeded(in: context)
        let updated = LibrarySeeder.backfillNewLibraryEntriesIfNeeded(in: context)
        XCTAssertEqual(updated, 0, "frisch geseedete Library hat schon alle aktuellen Eintraege")
    }

    /// Custom-Uebungen (User-erstellt) duerfen den Backfill nicht
    /// beeinflussen - er filtert auf `isCustom == false` und arbeitet
    /// ausschliesslich gegen `ExerciseLibraryData.all`.
    func testBackfillDoesNotTouchCustomTemplates() {
        seedLibraryMissing(["Run Interval", "Cycling Interval"])
        context.insert(ExerciseTemplate(name: "Meine eigene Uebung", equipment: .bodyweight, primaryMuscle: .core, isCustom: true))

        _ = LibrarySeeder.backfillNewLibraryEntriesIfNeeded(in: context)

        let customDescriptor = FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.isCustom == true })
        let customTemplates = (try? context.fetch(customDescriptor)) ?? []
        XCTAssertEqual(customTemplates.count, 1)
        XCTAssertEqual(customTemplates.first?.name, "Meine eigene Uebung")
    }

    // MARK: - Bugfix (Geraetetest): deduplicateTemplatesIfNeeded

    /// Kernszenario des gemeldeten Bugs: 5 identische System-Templates fuer
    /// "Bankdruecken" (entstanden durch den behobenen Fetch-Fehler-Bug, der
    /// `seedIfNeeded` bei jedem Start erneut seeden liess) muessen auf genau
    /// 1 reduziert werden.
    func testDeduplicateRemovesExcessSystemTemplateCopies() {
        for _ in 0..<5 {
            context.insert(ExerciseTemplate(
                name: "Bench Press", equipment: .barbell, primaryMuscle: .chest,
                isCustom: false, localizationKey: "exercise.name.benchpress"
            ))
        }

        let removed = LibrarySeeder.deduplicateTemplatesIfNeeded(in: context)

        XCTAssertEqual(removed, 4)
        let descriptor = FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.name == "Bench Press" })
        XCTAssertEqual(try context.fetchCount(descriptor), 1)
    }

    /// Ein Custom-Template mit zufaellig demselben Namen wie eine System-
    /// Uebung darf niemals geloescht werden — Nutzer duerfen bewusst eigene
    /// Uebungen gleich benennen wie eine Library-Uebung.
    func testDeduplicateNeverTouchesCustomTemplateWithSameName() {
        context.insert(ExerciseTemplate(name: "Bench Press", equipment: .barbell, primaryMuscle: .chest, isCustom: false))
        context.insert(ExerciseTemplate(name: "Bench Press", equipment: .barbell, primaryMuscle: .chest, isCustom: false))
        let custom = ExerciseTemplate(name: "Bench Press", equipment: .dumbbell, primaryMuscle: .chest, isCustom: true)
        context.insert(custom)

        let removed = LibrarySeeder.deduplicateTemplatesIfNeeded(in: context)

        XCTAssertEqual(removed, 1, "nur das ueberzaehlige System-Duplikat, nicht das Custom-Template")
        let customDescriptor = FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.isCustom == true })
        XCTAssertEqual(try context.fetchCount(customDescriptor), 1)
        XCTAssertEqual(try context.fetch(customDescriptor).first?.id, custom.id)
    }

    func testDeduplicateIsIdempotent() {
        for _ in 0..<3 {
            context.insert(ExerciseTemplate(name: "Back Squat", equipment: .barbell, primaryMuscle: .quads, isCustom: false))
        }
        _ = LibrarySeeder.deduplicateTemplatesIfNeeded(in: context)
        let secondPass = LibrarySeeder.deduplicateTemplatesIfNeeded(in: context)
        XCTAssertEqual(secondPass, 0, "zweiter Aufruf darf nichts mehr finden")
    }

    /// Mehrere unterschiedlich benannte Dubletten-Gruppen gleichzeitig —
    /// stellt sicher, dass die Gruppierung nicht uebergreifend verwechselt.
    func testDeduplicateHandlesMultipleNameGroupsIndependently() {
        for _ in 0..<3 {
            context.insert(ExerciseTemplate(name: "Bench Press", equipment: .barbell, primaryMuscle: .chest, isCustom: false))
        }
        for _ in 0..<2 {
            context.insert(ExerciseTemplate(name: "Back Squat", equipment: .barbell, primaryMuscle: .quads, isCustom: false))
        }
        context.insert(ExerciseTemplate(name: "Klimmzug", equipment: .bodyweight, primaryMuscle: .back, isCustom: false))

        let removed = LibrarySeeder.deduplicateTemplatesIfNeeded(in: context)

        XCTAssertEqual(removed, 3, "2 ueberzaehlige Bankdruecken + 1 ueberzaehlige Kniebeuge")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.name == "Bench Press" })), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.name == "Back Squat" })), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.name == "Klimmzug" })), 1)
    }

    // MARK: - Issue #29: backfillExerciseEnduranceSportKindIfNeeded

    /// Kernszenario: Exercise mit exerciseTemplateID, die auf ein System-Template
    /// mit gesetztem Running-Sporttyp zeigt, bekommt .running zugewiesen.
    func testBackfillExerciseSportKindUsesTemplateIDForRunning() throws {
        let template = ExerciseTemplate(
            name: "Easy Run", equipment: .bodyweight, primaryMuscle: .quads,
            isCardio: true, enduranceSportKind: .running, isSystemProvided: true
        )
        context.insert(template)
        let day = TrainingDay(name: "Run", weekday: 1, type: .fullBody)
        context.insert(day)
        let exercise = Exercise(name: "Easy Run", exerciseTemplateID: template.id, isCardio: true, day: day)
        context.insert(exercise)
        try context.save()

        let updated = LibrarySeeder.backfillExerciseEnduranceSportKindIfNeeded(in: context)

        XCTAssertEqual(updated, 1)
        XCTAssertEqual(exercise.enduranceSportKind, .running)
    }

    /// Cycling-Template wird als .cycling klassifiziert, nicht als Running.
    func testBackfillExerciseSportKindUsesTemplateIDForCycling() throws {
        let template = ExerciseTemplate(
            name: "Outdoor Cycling", equipment: .bodyweight, primaryMuscle: .quads,
            isCardio: true, enduranceSportKind: .cycling, isSystemProvided: true
        )
        context.insert(template)
        let day = TrainingDay(name: "Bike", weekday: 2, type: .fullBody)
        context.insert(day)
        let exercise = Exercise(name: "Outdoor Cycling", exerciseTemplateID: template.id, isCardio: true, day: day)
        context.insert(exercise)
        try context.save()

        LibrarySeeder.backfillExerciseEnduranceSportKindIfNeeded(in: context)

        XCTAssertEqual(exercise.enduranceSportKind, .cycling)
    }

    /// Custom-Übung mit identischem Namen bleibt nil — kein Namensraten.
    func testBackfillExerciseSportKindIgnoresCustomWithSameName() throws {
        let customTemplate = ExerciseTemplate(
            name: "Easy Run", equipment: .bodyweight, primaryMuscle: .quads,
            isCustom: true, isCardio: true, isSystemProvided: false
        )
        context.insert(customTemplate)
        let day = TrainingDay(name: "Run", weekday: 1, type: .fullBody)
        context.insert(day)
        let exercise = Exercise(name: "Easy Run", exerciseTemplateID: customTemplate.id, isCardio: true, day: day)
        context.insert(exercise)
        try context.save()

        let updated = LibrarySeeder.backfillExerciseEnduranceSportKindIfNeeded(in: context)

        XCTAssertEqual(updated, 0, "Custom-Template ohne System-Sport-Tag darf nichts klassifizieren")
        XCTAssertNil(exercise.enduranceSportKind)
    }

    /// Exercise ohne exerciseTemplateID und ohne passendes System-Template bleibt nil.
    /// (Nach PR #303 greift der Name-Fallback, aber hier existiert kein System-Template,
    /// das den Namen "Easy Run" trüge — daher kein Treffer.)
    func testBackfillExerciseSportKindIgnoresExerciseWithoutTemplateID() throws {
        let day = TrainingDay(name: "Run", weekday: 1, type: .fullBody)
        context.insert(day)
        let exercise = Exercise(name: "Easy Run", isCardio: true, day: day)
        // exerciseTemplateID bleibt nil
        context.insert(exercise)
        try context.save()

        let updated = LibrarySeeder.backfillExerciseEnduranceSportKindIfNeeded(in: context)

        XCTAssertEqual(updated, 0)
        XCTAssertNil(exercise.enduranceSportKind)
    }

    /// Idempotenzprüfung: zweiter Aufruf verändert nichts mehr.
    func testBackfillExerciseSportKindIsIdempotent() throws {
        let template = ExerciseTemplate(
            name: "Easy Run", equipment: .bodyweight, primaryMuscle: .quads,
            isCardio: true, enduranceSportKind: .running, isSystemProvided: true
        )
        context.insert(template)
        let day = TrainingDay(name: "Run", weekday: 1, type: .fullBody)
        context.insert(day)
        let exercise = Exercise(name: "Easy Run", exerciseTemplateID: template.id, isCardio: true, day: day)
        context.insert(exercise)
        try context.save()

        LibrarySeeder.backfillExerciseEnduranceSportKindIfNeeded(in: context)
        let secondPass = LibrarySeeder.backfillExerciseEnduranceSportKindIfNeeded(in: context)

        XCTAssertEqual(secondPass, 0, "zweiter Aufruf darf nichts mehr aendern")
        XCTAssertEqual(exercise.enduranceSportKind, .running)
    }

    /// Review PL2-08: Korrekturen am Katalog erreichen auch bestehende Installationen; eigene Uebungen bleiben.
    func testSyncCatalogMetadataUpdatesSystemTemplatesOnly() throws {
        let spec = try XCTUnwrap(ExerciseLibraryData.byName["Easy Run"])
        let stale = ExerciseTemplate(name: spec.name, equipment: .barbell, primaryMuscle: .chest)
        let own = ExerciseTemplate(name: spec.name, equipment: .barbell, primaryMuscle: .chest, isCustom: true)
        context.insert(stale)
        context.insert(own)

        XCTAssertEqual(LibrarySeeder.syncCatalogMetadataIfNeeded(in: context), 1)
        XCTAssertEqual(stale.equipment, spec.equipment)
        XCTAssertEqual(stale.primaryMuscle, spec.primaryMuscle)
        XCTAssertEqual(stale.localizationKey, spec.localizationKey)
        XCTAssertEqual(own.equipment, .barbell)
        XCTAssertEqual(LibrarySeeder.syncCatalogMetadataIfNeeded(in: context), 0)
    }

    // MARK: - backfillCustomNamesIfNeeded (Plaene)

    /// Der frisch angelegte Leer-Plan ("Neuer Plan" + Katalog-Schluessel) ist
    /// kein Nutzer-Name. Ohne die Ausnahme im Backfill wuerde sein deutscher
    /// Name beim naechsten App-Start als `customName` festgeschrieben, und
    /// "New Plan"/"Yeni Plan" waere nie zu sehen.
    func testBackfillCustomNamesKeepsFreshBlankPlanUnnamed() {
        let plan = TrainingPlan(
            name: TrainingPlan.blankPlanName,
            localizationKey: TrainingPlan.blankPlanLocalizationKey
        )
        context.insert(plan)

        let updated = LibrarySeeder.backfillCustomNamesIfNeeded(in: context)

        XCTAssertEqual(updated, 0)
        XCTAssertNil(plan.customName)
    }

    /// Ein umbenannter Plan (Nutzer-Name im `name`-Feld, wie vor DEL-125)
    /// wird weiterhin als `customName` gesichert - auch wenn er noch den
    /// Katalog-Schluessel des Leer-Plans traegt.
    func testBackfillCustomNamesStillSecuresRenamedBlankPlan() {
        let plan = TrainingPlan(
            name: "Mein Push-Plan",
            localizationKey: TrainingPlan.blankPlanLocalizationKey
        )
        context.insert(plan)

        let updated = LibrarySeeder.backfillCustomNamesIfNeeded(in: context)

        XCTAssertEqual(updated, 1)
        XCTAssertEqual(plan.customName, "Mein Push-Plan")
    }

    /// Plaene ohne Schluessel (vor dieser Aenderung angelegt) behalten ihr
    /// bisheriges Verhalten: der Name gilt als Nutzer-Name.
    func testBackfillCustomNamesTreatsKeylessBlankPlanAsUserName() {
        let plan = TrainingPlan(name: TrainingPlan.blankPlanName)
        context.insert(plan)

        _ = LibrarySeeder.backfillCustomNamesIfNeeded(in: context)

        XCTAssertEqual(plan.customName, TrainingPlan.blankPlanName)
    }

    /// Review PL2-10: spontane und neue "+"-Tage sind von der App benannt. Festgeschrieben als eigener Name blieben
    /// sie in jeder Sprache deutsch; schon festgeschriebene spontane Tage werden wieder frei.
    func testBackfillCustomNamesLeavesAppNamedDaysTranslatable() {
        let spontaneous = TrainingDay(
            name: "Spontanes Training", weekday: 2, type: .custom, localizationKey: "session.adHoc.dayName"
        )
        let frozen = TrainingDay(name: "Spontanes Training", weekday: 3, type: .custom)
        frozen.customName = "Spontanes Training"
        let plan = TrainingPlan(name: "Plan", programType: "custom")
        context.insert(plan)
        let numbered = TrainingDay(
            name: "Tag 1", weekday: 2, type: .custom, plan: plan, localizationKey: "planEditor.day.numbered#1"
        )
        for day in [spontaneous, frozen, numbered] { context.insert(day) }

        _ = LibrarySeeder.backfillCustomNamesIfNeeded(in: context)

        XCTAssertNil(spontaneous.customName)
        XCTAssertNil(frozen.customName)
        XCTAssertNil(numbered.customName)
    }

    // MARK: - Bugfix (Audit): backfillPlanLocalizationKeysIfNeeded Tag-Level-Gate

    /// Ein Tag kann zurueckbleiben, obwohl sein Plan laengst einen Key hat -
    /// das urspruengliche Plan-Level-Gate (`plan.localizationKey == nil`)
    /// wuerde ihn nie wieder besuchen, weil sein Plan nicht mehr in `pending`
    /// auftaucht. Simuliert genau diesen Zustand direkt und bestaetigt, dass
    /// ein erneuter Aufruf den Tag trotzdem nachzieht.
    func testBackfillPlanLocalizationKeysCatchesDayLeftBehindByAnEarlierRun() throws {
        let template = ProgramTemplates.all.first!
        let daySpec = try XCTUnwrap(template.days.first { $0.type != .rest && $0.localizationKey != nil })
        let plan = TrainingPlan(name: template.name, programType: template.id, localizationKey: template.localizationKey)
        context.insert(plan)
        let day = TrainingDay(name: daySpec.name, weekday: 1, type: daySpec.type, plan: plan)
        context.insert(day)
        try context.save()

        let updated = LibrarySeeder.backfillPlanLocalizationKeysIfNeeded(in: context)

        XCTAssertEqual(updated, 0, "der Plan hatte schon einen Key, zaehlt nicht als neu aktualisiert")
        XCTAssertEqual(day.localizationKey, daySpec.localizationKey, "der zurueckgebliebene Tag muss trotzdem nachgezogen werden")
        XCTAssertEqual(plan.localizationKey, template.localizationKey, "der bereits gesetzte Plan-Key bleibt unangetastet")
    }

    // MARK: - Issue #29: Migrationsketten-Reihenfolge

    /// HealthKit-importierte Exercises haben exerciseTemplateID == nil, weil
    /// ExerciseTemplateIDBackfill.doneKey bereits gesetzt war. Der Name-Fallback
    /// gegen persistierte System-Templates heilt diese Luecke in einem Zug.
    func testBackfillSportKindViaNameFallbackForHealthKitExercisesWithoutTemplateID() throws {
        let template = ExerciseTemplate(
            name: "Easy Run", equipment: .bodyweight, primaryMuscle: .quads,
            isCardio: true, enduranceSportKind: .running, isSystemProvided: true
        )
        context.insert(template)
        let day = TrainingDay(name: "Run", weekday: 1, type: .fullBody)
        context.insert(day)
        // HealthKit-Import: Exercise ohne exerciseTemplateID, Name passt auf System-Template
        let exercise = Exercise(name: "Easy Run", isCardio: true, day: day)
        context.insert(exercise)
        try context.save()

        // Name-Fallback: ohne Template-ID, aber Name trifft System-Template → bekommt .running
        let firstPass = LibrarySeeder.backfillExerciseEnduranceSportKindIfNeeded(in: context)
        XCTAssertEqual(firstPass, 1, "Name-Fallback soll HealthKit-Exercise ohne Template-ID klassifizieren")
        XCTAssertEqual(exercise.enduranceSportKind, .running)

        // Idempotenz: zweiter Aufruf veraendert nichts (Predicate filtert nil-Eintraege)
        let secondPass = LibrarySeeder.backfillExerciseEnduranceSportKindIfNeeded(in: context)
        XCTAssertEqual(secondPass, 0)
    }

    /// PR #303 Kernszenario: Exercise hat exerciseTemplateID, die aber auf ein
    /// nicht mehr existierendes Template zeigt (Dedup-Migration hat das Original
    /// geloescht). Vor dem Fix griff der Name-Fallback nie, weil er hinter einem
    /// `exerciseTemplateID == nil`-Guard versteckt war. Nach dem Fix liefert
    /// `flatMap { sportKindByTemplateID[$0] }` nil fuer die verwaiste ID, und
    /// der `??`-Operator faellt auf `sportKindByName` durch.
    func testBackfillSportKindFallsBackToNameWhenTemplateIDIsStale() throws {
        let template = ExerciseTemplate(
            name: "Outdoor Run", equipment: .bodyweight, primaryMuscle: .quads,
            isCardio: true, enduranceSportKind: .running, isSystemProvided: true
        )
        context.insert(template)
        let day = TrainingDay(name: "Run", weekday: 1, type: .fullBody)
        context.insert(day)
        // exerciseTemplateID zeigt auf UUID ohne passendes Template (verwaist nach Dedup-Migration)
        let staleID = UUID()
        let exercise = Exercise(name: "Outdoor Run", exerciseTemplateID: staleID, isCardio: true, day: day)
        context.insert(exercise)
        try context.save()

        let firstPass = LibrarySeeder.backfillExerciseEnduranceSportKindIfNeeded(in: context)

        XCTAssertEqual(firstPass, 1, "Name-Fallback soll greifen wenn exerciseTemplateID ins Leere zeigt")
        XCTAssertEqual(exercise.enduranceSportKind, .running)

        // Idempotenz
        let secondPass = LibrarySeeder.backfillExerciseEnduranceSportKindIfNeeded(in: context)
        XCTAssertEqual(secondPass, 0)
    }

    // MARK: - Modul-7-Audit: backfillCustomExerciseMetadataIfNeeded darf nie ueber den Namen matchen

    /// Eine pending SYSTEM-Exercise (`primaryMuscleRaw == nil`, ID-Backfill
    /// bereits gelaufen → `exerciseTemplateID` zeigt korrekt auf das
    /// SYSTEM-Template) darf nicht die Metadaten eines voellig unverwandten
    /// CUSTOM-Templates bekommen, nur weil beide zufaellig denselben Namen
    /// tragen ("Kreuzheben"). Vorher matchte die Funktion rein ueber den
    /// Namen und haette hier faelschlich `.back`/`.barbell` ueberschrieben.
    func testNameCollisionWithACustomTemplateNeverOverwritesAnUnrelatedSystemExercise() throws {
        let systemTemplate = ExerciseTemplate(
            name: "Kreuzheben", equipment: .barbell, primaryMuscle: .back, isSystemProvided: true
        )
        context.insert(systemTemplate)
        let customTemplate = ExerciseTemplate(
            name: "Kreuzheben", equipment: .dumbbell, primaryMuscle: .quads, isCustom: true, isSystemProvided: false
        )
        context.insert(customTemplate)
        let day = TrainingDay(name: "Pull", weekday: 2, type: .pull)
        context.insert(day)
        // Altbestand: primaryMuscleRaw/equipmentRaw noch nicht nachgezogen,
        // aber exerciseTemplateID zeigt (vom bereits gelaufenen ID-Backfill)
        // korrekt auf das SYSTEM-Template, nicht auf das namensgleiche Custom.
        let exercise = Exercise(name: "Kreuzheben", exerciseTemplateID: systemTemplate.id, day: day)
        context.insert(exercise)
        try context.save()

        let updated = LibrarySeeder.backfillCustomExerciseMetadataIfNeeded(in: context)

        XCTAssertEqual(updated, 0, "eine System-Exercise darf nie vom Metadaten-Backfill angefasst werden")
        XCTAssertNil(exercise.primaryMuscle, "darf nicht faelschlich auf das Custom-Templates .quads gesetzt werden")
        XCTAssertNil(exercise.equipment, "darf nicht faelschlich auf das Custom-Templates .dumbbell gesetzt werden")
    }

    /// Gegenprobe: eine Exercise, die TATSAECHLICH von einem Custom-Template
    /// adoptiert wurde (ID stimmt ueberein), bekommt dessen Metadaten weiterhin
    /// korrekt nachgezogen — der Haupt-Zweck der Funktion bleibt erhalten.
    func testStillBackfillsMetadataForAnExerciseActuallyLinkedToItsCustomTemplate() throws {
        let customTemplate = ExerciseTemplate(
            name: "Mein Curl", equipment: .dumbbell, primaryMuscle: .biceps, isCustom: true, isSystemProvided: false
        )
        context.insert(customTemplate)
        let day = TrainingDay(name: "Pull", weekday: 2, type: .pull)
        context.insert(day)
        let exercise = Exercise(name: "Mein Curl", exerciseTemplateID: customTemplate.id, day: day)
        context.insert(exercise)
        try context.save()

        let updated = LibrarySeeder.backfillCustomExerciseMetadataIfNeeded(in: context)

        XCTAssertEqual(updated, 1)
        XCTAssertEqual(exercise.primaryMuscle, .biceps)
        XCTAssertEqual(exercise.equipment, .dumbbell)
    }

    /// Audit-Fund: `backfillPlanLocalizationKeysIfNeeded` baute `daySpecsByName`
    /// bisher per `Dictionary(uniqueKeysWithValues:)` — crasht, sobald ein
    /// Template zwei Tage mit identischem Namen hat. Fix nutzt dasselbe
    /// crash-sichere `uniquingKeysWith`-Muster wie `backfillCustomExerciseMetadataIfNeeded`.
    func testDaySpecsByNameConstructionSurvivesDuplicateDayNames() {
        let a = DaySpec(name: "Oberkörper", type: .push, sequenceIndex: 1, exercises: [])
        let b = DaySpec(name: "Oberkörper", type: .pull, sequenceIndex: 2, exercises: [])

        let daySpecsByName = Dictionary(
            [a, b].map { ($0.name, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        XCTAssertEqual(daySpecsByName.count, 1)
        XCTAssertEqual(daySpecsByName["Oberkörper"]?.type, .push, "erstes Vorkommen gewinnt")
    }

    // MARK: - backfillLogSnapshotsIfNeeded

    /// Qualitaetsaudit (Modul Nutrition/Body/Library-Rest): der Backfill zog
    /// `exerciseNameSnapshot` bisher nur aus `exercise.name`, nie aus
    /// `exercise.customName` - anders als die seit PR #234 korrigierte
    /// Haupt-Schreibstelle in `ExerciseLog.swift`. Da das Predicate auf
    /// `exerciseNameSnapshot == nil` filtert, haette ein betroffenes Log den
    /// falschen Namen dauerhaft festgeschrieben bekommen.
    func testBackfillLogSnapshotUsesCustomNameOverSystemName() throws {
        let day = TrainingDay(name: "Push", weekday: 1, type: .fullBody)
        context.insert(day)
        let exercise = Exercise(name: "Bankdruecken", customName: "Mein Bankdruecken-Variant", day: day)
        context.insert(exercise)
        let log = ExerciseLog(setIndex: 0, weight: 80, reps: 5, rir: 2, exercise: exercise)
        context.insert(log)
        log.exerciseNameSnapshot = nil
        try context.save()

        let updated = LibrarySeeder.backfillLogSnapshotsIfNeeded(in: context)

        XCTAssertEqual(updated, 1)
        XCTAssertEqual(log.exerciseNameSnapshot, "Mein Bankdruecken-Variant")
    }

    // MARK: - Issue #314: syncDeactivationFlagsIfNeeded

    /// Simuliert einen Bestandsnutzer, dessen Library VOR der T-Bar-Rudern-
    /// Deaktivierung geseedet wurde - `seedLibraryMissing` setzt `isDeactivated`
    /// nie (immer `false`), unabhaengig vom aktuellen Spec-Wert in
    /// `ExerciseLibraryData.all`, genau wie eine echte Bestandszeile vor dem
    /// ersten Sync.
    func testSyncDeactivationFlagsDeactivatesExistingRowWhenSpecBecameDeactivated() {
        seedLibraryMissing([])
        let descriptor = FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.name == "T-Bar Row" })
        XCTAssertEqual(try? context.fetch(descriptor).first?.isDeactivated, false, "Fixture-Annahme: Bestandszeile startet aktiv")

        let updated = LibrarySeeder.syncDeactivationFlagsIfNeeded(in: context)

        // Dynamisch statt hartkodiert (vgl. testSeedIfNeededIsNoOpWhenSystemTemplatesAlreadyExist):
        // seedLibraryMissing seedet JEDE Zeile mit isDeactivated=false, der Sync muss also
        // jede aktuell deaktivierte Spec im echten Katalog einmal umklappen, nicht nur "T-Bar Row".
        XCTAssertEqual(updated, ExerciseLibraryData.all.filter(\.isDeactivated).count)
        XCTAssertEqual(try? context.fetch(descriptor).first?.isDeactivated, true)
    }

    func testSyncDeactivationFlagsIsIdempotent() {
        seedLibraryMissing([])
        LibrarySeeder.syncDeactivationFlagsIfNeeded(in: context)
        let secondPassUpdated = LibrarySeeder.syncDeactivationFlagsIfNeeded(in: context)
        XCTAssertEqual(secondPassUpdated, 0, "zweiter Aufruf darf nichts mehr finden")
    }

    /// Bidirektional, kein Einmal-Backfill wie die uebrigen Funktionen in
    /// dieser Datei: eine Zeile, die lokal als deaktiviert markiert ist,
    /// obwohl die aktuelle Spec das nicht mehr vorsieht (z.B. eine fruehere
    /// Deaktivierung wurde in einem spaeteren PR zurueckgenommen), muss
    /// wieder re-aktiviert werden.
    func testSyncDeactivationFlagsReactivatesRowNoLongerFlaggedInSpec() {
        seedLibraryMissing([])
        let descriptor = FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.name == "Bench Press" })
        guard let template = try? context.fetch(descriptor).first else {
            return XCTFail("'Bankdrücken' fehlt im Katalog")
        }
        template.isDeactivated = true

        let updated = LibrarySeeder.syncDeactivationFlagsIfNeeded(in: context)

        // Bidirektional (siehe Doc-Kommentar oben): neben der erzwungenen
        // "Bench Press"-Reaktivierung klappt derselbe Sync-Lauf auch jede andere
        // Zeile um, deren Spec aktuell isDeactivated=true ist (seedLibraryMissing
        // seedet alle als false) - dynamisch statt hartkodiert, siehe Test oben.
        XCTAssertEqual(updated, ExerciseLibraryData.all.filter(\.isDeactivated).count + 1)
        XCTAssertEqual(try? context.fetch(descriptor).first?.isDeactivated, false)
    }

    /// Das Fetch-Predicate filtert auf `isCustom == false` - eine Custom-
    /// Uebung mit zufaelligem Namensgleichstand darf der Sync nie anfassen.
    func testSyncDeactivationFlagsNeverTouchesCustomTemplates() {
        seedLibraryMissing([])
        context.insert(ExerciseTemplate(name: "T-Bar Row", equipment: .barbell, primaryMuscle: .back, isCustom: true, isDeactivated: false))

        _ = LibrarySeeder.syncDeactivationFlagsIfNeeded(in: context)

        let customDescriptor = FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.isCustom == true })
        let customTemplates = (try? context.fetch(customDescriptor)) ?? []
        XCTAssertEqual(customTemplates.count, 1)
        XCTAssertEqual(customTemplates.first?.isDeactivated, false, "Custom-Uebung mit gleichem Namen darf vom Sync nicht beeinflusst werden")
    }
}
#endif
