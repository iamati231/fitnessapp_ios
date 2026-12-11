import XCTest
@testable import DeltiqCore

/// Regressionstests für Issue #11: noEquipment-Kompatibilitäts-Validierung
/// (equipmentRequirement-Prüfung) und Alternative-Auflösung.
///
/// Akzeptanzkriterien:
/// 1. Übungen mit .item(.pullUpBar) als equipmentRequirement dürfen im
///    noEquipment-Modus NICHT als kompatibel gemeldet werden.
/// 2. resolveAlternative liefert .keep (kein gültiger Ersatz), wenn die
///    eingetragene noEquipment-Alternative selbst inkompatibel ist.
/// 3. isCompatibleWith ist public und somit aus DeltiqData aufrufbar.
final class EquipmentCompatibilityRegressionTests: XCTestCase {

    // MARK: - 1. noEquipment-Kompatibilität (isCompatibleWith)

    func testHandtuchRudernIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Towel Row (Doorframe)", environment: .noEquipment),
            "Handtuch-Rudern braucht Fixpunkt — darf nicht als noEquipment-kompatibel gelten"
        )
    }

    func testAustralianPullupsIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Australian Pull-Up", environment: .noEquipment),
            "Australian Pull-ups braucht Klimmzugstange — darf nicht als noEquipment-kompatibel gelten"
        )
    }

    func testNordicCurlsIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Nordic Curls", environment: .noEquipment),
            "Nordic Curls braucht Fußfixierung — .pullUpBar als Proxy signalisiert Gerätbedarf"
        )
    }

    func testLiegestuetzeIsCompatibleWithNoEquipment() {
        XCTAssertTrue(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Push-Up", environment: .noEquipment),
            "Liegestütze ist echte Körpergewichtsübung — muss noEquipment-kompatibel sein"
        )
    }

    func testUnknownExerciseIsIncompatibleConservatively() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Fiktive Testuebung XYZ", environment: .noEquipment),
            "Unbekannte Übung → konservativ inkompatibel (kein Spec gefunden)"
        )
    }

    // MARK: - 2. Alternative-Auflösung (resolveAlternative)

    func testFacePullsHasNoValidAlternativeForNoEquipment() {
        // Face Pulls → Handtuch-Rudern (Türrahmen) als noEquipment-Alternative,
        // aber Handtuch-Rudern ist jetzt inkompatibel → .keep erwartet.
        let result = ExerciseLibraryData.resolveAlternative(forExerciseName: "Face Pulls", targetEnvironment: .noEquipment)
        XCTAssertEqual(result, .keep, "Face Pulls darf keine inkompatible noEquipment-Alternative liefern")
    }

    func testFacePullHasNoValidAlternativeForNoEquipment() {
        let result = ExerciseLibraryData.resolveAlternative(forExerciseName: "Face Pull", targetEnvironment: .noEquipment)
        XCTAssertEqual(result, .keep)
    }

    func testLiegestuetzeAlreadyCompatibleWithNoEquipment() {
        let result = ExerciseLibraryData.resolveAlternative(forExerciseName: "Push-Up", targetEnvironment: .noEquipment)
        XCTAssertEqual(result, .stayCompatible, "Liegestütze braucht keine Alternative — ist schon kompatibel")
    }

    /// Regression fuer einen Fast-Fehler bei der GIF-Bibliotheks-Bereinigung
    /// (Issue #314): "Bodyweight Hip Thrust" waere beinahe deaktiviert worden,
    /// obwohl es als .noEquipment-Ziel in `alternatives` fuer mehrere
    /// Quell-Uebungen hardcodiert ist — PlanEnvironmentMigrator haette
    /// lautlos auf eine deaktivierte Uebung verwiesen. resolveAlternative
    /// gated jetzt zusaetzlich auf !isDeactivated; dieser Test prueft die
    /// Zusicherung gegen JEDE Quell-Uebung und JEDES EnvironmentType im
    /// echten Katalog, nicht nur den einen damals gefundenen Fall.
    func testResolveAlternativeNeverSwapsToADeactivatedExercise() {
        for spec in ExerciseLibraryData.all {
            for env in EnvironmentType.allCases {
                if case .swap(let altSpec) = ExerciseLibraryData.resolveAlternative(forExerciseName: spec.name, targetEnvironment: env) {
                    XCTAssertFalse(altSpec.isDeactivated,
                                   "'\(spec.name)' -> \(env) swapped auf deaktivierte Uebung '\(altSpec.name)'")
                }
            }
        }
    }

    /// Gegenstueck zum Test oben, diesmal die QUELLE statt des ZIELS: eine
    /// deaktivierte Uebung darf nie `.stayCompatible` liefern, nur weil ihr
    /// Equipment zur Umgebung passt - sonst bliebe ein Nutzer stillschweigend
    /// auf einer fachlich als falsch erkannten Uebung (fehlende/falsche GIF)
    /// haengen, ohne Warn-Indicator und ohne Versuch, einen aktiven Ersatz zu
    /// finden. "T-Bar Row" (equipment: .barbell, kompatibel mit .gym) hat
    /// keinen Eintrag in `alternatives` -> muss auf `.keep` fallen, nicht auf
    /// `.stayCompatible`.
    func testResolveAlternativeNeverReturnsStayCompatibleForADeactivatedSource() {
        // Issue #314 (Qualitaetssicherung, unabhaengiges Review): neben dem
        // bestehenden Fall ("T-Bar Row") konkret auch die 4 im Zuge dieses
        // Issues als "vorbereitet" deaktivierten neuen Ersatzuebungen pruefen
        // (Review-Nachbesserung: die 4 juengeren Namen wurden reaktiviert,
        // ihre Nachfolger stattdessen deaktiviert) -- nicht nur per
        // generischem Sweep oben, sondern mit expliziten Namen, damit ein
        // kuenftiges versehentliches Reaktivieren eines einzelnen Namens
        // sofort auffaellt statt im generischen Test unterzugehen.
        let deactivatedSources = ["T-Bar Row", "Glute-Ham Raise (Bodyweight)", "Smith Machine Leg Press",
                                   "Band Side Triceps Extension", "Band One-Arm Chest Press"]
        for name in deactivatedSources {
            XCTAssertTrue(ExerciseLibraryData.byName[name]?.isDeactivated == true,
                           "'\(name)' wird hier als deaktiviert erwartet -- Katalog-Eintrag pruefen")
            for env in EnvironmentType.allCases {
                let result = ExerciseLibraryData.resolveAlternative(forExerciseName: name, targetEnvironment: env)
                XCTAssertNotEqual(result, .stayCompatible,
                                   "'\(name)' ist deaktiviert - darf bei \(env) nie .stayCompatible liefern")
            }
        }
    }

    /// Reaktivierungs-Kehrseite (Issue #314, QA-Vorgabe woertlich: "konkrete
    /// Deaktivierungs- und Reaktivierungsinvarianten testen"): eine neue,
    /// noch nicht GIF-fertige Ersatzuebung darf laut Epic-Prinzip erst
    /// deaktiviert werden, wenn sie selbst vollstaendig im Katalog verfuegbar
    /// ist -- bis dahin bleibt die urspruengliche Uebung aktiv ("vorbereitet"
    /// statt stillschweigend ersetzt, Review-Nachbesserung Issue #314).
    /// Prueft das als konkrete, benannte Paarung statt generisch - ein
    /// kuenftiger Verstoss (Original versehentlich auch deaktiviert, oder
    /// Name vertippt) faellt damit sofort auf.
    func testEachDeactivatedExerciseHasAnActiveSuccessorAlreadyInCatalog() {
        let successorPairs = [
            (old: "Glute-Ham Raise (Bodyweight)", new: "Nordic Curls"),
            (old: "Smith Machine Leg Press", new: "Leg Press"),
            (old: "Band Side Triceps Extension", new: "Band Triceps Pushdown"),
            (old: "Band One-Arm Chest Press", new: "Standing Band Chest Press"),
        ]
        for pair in successorPairs {
            guard let oldSpec = ExerciseLibraryData.byName[pair.old] else {
                XCTFail("'\(pair.old)' fehlt im Katalog"); continue
            }
            guard let newSpec = ExerciseLibraryData.byName[pair.new] else {
                XCTFail("Nachfolger '\(pair.new)' von '\(pair.old)' fehlt im Katalog"); continue
            }
            XCTAssertTrue(oldSpec.isDeactivated, "'\(pair.old)' sollte deaktiviert sein")
            XCTAssertFalse(newSpec.isDeactivated,
                            "Nachfolger '\(pair.new)' von '\(pair.old)' darf nicht ebenfalls deaktiviert sein")
        }
    }

    // MARK: - 3. Gym-kompatibel bei allen Environments

    func testLiegestuetzeIsCompatibleWithGym() {
        XCTAssertTrue(ExerciseLibraryData.isCompatibleWith(exerciseName: "Push-Up", environment: .gym))
    }

    func testLiegestuetzeIsCompatibleWithHomeGym() {
        XCTAssertTrue(ExerciseLibraryData.isCompatibleWith(exerciseName: "Push-Up", environment: .homeGym))
    }

    // MARK: - 4. P2-Regression: Dips brauchen Gerät (Issue #11)

    func testDipsBrustIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Chest Dips", environment: .noEquipment),
            "Dips (Brust) benötigt Stange/Parallelbarren — darf nicht noEquipment-kompatibel sein"
        )
    }

    func testDipsTrizepsIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Triceps Dips", environment: .noEquipment),
            "Dips (Trizeps) benötigt Stange/Parallelbarren — darf nicht noEquipment-kompatibel sein"
        )
    }

    func testDipsBrustStangeIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Chest Dip (Bar)", environment: .noEquipment),
            "Dips Brust (Stange) benötigt Stange — darf nicht noEquipment-kompatibel sein"
        )
    }

    func testKlimmzugSupinationsgrifIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Reverse-Grip Pull-Up", environment: .noEquipment),
            "Klimmzug Supinationsgriff benötigt Klimmzugstange — darf nicht noEquipment-kompatibel sein"
        )
    }

    // MARK: - 5. P2-Regression: Alternative-Mappings zeigen gerätefreie Übungen (Issue #11)

    func testSchraegbankAbwaertsNoEquipAlternativeIsLiegestuetzAbwaerts() {
        let result = ExerciseLibraryData.resolveAlternative(
            forExerciseName: "Decline Bench Press", targetEnvironment: .noEquipment)
        if case .swap(let spec) = result {
            XCTAssertEqual(spec.name, "Decline Push-Up",
                           "Schrägbankdrücken (abwärts) → noEquipment muss 'Liegestütz abwärts' sein, nicht Dips")
        } else {
            XCTFail("Erwartet .swap, got \(result)")
        }
    }

    func testTrizepsstreckerUeberKopfKabelAlternativeIsDiamantLiegestuetze() {
        let result = ExerciseLibraryData.resolveAlternative(
            forExerciseName: "Cable Overhead Triceps Extension", targetEnvironment: .noEquipment)
        if case .swap(let spec) = result {
            XCTAssertEqual(spec.name, "Diamond Push-Up",
                           "Trizepsstrecker über Kopf (Kabel) → noEquipment muss 'Diamant-Liegestütze' sein")
        } else {
            XCTFail("Erwartet .swap, got \(result)")
        }
    }

    func testTrizepsExtensionStehendKHAlternativeIsDiamantLiegestuetze() {
        let result = ExerciseLibraryData.resolveAlternative(
            forExerciseName: "Dumbbell Standing Triceps Extension", targetEnvironment: .noEquipment)
        if case .swap(let spec) = result {
            XCTAssertEqual(spec.name, "Diamond Push-Up",
                           "Trizeps Extension stehend (KH) → noEquipment muss 'Diamant-Liegestütze' sein")
        } else {
            XCTFail("Erwartet .swap, got \(result)")
        }
    }
}


