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
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Handtuch-Rudern (Türrahmen)", environment: .noEquipment),
            "Handtuch-Rudern braucht Fixpunkt — darf nicht als noEquipment-kompatibel gelten"
        )
    }

    func testAustralianPullupsIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Australian Pull-ups", environment: .noEquipment),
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
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Liegestütze", environment: .noEquipment),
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
        let result = ExerciseLibraryData.resolveAlternative(forExerciseName: "Liegestütze", targetEnvironment: .noEquipment)
        XCTAssertEqual(result, .stayCompatible, "Liegestütze braucht keine Alternative — ist schon kompatibel")
    }

    /// Regression fuer einen Fast-Fehler bei der GIF-Bibliotheks-Bereinigung
    /// (Issue #314): "Hip Thrust (BW)" waere beinahe deaktiviert worden,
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
    /// finden. "T-Bar Rudern" (equipment: .barbell, kompatibel mit .gym) hat
    /// keinen Eintrag in `alternatives` -> muss auf `.keep` fallen, nicht auf
    /// `.stayCompatible`.
    func testResolveAlternativeNeverReturnsStayCompatibleForADeactivatedSource() {
        // Issue #314 (Qualitaetssicherung, unabhaengiges Review): neben dem
        // bestehenden Fall ("T-Bar Rudern") konkret auch die 4 im Zuge dieses
        // Issues als "vorbereitet" deaktivierten neuen Ersatzuebungen pruefen
        // (Review-Nachbesserung: die 4 juengeren Namen wurden reaktiviert,
        // ihre Nachfolger stattdessen deaktiviert) -- nicht nur per
        // generischem Sweep oben, sondern mit expliziten Namen, damit ein
        // kuenftiges versehentliches Reaktivieren eines einzelnen Namens
        // sofort auffaellt statt im generischen Test unterzugehen.
        let deactivatedSources = ["T-Bar Rudern", "Glute-Ham Raise (BW)", "Smith Machine Leg Press",
                                   "Band Trizeps-Seitstreckung", "Band Chest Press einarmig"]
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
            (old: "Glute-Ham Raise (BW)", new: "Nordic Curls"),
            (old: "Smith Machine Leg Press", new: "Beinpresse"),
            (old: "Band Trizeps-Seitstreckung", new: "Band Trizepsdrücken"),
            (old: "Band Chest Press einarmig", new: "Band Chest Press stehend"),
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
        XCTAssertTrue(ExerciseLibraryData.isCompatibleWith(exerciseName: "Liegestütze", environment: .gym))
    }

    func testLiegestuetzeIsCompatibleWithHomeGym() {
        XCTAssertTrue(ExerciseLibraryData.isCompatibleWith(exerciseName: "Liegestütze", environment: .homeGym))
    }

    // MARK: - 4. P2-Regression: Dips brauchen Gerät (Issue #11)

    func testDipsBrustIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Dips (Brust)", environment: .noEquipment),
            "Dips (Brust) benötigt Stange/Parallelbarren — darf nicht noEquipment-kompatibel sein"
        )
    }

    func testDipsTrizepsIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Dips (Trizeps)", environment: .noEquipment),
            "Dips (Trizeps) benötigt Stange/Parallelbarren — darf nicht noEquipment-kompatibel sein"
        )
    }

    func testDipsBrustStangeIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Dips Brust (Stange)", environment: .noEquipment),
            "Dips Brust (Stange) benötigt Stange — darf nicht noEquipment-kompatibel sein"
        )
    }

    func testKlimmzugSupinationsgrifIsIncompatibleWithNoEquipment() {
        XCTAssertFalse(
            ExerciseLibraryData.isCompatibleWith(exerciseName: "Klimmzug Supinationsgriff", environment: .noEquipment),
            "Klimmzug Supinationsgriff benötigt Klimmzugstange — darf nicht noEquipment-kompatibel sein"
        )
    }

    // MARK: - 5. P2-Regression: Alternative-Mappings zeigen gerätefreie Übungen (Issue #11)

    func testSchraegbankAbwaertsNoEquipAlternativeIsLiegestuetzAbwaerts() {
        let result = ExerciseLibraryData.resolveAlternative(
            forExerciseName: "Schrägbankdrücken (abwärts)", targetEnvironment: .noEquipment)
        if case .swap(let spec) = result {
            XCTAssertEqual(spec.name, "Liegestütz abwärts",
                           "Schrägbankdrücken (abwärts) → noEquipment muss 'Liegestütz abwärts' sein, nicht Dips")
        } else {
            XCTFail("Erwartet .swap, got \(result)")
        }
    }

    func testTrizepsDrueckenUeberKopfKabelAlternativeIsDiamantLiegestuetze() {
        let result = ExerciseLibraryData.resolveAlternative(
            forExerciseName: "Trizeps-Drücken über Kopf (Kabel)", targetEnvironment: .noEquipment)
        if case .swap(let spec) = result {
            XCTAssertEqual(spec.name, "Diamant-Liegestütze",
                           "Trizeps-Drücken über Kopf (Kabel) → noEquipment muss 'Diamant-Liegestütze' sein")
        } else {
            XCTFail("Erwartet .swap, got \(result)")
        }
    }

    func testTrizepsExtensionStehendKHAlternativeIsDiamantLiegestuetze() {
        let result = ExerciseLibraryData.resolveAlternative(
            forExerciseName: "Trizeps Extension stehend (KH)", targetEnvironment: .noEquipment)
        if case .swap(let spec) = result {
            XCTAssertEqual(spec.name, "Diamant-Liegestütze",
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

    func testRudernVorgebeugtKeepsForNoEquipment()     { assertKeepForNoEquipment("Rudern vorgebeugt") }
    func testPendlayRowKeepsForNoEquipment()           { assertKeepForNoEquipment("Pendlay Row") }
    func testRudernEinarmigKHKeepsForNoEquipment()     { assertKeepForNoEquipment("Rudern einarmig (KH)") }
    func testLatzugBreitKeepsForNoEquipment()          { assertKeepForNoEquipment("Latzug (breit)") }
    func testLatzugEngKeepsForNoEquipment()            { assertKeepForNoEquipment("Latzug (eng)") }
    func testRudernMaschineKeepsForNoEquipment()       { assertKeepForNoEquipment("Rudern (Maschine)") }
    func testKabelrudernSitzendKeepsForNoEquipment()   { assertKeepForNoEquipment("Kabelrudern sitzend") }
    func testLatzugWeitKeepsForNoEquipment()           { assertKeepForNoEquipment("Latzug (weit)") }
    func testChestSupportedRowKHKeepsForNoEquipment()  { assertKeepForNoEquipment("Chest Supported Row (KH)") }
    func testPulloverKHKeepsForNoEquipment()           { assertKeepForNoEquipment("Pullover (KH)") }
    func testLatzugKabelKeepsForNoEquipment()          { assertKeepForNoEquipment("Latzug (Kabel)") }
    func testReverseFlysaMaschineKeepsForNoEquipment() { assertKeepForNoEquipment("Reverse Flys (Maschine)") }
    func testReverseFlyesKHKeepsForNoEquipment()       { assertKeepForNoEquipment("Reverse Flyes (KH)") }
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
