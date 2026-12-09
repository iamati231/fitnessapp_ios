import XCTest
@testable import DeltiqCore

/// Review PR #317 (P2 "Equipment-Luecken"): fehlende horizontale Zuege fuer Kurzhanteln ohne Bank, Maschinen
/// und Widerstandsbaender. Befund: im Katalog gab es fuer diese Ausstattungen KEINE Uebung - keine
/// Fehlklassifikation. Fuer zwei Faelle liegt ein passendes GIF bereits gebuendelt (0293, 0606) und wurde
/// bisher von keiner Uebung genutzt; sie sind jetzt eigene Uebungen. Fuer Baender fehlt ein gebuendeltes GIF
/// (Datensatz 3144 / 0988) - das bleibt ein dokumentierter Katalog-Folgepunkt in Issue #314, es wird weder eine
/// Uebung ohne GIF aktiviert noch eine Equipment-Anforderung gelockert.
final class PlanEquipmentGapTests: XCTestCase {

    private func profile(_ items: [EquipmentItem], counts: [EquipmentItem: Int] = [:]) -> UserEquipmentProfile {
        var profile = UserEquipmentProfile()
        for item in items { profile.availability[item] = .available }
        for (item, count) in counts { profile.counts[item] = count }
        profile.confirmRemainingAsUnavailable()
        return profile
    }

    private func allowed(_ level: DifficultyLevel) -> Set<DifficultyLevel> {
        switch level {
        case .beginner: return [.beginner]
        case .intermediate: return [.beginner, .intermediate]
        case .advanced: return [.beginner, .intermediate, .advanced]
        }
    }

    /// Horizontale Zuege, die ein Nutzer mit diesem Profil und dieser Stufe bekaeme - auch bei aktivierter
    /// strikter GIF-Pflicht (`isStrictGateActive: true`): jede Uebung hier hat ein GIF-Mapping.
    private func horizontalPulls(_ profile: UserEquipmentProfile, _ level: DifficultyLevel) -> [String] {
        ExerciseLibraryData.all
            .filter { $0.planPattern == .horizontalPull }
            .filter {
                ExerciseEligibilityGate.isEligible(
                    $0, equipmentProfile: profile, allowedDifficulties: allowed(level), isStrictGateActive: true
                )
            }
            .map(\.name).sorted()
    }

    // MARK: - Kurzhanteln ohne Bank

    func testTwoDumbbellsWithoutABenchHaveAHorizontalPull() {
        let twoDumbbells = profile([.dumbbell], counts: [.dumbbell: 2])
        for level in [DifficultyLevel.intermediate, .advanced] {
            XCTAssertEqual(horizontalPulls(twoDumbbells, level), ["Rudern vorgebeugt (KH)"], "\(level)")
        }
    }

    func testASingleDumbbellDoesNotUnlockTheTwoDumbbellRow() {
        // Keine Equipment-Lockerung: das beidarmige Rudern braucht zwei Kurzhanteln, die einarmigen eine Bank.
        let one = profile([.dumbbell], counts: [.dumbbell: 1])
        XCTAssertEqual(horizontalPulls(one, .advanced), [])
    }

    func testBenchRowsStillNeedABench() {
        let withBench = profile([.dumbbell, .adjustableBench], counts: [.dumbbell: 2])
        let pulls = horizontalPulls(withBench, .advanced)
        for expected in ["Chest Supported Row (KH)", "Rudern einarmig (KH)", "Rudern vorgebeugt (KH)"] {
            XCTAssertTrue(pulls.contains(expected), "\(expected) fehlt mit Kurzhanteln + Bank: \(pulls)")
        }
        let withoutBench = horizontalPulls(profile([.dumbbell], counts: [.dumbbell: 2]), .advanced)
        XCTAssertFalse(withoutBench.contains("Chest Supported Row (KH)"))
        XCTAssertFalse(withoutBench.contains("Rudern einarmig (KH)"))
    }

    // MARK: - Maschinen

    func testMachineStationHasAHorizontalPull() {
        let machines = profile([.machineStation])
        for level in [DifficultyLevel.intermediate, .advanced] {
            XCTAssertEqual(horizontalPulls(machines, level), ["T-Bar Rudern (Maschine)"], "\(level)")
        }
    }

    // MARK: - Dokumentierte, noch offene Luecken (Issue #314)