// MARK: - 6. Issue #34: Hyperextension-Audit – alle 13 Mappings entfernt (Bewegungsmuster inkompatibel)

final class HyperextensionAuditRegressionTests: XCTestCase {

    // Alle 13 noEquipment→Hyperextension-Mappings entfernt.
    // primaryMuscle == .back reicht nicht: Zug-Muster ≠ Hüft-/Rumpfstreckung.

    private func assertKeepForNoEquipment(_ name: String, file: StaticString = #file, line: UInt = #line) {
        XCTAssertEqual(
            ExerciseLibraryData.resolveAlternative(forExerciseName: name, targetEnvironment: .noEquipment),
            .keep,
            "\(name): kein gleichwertiger noEquipment-Ersatz → .keep erwartet",
            file: file, line: line)
    }

    func testRudernVorgebeugtKeepsForNoEquipment()     { assertKeepForNoEquipment("Barbell Bent-Over Row") }
    func testPendlayRowKeepsForNoEquipment()           { assertKeepForNoEquipment("Pendlay Row") }
    func testRudernEinarmigKHKeepsForNoEquipment()     { assertKeepForNoEquipment("Dumbbell One-Arm Row") }
    func testLatzugBreitKeepsForNoEquipment()          { assertKeepForNoEquipment("Latzug (breit)") }
    func testLatzugEngKeepsForNoEquipment()            { assertKeepForNoEquipment("Reverse Grip Machine Lat Pulldown") }
    func testRudernMaschineKeepsForNoEquipment()       { assertKeepForNoEquipment("Rudern (Maschine)") }
    func testKabelrudernSitzendKeepsForNoEquipment()   { assertKeepForNoEquipment("Cable Seated Row") }
    func testLatzugWeitKeepsForNoEquipment()           { assertKeepForNoEquipment("Latzug (weit)") }
    func testChestSupportedRowKHKeepsForNoEquipment()  { assertKeepForNoEquipment("Chest-Supported Dumbbell Row") }
    func testPulloverKHKeepsForNoEquipment()           { assertKeepForNoEquipment("Dumbbell Pullover") }
    func testLatzugKabelKeepsForNoEquipment()          { assertKeepForNoEquipment("Cable Pulldown") }
    func testReverseFlysaMaschineKeepsForNoEquipment() { assertKeepForNoEquipment("Reverse Flys (Maschine)") }
    func testReverseFlyesKHKeepsForNoEquipment()       { assertKeepForNoEquipment("Dumbbell Reverse Fly") }
}
// MARK: - Issue #12: Custom-Exercise Equipment Compatibility

