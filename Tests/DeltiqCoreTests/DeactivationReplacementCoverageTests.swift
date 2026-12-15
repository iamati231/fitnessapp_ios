import XCTest
@testable import DeltiqCore

/// PR-#316-Review Punkt 3 (Issue #314): "Pending-License-Uebungen nicht als
/// bereits verfuegbare Ersatzuebungen behandeln" -- jede deaktivierte Uebung
/// braucht mindestens eine GIF-faehige (strict-mode-taugliche) Ersatzuebung,
/// sonst entsteht eine stille Planluecke, sobald `isStrictGateActive` auf
/// `true` gesetzt wird. Bekannte, noch offene Faelle sind explizit auf der
/// Allowlist unten dokumentiert statt stillschweigend zu bestehen.
final class DeactivationReplacementCoverageTests: XCTestCase {

    /// Ersatz-Zuordnung je deaktivierter Uebung. Quelle: `geeigneteAlternativen`
    /// in exercise_replacement_matrix_consolidated.json (dort pflegen, hier nur
    /// synchron halten) -- jeweils nur die fachlich entschiedene(n) Ersatzuebung(en),
    /// nicht die volle (oft laengere) Alternativen-Liste der Matrix.
    ///
    /// Review-Nachbesserung (Issue #314): "Nordic Curls", "Leg Press", "Band
    /// Chest Press stehend" und "Band Trizepsdruecken" waren verfrueht deaktiviert
    /// (ihre Ersatzuebungen sind equipment-inkompatibel und/oder pending_license)
    /// -- reaktiviert. Die 4 neu angelegten Ersatzuebungen stehen stattdessen hier
    /// als "vorbereitet" (isDeactivated), bis ihr GIF tatsaechlich lizenziert ist;
    /// die urspruengliche Uebung bleibt bis dahin die aktive, equipment-kompatible.
    private static let replacementsByDeactivatedName: [String: [String]] = [
        "T-Bar Row": ["Barbell Bent-Over Row"],
        "Glute-Ham Raise (Bodyweight)": ["Nordic Curls"],
        "Smith Machine Leg Press": ["Leg Press"],
        "Band One-Arm Chest Press": ["Standing Band Chest Press"],
        "Band Side Triceps Extension": ["Band Triceps Pushdown"]
    ]

    /// Noch offene Faelle: die Ersatzuebung(en) sind fachlich entschieden,
    /// aber ihr GIF ist noch nicht in ExerciseGifOverrides.swift gebuendelt
    /// (Rechteklaerung laeuft). Jeder Eintrag MUSS entfernt werden, sobald
    /// mindestens eine seiner Ersatzuebungen ein echtes GIF-Mapping hat --
    /// `testAllowlistedCasesAreStillActuallyPending` erzwingt das.
    ///
    /// "T-Bar Row" steht NICHT hier: sein Ersatz "Barbell Bent-Over Row" hat
    /// bereits ein echtes GIF-Mapping (Datensatz 0027.gif).
    private static let pendingLicenseAllowlist: Set<String> = [
        // Smith Machine Leg Press -> Leg Press: Leg Press hat (wie zuvor der
        // Deaktivierung) noch kein eigenes GIF-Mapping (das 0760.gif-Override
        // war fachlich falsch und wurde entfernt, PR-#316-Review Punkt 1).
        "Smith Machine Leg Press",
        // Glute-Ham Raise (BW) -> Nordic Curls: Nordic Curls hat (wie zuvor der
        // Deaktivierung) noch kein eigenes GIF-Mapping.
        "Glute-Ham Raise (Bodyweight)",
        // Band Chest Press einarmig -> Band Chest Press stehend: noch kein
        // GIF-Mapping.
        "Band One-Arm Chest Press",
        // Band Trizeps-Seitstreckung -> Band Trizepsdruecken: noch kein
        // GIF-Mapping.
        "Band Side Triceps Extension"
    ]

    private func hasGifMapping(_ name: String) -> Bool {
        ExerciseMediaProvider.gifFileName(forExerciseName: name) != nil
    }

    /// Jede deaktivierte Uebung muss hier dokumentiert sein (und umgekehrt) --
    /// eine neue Deaktivierung ohne Eintrag faellt sofort auf, statt
    /// stillschweigend ungeprueft zu bleiben (Vorgabe: "vorzeitige
    /// Deaktivierungen ... verhindern").
    func testEveryDeactivatedExerciseHasADocumentedReplacement() {
        let deactivatedNames = Set(ExerciseLibraryData.all.filter(\.isDeactivated).map(\.name))
        let documentedNames = Set(Self.replacementsByDeactivatedName.keys)

        let undocumented = deactivatedNames.subtracting(documentedNames)
        XCTAssertTrue(undocumented.isEmpty,
                       "Neue deaktivierte Uebung(en) ohne dokumentierten Ersatz: \(undocumented.sorted()) -- in replacementsByDeactivatedName ergaenzen und GIF-Abdeckung pruefen, bevor deaktiviert wird")

        let stale = documentedNames.subtracting(deactivatedNames)
        XCTAssertTrue(stale.isEmpty,
                       "replacementsByDeactivatedName fuehrt nicht mehr deaktivierte Uebung(en): \(stale.sorted()) -- Eintrag entfernen (Uebung wurde reaktiviert oder geloescht)")
    }

    /// Fuer jede NICHT auf der Allowlist stehende deaktivierte Uebung muss
    /// mindestens eine Ersatzuebung bereits ein echtes GIF-Mapping haben --
    /// sonst waere eine neue, unbemerkte Planluecke entstanden, sobald der
    /// strikte Modus aktiviert wird.
    func testNonAllowlistedReplacementsAreGifMapped() {
        for (deactivated, replacements) in Self.replacementsByDeactivatedName
        where !Self.pendingLicenseAllowlist.contains(deactivated) {
            XCTAssertTrue(replacements.contains(where: hasGifMapping),
                           "'\(deactivated)' ist deaktiviert, aber KEINE seiner dokumentierten Ersatzuebungen \(replacements) hat ein GIF-Mapping -- Planluecke im strikten Modus (PR-#316-Review Punkt 3)")
        }
    }

    /// Jeder Allowlist-Eintrag muss weiterhin tatsaechlich offen sein --
    /// sobald irgendeine seiner Ersatzuebungen ein GIF-Mapping bekommt, muss
    /// der Eintrag oben entfernt werden (sonst wuerde der Fortschritt bei der
    /// Lizenzklaerung verschleiert statt sichtbar zu werden).
    func testAllowlistedCasesAreStillActuallyPending() {
        for deactivated in Self.pendingLicenseAllowlist {
            guard let replacements = Self.replacementsByDeactivatedName[deactivated] else {
                XCTFail("Allowlist-Eintrag '\(deactivated)' hat keine Ersatzuebungen-Zuordnung mehr")
                continue
            }
            XCTAssertFalse(replacements.contains(where: hasGifMapping),
                            "'\(deactivated)' steht noch auf der Pending-License-Allowlist, aber eine Ersatzuebung aus \(replacements) hat inzwischen ein GIF-Mapping -- aus pendingLicenseAllowlist entfernen")
        }
    }
}
