import XCTest

/// Ortswechsel: welche Regel die Aufrufstellen benutzen. Die Regel selbst prueft `PlanEnvironmentMigratorTests`
/// (nur Apple-CI); diese Quelltext-Pruefung haelt die Views daran fest.
final class LocationRestoreCallSiteTests: XCTestCase {
    private func body(of signature: String, in path: String) throws -> String {
        let text = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/DeltiqUI/\(path)"),
            encoding: .utf8
        )
        let code = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> Substring in
                guard let comment = line.range(of: "//") else { return line }
                return line[line.startIndex..<comment.lowerBound]
            }
            .joined(separator: "\n")
        let start = try XCTUnwrap(code.range(of: signature), "\(signature) not found in \(path)")
        let end = try XCTUnwrap(code.range(of: "\n    }", range: start.upperBound..<code.endIndex))
        return String(code[start.upperBound..<end.lowerBound])
    }

    func testDayEditorPlanSwitchFollowsTheSharedRule() throws {
        let body = try body(of: "private func switchPlanEnvAndAdd(conflict: PendingEquipmentConflict) {",
                            in: "Workout/DayEditorView.swift")
        XCTAssertTrue(body.contains("PlanEnvironmentMigrator.switchPlan("))
        XCTAssertFalse(body.contains("plan.targetEnvironment ="), "the rule needs the old location to decide")
        XCTAssertTrue(body.contains("broughtPick"), "a pick the restore brought back must not be added twice")
        XCTAssertTrue(body.contains("try modelContext.save()"), "skipping the add must not skip the save")
        XCTAssertTrue(body.contains("planEditor.result.restored"), "the toast must report restored exercises")
    }

    /// Der Wechsel loescht und ersetzt Zeilen: eine per Wischen wartende Loeschung muss vorher ausgefuehrt sein, sonst
    /// liest der 3-s-Timer eine geloeschte Zeile und nimmt das zurueckgeholte Original mit.
    func testDayEditorCommitsAPendingSwipeDeleteBeforeSwitchingThePlan() throws {
        let path = "Workout/DayEditorView.swift"
        let switching = try body(of: "private func switchPlanEnvAndAdd(conflict: PendingEquipmentConflict) {", in: path)
        let commit = try XCTUnwrap(switching.range(of: "commitPendingExerciseDeletion()"))
        // Vor der Umsortier-Pruefung: wie nach Ablauf der 3 Sekunden, egal wie schnell getippt wird.
        let dirty = try XCTUnwrap(switching.range(of: "let hadUnsavedOrder = isExerciseOrderDirty"))
        let migrate = try XCTUnwrap(switching.range(of: "PlanEnvironmentMigrator.switchPlan("))
        XCTAssertLessThan(commit.upperBound, dirty.lowerBound)
        XCTAssertLessThan(commit.upperBound, migrate.lowerBound)

        let helper = try body(of: "private func commitPendingExerciseDeletion() {", in: path)
        for step in ["pendingExerciseDeletionTask?.cancel()",
                     "commitExerciseDeletion(exercises: pendingExercisesToDelete, snapshot: pendingExerciseDeleteSnapshot)",
                     "pendingExercisesToDelete = []", "pendingExerciseDeleteSnapshot = []", "undoAction = nil"] {
            XCTAssertTrue(helper.contains(step), step)
        }
        let start = try body(of: "private func actuallyStartNewSession() {", in: path)
        XCTAssertTrue(start.contains("commitPendingExerciseDeletion()"))
    }

    func testPlanEditorSyncFollowsTheSharedRule() throws {
        let body = try body(of: "private func applyGlobalSync(newEnv: EnvironmentType) -> String? {",
                            in: "Workout/PlanEditorView.swift")
        XCTAssertTrue(body.contains("PlanEnvironmentMigrator.restoreOrMigrateAll("))
    }

    /// Review PL1-12/PL1-11: "Fuer alle" wirkt erst mit der letzten Bestaetigung, und die wird gespeichert.
    func testPlanEditorAppliesTheGlobalSyncOnlyAtTheFinalConfirmation() throws {
        let path = "Workout/PlanEditorView.swift"
        let confirm = try body(of: "private func confirmEnvironmentChange(", in: path)
        XCTAssertTrue(confirm.contains("swap.appliesToAllPlans ? applyGlobalSync(newEnv: swap.newEnv) : nil"))
        XCTAssertTrue(confirm.contains("try modelContext.save()"))
        let text = try UISourceScan.contents(of: path)
        XCTAssertEqual(text.components(separatedBy: "applyGlobalSync(newEnv:").count - 1, 2,
                       "declaration plus the one call in confirmEnvironmentChange")
        XCTAssertTrue(text.contains("appliesToAllPlans: true"))
    }

    func testPlanEditorRestoreAlsoAdaptsWhatDoesNotFit() throws {
        let body = try body(of: "private func performEnvironmentRestore(to newEnv: EnvironmentType) -> String {",
                            in: "Workout/PlanEditorView.swift")
        XCTAssertTrue(body.contains("PlanEnvironmentMigrator.restoreAndAdapt("))
    }

    /// Ein noch leeres Home-Gym darf beim Neuberechnen und in der Luecken-Warnung nicht als "nichts vorhanden" zaehlen.
    func testPlanEditorIgnoresAnUntouchedHomeGym() throws {
        let path = "Workout/PlanEditorView.swift"
        let stated = try body(of: "private var statedEquipmentProfile: UserEquipmentProfile? {", in: path)
        XCTAssertTrue(stated.contains("statedProfile(at: $0.environment)"))
        let recalculate = try body(of: "private func recalculateFromGenerator() {", in: path)
        XCTAssertTrue(recalculate.contains("equipmentProfile: statedEquipmentProfile,"))
        let gaps = try body(of: "private var equipmentGapReport: PlanEquipmentReport? {", in: path)
        XCTAssertTrue(gaps.contains("let profile = statedEquipmentProfile"))
        XCTAssertTrue(gaps.contains("against: profile)"))
    }

    func testSettingsAdaptationIgnoresAProfileThatStatesNothing() throws {
        let body = try body(of: "private func computeAdaptationPreview(against newProfile: UserEquipmentProfile) -> Bool {",
                            in: "Settings/TrainingLocationEquipmentEditorView.swift")
        XCTAssertTrue(body.contains("guard !newProfile.statesNothing else { return false }"))
    }

    /// Speichern und Statuszeile benutzen dieselbe Regel, sonst meldet der Hinweis "bestaetigt" fuer eine unbestaetigt
    /// gespeicherte Liste.
    func testSettingsConfirmOnlyAListThatCanBeConfirmed() throws {
        let path = "Settings/TrainingLocationEquipmentEditorView.swift"
        let save = try body(of: "private func save() {", in: path)
        XCTAssertTrue(save.contains("if equipmentTouched, draftEquipmentProfile.canBeConfirmed(at: draftEnvironment) {"))
        XCTAssertTrue(save.contains("} else if equipmentTouched || draftEnvironment != originalEnvironment {"))
        let status = try body(of: "private var equipmentStatusText: String {", in: path)
        XCTAssertTrue(status.contains("draftEquipmentProfile.canBeConfirmed(at: draftEnvironment)"))
    }

    /// Jeder Ortswechsel legt die Geraeteliste des alten Orts ab, sonst bekommt der neue Ort sie und sie geht verloren.
    func testEveryLocationChangeStoresTheOldList() throws {
        let planEditor = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/DeltiqUI/Workout/PlanEditorView.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(planEditor.contains("profile.environment ="))
        XCTAssertTrue(planEditor.contains("profile.switchTrainingLocation(to: newValue)"))
        XCTAssertTrue(planEditor.contains("profile.switchTrainingLocation(to: newEnv)"))

        let save = try body(of: "private func save() {", in: "Settings/TrainingLocationEquipmentEditorView.swift")
        let store = try XCTUnwrap(save.range(of: "profile.switchTrainingLocation(to: draftEnvironment)"))
        let write = try XCTUnwrap(save.range(of: "profile.equipmentProfile = draftEquipmentProfile"))
        XCTAssertLessThan(store.upperBound, write.lowerBound, "store the old list before the draft overwrites it")
    }

    /// „Abbrechen“ und „Verwerfen“ nehmen auch den still angeglichenen Profil-Ort zurueck, sonst gaelte fuer den alten
    /// Plan die Geraeteliste des neuen Orts. Eine uebernommene Anpassung bleibt.
    func testPlanEditorCancelAndDiscardRestoreTheProfileLocation() throws {
        let path = "Workout/PlanEditorView.swift"
        let cancel = try body(of: "internal func revertTargetEnvironment(to oldEnv: EnvironmentType) {", in: path)
        XCTAssertTrue(cancel.contains("switchTrainingLocation(to: previous)"))
        let discard = try body(of: "private func revertToSnapshot() {", in: path)
        XCTAssertTrue(discard.contains("switchTrainingLocation(to: previous)"))
        let adopted = try body(of: "private func rebaselineTargetEnvironment() {", in: path)
        XCTAssertTrue(adopted.contains("profileLocationAtBaseline = nil"))
        let forAllPlans = try body(of: "private func applyGlobalSync(newEnv: EnvironmentType) -> String? {", in: path)
        XCTAssertTrue(forAllPlans.contains("profileLocationAtBaseline = nil"))
    }

    /// Oeffnen und Speichern in einem nicht bestaetigten Gym darf ausgeschlossene Geraete nicht vergessen: der Entwurf
    /// ist die Annahme mit den Ausschluessen (`LocationEquipment.editorStart`), nie die nackte Annahme.
    func testSettingsEditorOpensAGymWithItsExclusions() throws {
        let initializer = try body(of: "init(profile: UserBodyProfile) {",
                                   in: "Settings/TrainingLocationEquipmentEditorView.swift")
        XCTAssertTrue(initializer.contains("LocationEquipment.editorStart(at: .gym, stored: profile.equipment(at: .gym))"))
        XCTAssertFalse(initializer.contains("gymAssumption"))
    }

    func testSettingsRestoreFollowsTheSharedRule() throws {
        let body = try body(
            of: "private func applyEnvironmentRestoreToAllPlans(newEnv: EnvironmentType, from oldEnv: EnvironmentType) {",
            in: "Settings/TrainingLocationEquipmentEditorView.swift")
        XCTAssertTrue(body.contains("PlanEnvironmentMigrator.restoreOrMigrateAll("))
        XCTAssertTrue(body.contains("profileMovedFrom: oldEnv"), "the equipment adaptation keeps a plan's location")
    }

    func testSettingsOffersTheRestoreWhenTheProfileMoves() throws {
        let body = try body(of: "private func save() {", in: "Settings/TrainingLocationEquipmentEditorView.swift")
        XCTAssertTrue(body.contains(
            "shouldRestore(plan: $0, toEnvironment: draftEnvironment, profileMovedFrom: originalEnvironment)"))
        XCTAssertTrue(body.contains(
            "previewRestoreOrMigrateAll(plans: plans, toEnvironment: draftEnvironment, profileMovedFrom: originalEnvironment)"))
    }
}