/// Issue #12: Equipment-Kompatibilitätsprüfung für Custom-Exercises.
/// Testet die reine Funktion ExerciseLibraryData.isEquipment(_:compatibleWith:),
/// die PlanEnvironmentMigrator für Custom-Exercises (nicht im Systemkatalog) nutzt.
final class CustomExerciseEquipmentCompatibilityTests: XCTestCase {

    func testBodyweightCompatibleWithNoEquipment() {
        XCTAssertTrue(ExerciseLibraryData.isEquipment(.bodyweight, compatibleWith: .noEquipment))
    }

    func testBarbellIncompatibleWithNoEquipment() {
        XCTAssertFalse(ExerciseLibraryData.isEquipment(.barbell, compatibleWith: .noEquipment))
    }

    func testDumbbellIncompatibleWithNoEquipment() {
        XCTAssertFalse(ExerciseLibraryData.isEquipment(.dumbbell, compatibleWith: .noEquipment))
    }

    func testKettlebellIncompatibleWithNoEquipment() {
        XCTAssertFalse(ExerciseLibraryData.isEquipment(.kettlebell, compatibleWith: .noEquipment))
    }

    func testBandIncompatibleWithNoEquipment() {
        XCTAssertFalse(ExerciseLibraryData.isEquipment(.band, compatibleWith: .noEquipment))
    }