    /// Fuer Anfaenger (Katalog stuft Kurzhantel-/Hebelmaschinen-Rudern als `.intermediate` ein - gleiche
    /// Konvention wie Bankdruecken (KH)/Schulterdruecken (KH)/Hack Squat) und fuer Widerstandsbaender
    /// (kein gebuendeltes GIF) gibt es weiterhin keine horizontale Zugubung. Der Test haelt das fest: wird sie
    /// ergaenzt, muss die Dokumentation (`exercise_remediation_decisions.json`,
    /// `OnboardingPlanMatrixTests.pendingCatalogGaps`) mit.
    func testKnownRemainingHorizontalPullGapsAreStillGaps() {
        XCTAssertEqual(horizontalPulls(profile([.dumbbell], counts: [.dumbbell: 2]), .beginner), [],
                       "Anfaenger mit zwei Kurzhanteln ohne Bank")
        XCTAssertEqual(horizontalPulls(profile([.machineStation]), .beginner), [],
                       "Anfaenger mit nur Maschinen (Sitzrudermaschine: Datensatz 1350/0588, GIF nicht gebuendelt)")
        XCTAssertEqual(horizontalPulls(profile([.resistanceBand]), .advanced), [],
                       "Widerstandsbaender (Band-Rudern: Datensatz 3144/0988, GIF nicht gebuendelt)")
    }

    /// Jedes Zug-faehige Einzelgeraet hat auf mittlerer Stufe eine horizontale Zugubung.
    func testEveryPullCapableSingleEquipmentHasAHorizontalPull() {
        let cases: [(String, UserEquipmentProfile)] = [
            ("Langhantel", profile([.barbell])),
            ("Kabelzug", profile([.cableStation])),
            ("Maschinen", profile([.machineStation])),
            ("zwei Kurzhanteln", profile([.dumbbell], counts: [.dumbbell: 2])),
            ("eine Kettlebell", profile([.kettlebell], counts: [.kettlebell: 1])),
            ("Klimmzugstange", profile([.pullUpBar])),
            ("Rack", profile([.rack]))
        ]
        let missing = cases.filter { horizontalPulls($0.1, .intermediate).isEmpty }.map(\.0)
        XCTAssertTrue(missing.isEmpty, "keine horizontale Zugubung fuer: \(missing)")
    }

    // MARK: - Die neuen Uebungen

    func testNewRowsAreActiveCorrectlyClassifiedAndMappedToTheirOwnBundledGif() throws {
        let dumbbellRow = try XCTUnwrap(ExerciseLibraryData.byName["Rudern vorgebeugt (KH)"])
        let machineRow = try XCTUnwrap(ExerciseLibraryData.byName["T-Bar Rudern (Maschine)"])
        XCTAssertEqual(dumbbellRow.equipment, .dumbbell)
        XCTAssertEqual(machineRow.equipment, .machine)
        for row in [dumbbellRow, machineRow] {
            XCTAssertFalse(row.isDeactivated, row.name)
            XCTAssertEqual(row.primaryMuscle, .back, row.name)
            XCTAssertEqual(row.planPattern, .horizontalPull, row.name)
            XCTAssertEqual(row.difficultyLevel, .intermediate, row.name)
        }
        XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: "Rudern vorgebeugt (KH)"), "0293.gif")
        XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: "T-Bar Rudern (Maschine)"), "0606.gif")
        for gif in ["0293.gif", "0606.gif"] {
            let owners = ExerciseGifOverrides.byNormalizedName.filter { $0.value == gif }.map(\.key)
            XCTAssertEqual(owners.count, 1, "\(gif) darf genau einer Uebung gehoeren: \(owners)")
        }
    }

    func testDeactivatedLandmineTBarRowDoesNotCarryTheMachineGifAgain() {
        // Review Issue #314: 0606 zeigt eine Hebelmaschine, nie ein Landmine-T-Bar - das war die falsche Bindung.
        XCTAssertNil(ExerciseMediaProvider.gifFileName(forExerciseName: "T-Bar Rudern"))
        XCTAssertEqual(ExerciseLibraryData.byName["T-Bar Rudern"]?.isDeactivated, true)
    }

    func testNewRowsCarryInstructionsAndSecondaryMuscles() {
        for name in ["Rudern vorgebeugt (KH)", "T-Bar Rudern (Maschine)"] {
            let key = ExerciseMediaProvider.normalizedKey(for: name)
            XCTAssertEqual(ExerciseSecondaryMuscles.byNormalizedName[key], [.biceps], name)
            // Die Ausfuehrungsschritte liegen im Core-Bundle (exercise_instructions.json).
            let steps = ExerciseInstructionsProvider.steps(for: key)
            XCTAssertNotNil(steps, "\(name): keine Ausfuehrungsschritte")
            XCTAssertFalse(steps?.de.isEmpty ?? true, name)
            XCTAssertFalse(steps?.en.isEmpty ?? true, name)
            XCTAssertFalse(steps?.tr.isEmpty ?? true, name)
        }
    }
}
