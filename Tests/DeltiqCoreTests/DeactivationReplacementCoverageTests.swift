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
    private static let replacementsByDeactivatedName: [String: [String]] = [
        "T-Bar Rudern": [
            "Australian Pull-ups", "Chest Supported Row (KH)",
            "Farmer's Walk", "Handtuch-Rudern (Türrahmen)"
        ],
        "Nordic Curls": ["Glute-Ham Raise (BW)"],
        "Beinpresse": ["Smith Machine Leg Press"],
        "Band Chest Press stehend": ["Band Chest Press einarmig"],
        "Band Trizepsdrücken": ["Band Trizeps-Seitstreckung"]
    ]

    /// Noch offene Faelle: die Ersatzuebung(en) sind fachlich entschieden,
    /// aber ihr GIF ist noch nicht in ExerciseGifOverrides.swift gebuendelt
    /// (Rechteklaerung laeuft). Jeder Eintrag MUSS entfernt werden, sobald
    /// mindestens eine seiner Ersatzuebungen ein echtes GIF-Mapping hat --
    /// `testAllowlistedCasesAreStillActuallyPending` erzwingt das.
    private static let pendingLicenseAllowlist: Set<String> = [
        // Beinpresse -> Smith Machine Leg Press: Datensatz 0760 fachlich
        // zugeordnet, GIF noch nicht gebuendelt.
        "Beinpresse",
        // Nordic Curls -> Glute-Ham Raise (BW): Datensatz 3193 fachlich
        // zugeordnet, GIF noch nicht gebuendelt.
        "Nordic Curls",
        // Band Chest Press stehend -> Band Chest Press einarmig: Datensatz
        // 0989 fachlich zugeordnet, GIF noch nicht gebuendelt.
        "Band Chest Press stehend",
        // Band Trizepsdruecken -> Band Trizeps-Seitstreckung: Datensatz 0998
        // fachlich zugeordnet (Matrix-Begruendung: "nutzt 0998 als eigene
        // Identitaet"), GIF trotzdem noch nicht gebuendelt -- PR-#316-Review
        // Punkt 3 bestaetigt dies als echte, noch offene Luecke.
        "Band Trizepsdrücken"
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