    func testMachineIncompatibleWithNoEquipment() {
        XCTAssertFalse(ExerciseLibraryData.isEquipment(.machine, compatibleWith: .noEquipment))
    }

    func testCableIncompatibleWithNoEquipment() {
        XCTAssertFalse(ExerciseLibraryData.isEquipment(.cable, compatibleWith: .noEquipment))
    }

    func testBodyweightCompatibleWithHomeGym() {
        XCTAssertTrue(ExerciseLibraryData.isEquipment(.bodyweight, compatibleWith: .homeGym))
    }

    func testDumbbellCompatibleWithHomeGym() {
        XCTAssertTrue(ExerciseLibraryData.isEquipment(.dumbbell, compatibleWith: .homeGym))
    }

    func testKettlebellCompatibleWithHomeGym() {
        XCTAssertTrue(ExerciseLibraryData.isEquipment(.kettlebell, compatibleWith: .homeGym))
    }

    func testBandCompatibleWithHomeGym() {
        XCTAssertTrue(ExerciseLibraryData.isEquipment(.band, compatibleWith: .homeGym))
    }

    func testBarbellIncompatibleWithHomeGym() {
        XCTAssertFalse(ExerciseLibraryData.isEquipment(.barbell, compatibleWith: .homeGym))
    }

    func testMachineIncompatibleWithHomeGym() {
        XCTAssertFalse(ExerciseLibraryData.isEquipment(.machine, compatibleWith: .homeGym))
    }

    func testCableIncompatibleWithHomeGym() {
        XCTAssertFalse(ExerciseLibraryData.isEquipment(.cable, compatibleWith: .homeGym))
    }

    func testAllEquipmentCompatibleWithGym() {
        for equipment in Equipment.allCases {
            XCTAssertTrue(
                ExerciseLibraryData.isEquipment(equipment, compatibleWith: .gym),
                "\(equipment) muss im Gym-Modus kompatibel sein"
            )
        }
    }
}


// MARK: - Issue #335: Ortswechsel (Studio <-> Zuhause <-> ohne Geraete)

/// Issue #335: vorher galt zuhause jede Uebung mit `equipmentRequirement` als unbrauchbar (nur 5 Ersatz-Swaps
/// moeglich, 24 Schluessel der `alternatives`-Tabelle trafen keine Katalog-Uebung, Cardio-Geraete hatten keinen Ersatz).
final class LocationSwitchAlternativesTests: XCTestCase {

    private let activeSpecs = ExerciseLibraryData.all.filter { !$0.isDeactivated }

    // MARK: Tabelle

    func testEveryAlternativesKeyIsACatalogExercise() {
        let unknown = ExerciseLibraryData.alternatives.keys.filter { ExerciseLibraryData.bySlug[$0] == nil }.sorted()
        XCTAssertTrue(unknown.isEmpty, "Schluessel ohne Katalog-Uebung: \(unknown)")
    }

    func testEveryAlternativesTargetIsActiveAndCompatibleWithItsEnvironment() {
        for (source, byEnvironment) in ExerciseLibraryData.alternatives {
            for (env, target) in byEnvironment {
                guard let spec = ExerciseLibraryData.bySlug[target] else {
                    XCTFail("\(source) -> \(env): '\(target)' ist keine Katalog-Uebung"); continue
                }
                XCTAssertFalse(spec.isDeactivated, "\(source) -> \(env): '\(target)' ist deaktiviert")
                XCTAssertTrue(ExerciseLibraryData.isCompatibleWith(exerciseName: spec.name, environment: env),
                              "\(source) -> \(env): '\(target)' passt nicht zur Umgebung")
            }
        }
    }

    // MARK: Kompatibilitaet folgt der Anforderung, nicht pauschal der Klasse

    func testImpliedProfiles() throws {
        XCTAssertNil(ExerciseLibraryData.impliedEquipmentProfile(for: .gym))
        let bare = try XCTUnwrap(ExerciseLibraryData.impliedEquipmentProfile(for: .noEquipment))
        XCTAssertTrue(EquipmentItem.allCases.allSatisfy { bare.availability(for: $0) == .unavailable })
        let home = try XCTUnwrap(ExerciseLibraryData.impliedEquipmentProfile(for: .homeGym))
        XCTAssertEqual(
            Set(EquipmentItem.allCases.filter { home.availability(for: $0) == .available }),
            [.dumbbell, .kettlebell, .resistanceBand]
        )
        XCTAssertEqual(home.count(for: .dumbbell), 2)
        XCTAssertEqual(home.count(for: .kettlebell), 1)
    }

    func testHomeGymKeepsDumbbellExercisesWithoutFurnitureAndDropsTheRest() {
        for name in ["Goblet Squat", "Hammer Curl", "Push-Up", "Lateral Raise"] {
            XCTAssertTrue(ExerciseLibraryData.isCompatibleWith(exerciseName: name, environment: .homeGym), name)
        }
        for name in ["Dumbbell Bench Press", "Back Squat", "Pull-Up", "Leg Press", "Reverse Grip Machine Lat Pulldown"] {
            XCTAssertFalse(ExerciseLibraryData.isCompatibleWith(exerciseName: name, environment: .homeGym), name)
        }
    }

    func testNoEquipmentStaysBodyweightOnly() {
        for name in ["Goblet Squat", "Hammer Curl", "Pull-Up", "Chest Dips"] {
            XCTAssertFalse(ExerciseLibraryData.isCompatibleWith(exerciseName: name, environment: .noEquipment), name)
        }
        for spec in activeSpecs where ExerciseLibraryData.isCompatibleWith(exerciseName: spec.name, environment: .noEquipment) {
            XCTAssertEqual(spec.equipment, .bodyweight, spec.name)
        }
    }

    // MARK: Ergebnis je Uebung und Ort

    func testEveryExerciseHasAConsistentOutcomeInEveryEnvironment() {
        for spec in activeSpecs {
            for env in EnvironmentType.allCases {
                let compatible = ExerciseLibraryData.isCompatibleWith(exerciseName: spec.name, environment: env)
                switch ExerciseLibraryData.resolveAlternative(forExerciseName: spec.name, targetEnvironment: env) {
                case .stayCompatible:
                    XCTAssertTrue(compatible, "\(spec.name) / \(env): stayCompatible, aber nicht kompatibel")
                case .swap(let target):
                    XCTAssertFalse(compatible, "\(spec.name) / \(env): kompatible Uebung wird getauscht")
                    XCTAssertNotEqual(target.name, spec.name)
                    XCTAssertFalse(target.isDeactivated, "\(spec.name) / \(env): Ersatz deaktiviert")
                    XCTAssertTrue(ExerciseLibraryData.isCompatibleWith(exerciseName: target.name, environment: env),
                                  "\(spec.name) / \(env): Ersatz '\(target.name)' passt nicht")
                case .keep:
                    XCTAssertFalse(compatible, "\(spec.name) / \(env): kompatible Uebung wird archiviert")
                }
            }
        }
    }

    func testHomeGymKeepsAtMostFifteenPercentOfTheUnusableExercises() {
        let unusable = activeSpecs.filter { !ExerciseLibraryData.isCompatibleWith(exerciseName: $0.name, environment: .homeGym) }
        let kept = unusable.filter {
            ExerciseLibraryData.resolveAlternative(forExerciseName: $0.name, targetEnvironment: .homeGym) == .keep
        }
        XCTAssertLessThanOrEqual(kept.count * 100, unusable.count * 15, "ohne Ersatz: \(kept.map(\.name))")
    }

    func testHomeFallbackKeepsMusclePatternAndIsNotHarder() {
        var checked = 0
        for spec in activeSpecs where ExerciseLibraryData.alternatives[spec.slug]?[.homeGym] == nil {
            guard case .swap(let target) = ExerciseLibraryData.resolveAlternative(forExerciseName: spec.name, targetEnvironment: .homeGym) else { continue }
            checked += 1
            XCTAssertEqual(target.primaryMuscle, spec.primaryMuscle, "\(spec.name) -> \(target.name)")
            XCTAssertEqual(target.planPattern, spec.planPattern, "\(spec.name) -> \(target.name)")
            XCTAssertEqual(target.movementPattern, spec.movementPattern, "\(spec.name) -> \(target.name)")
            XCTAssertFalse(target.isCardio, "\(spec.name) -> \(target.name)")
            let levels = DifficultyLevel.allCases
            XCTAssertLessThanOrEqual(levels.firstIndex(of: target.difficultyLevel) ?? 0,
                                     levels.firstIndex(of: spec.difficultyLevel) ?? 0,
                                     "\(spec.name) -> \(target.name) ist schwerer")
        }
        XCTAssertGreaterThan(checked, 50, "die Heim-Suche muss viele Uebungen ohne kuratierten Eintrag abdecken")
    }

    func testHomeFallbackPrefersCommonEquipmentOverKettlebellAndBand() {
        guard case .swap(let target) = ExerciseLibraryData.resolveAlternative(forExerciseName: "Chest-Supported Dumbbell Row", targetEnvironment: .homeGym) else {
            return XCTFail("Chest Supported Row (KH) braucht eine Bank, zuhause muss es einen Ersatz geben")
        }
        XCTAssertEqual(target.equipment, .dumbbell, target.name)
    }

    func testNoEquipmentNeverTurnsAPullIntoAnotherMovement() {
        let pulls: Set<PlanMovementPattern> = [.horizontalPull, .verticalPull]
        for spec in activeSpecs where pulls.contains(spec.planPattern) {
            if case .swap(let target) = ExerciseLibraryData.resolveAlternative(forExerciseName: spec.name, targetEnvironment: .noEquipment) {
                XCTAssertEqual(target.planPattern, spec.planPattern, "\(spec.name) -> \(target.name)")
            }
        }
    }

    /// Messzeilen fuer docs/TRAININGSPLANUNG_EVIDENZ.md (4.6); der Bericht-Schritt der CI fuehrt diese Klasse ohne --parallel aus.
    func testPrintOutcomeCountsPerEnvironment() {
        for env in [EnvironmentType.homeGym, .noEquipment] {
            var stay = 0, curated = 0, fallback = 0, keep = 0
            for spec in activeSpecs {
                switch ExerciseLibraryData.resolveAlternative(forExerciseName: spec.name, targetEnvironment: env) {
                case .stayCompatible: stay += 1
                case .swap: if ExerciseLibraryData.alternatives[spec.slug]?[env] != nil { curated += 1 } else { fallback += 1 }
                case .keep: keep += 1
                }
            }
            print("LOC335|\(env)|aktive=\(activeSpecs.count)|bleibt=\(stay)|kuratiert=\(curated)|Heim-Suche=\(fallback)|archiviert=\(keep)")
        }
    }

    // MARK: Keine Dubletten im Tag

    func testSwapNeverPicksANameTheDayAlreadyHas() {
        XCTAssertEqual(
            ExerciseLibraryData.resolveAlternative(forExerciseName: "Bench Press", targetEnvironment: .homeGym).swapName,
            "Push-Up"
        )
        let second = ExerciseLibraryData.resolveAlternative(
            forExerciseName: "Dumbbell Bench Press", targetEnvironment: .homeGym, excluding: ["Push-Up"])
        XCTAssertNotNil(second.swapName)
        XCTAssertNotEqual(second.swapName, "Push-Up")
        XCTAssertEqual(
            ExerciseLibraryData.resolveAlternative(
                forExerciseName: "Bench Press", targetEnvironment: .noEquipment, excluding: ["Push-Up"]),
            .keep,
            "ohne Heim-Suche bleibt es bei archivieren statt doppelt"
        )
    }

    // MARK: Cardio-Geraete

    func testCardioMachinesSwapToOutdoorCardioEverywhere() {
        let expected: [String: String] = [
            "Treadmill": "Easy Run", "Stair Stepper": "Easy Run", "Elliptical": "Easy Run",
            "Exercise Bike": "Outdoor Cycling", "Walking on Incline Treadmill": "Warm-Up Walk",
        ]
        for (source, target) in expected {
            for env in [EnvironmentType.homeGym, .noEquipment] {
                XCTAssertEqual(
                    ExerciseLibraryData.resolveAlternative(forExerciseName: source, targetEnvironment: env).swapName,
                    target, "\(source) / \(env)")
            }
            XCTAssertEqual(ExerciseLibraryData.byName[target]?.isCardio, true, target)
        }
    }
}

private extension AlternativeResolution {
    var swapName: String? {
        if case .swap(let spec) = self { return spec.name }
        return nil
    }
}
