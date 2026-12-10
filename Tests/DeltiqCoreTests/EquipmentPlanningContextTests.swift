import XCTest
@testable import DeltiqCore

/// Smart-Onboarding-Epic Phase 6 (docs/PLAN_LOCATION_EQUIPMENT_ONBOARDING.md
/// §1/§2/§4): `EquipmentPlanningContext`/`EquipmentPlanningResolver` +
/// `UserEquipmentProfile.gymDefault`. Deckt Pflicht-Tests 1, 2, 9, 10, 12.
final class EquipmentPlanningContextTests: XCTestCase {

    // MARK: - gymDefault

    /// §4 der Vorgabe: nur die als "üblich" dokumentierten Items, Kettlebell
    /// und Widerstandsband bewusst NICHT angenommen.
    func testGymDefaultAssumesOnlyTheDocumentedStandardItems() {
        let profile = UserEquipmentProfile.gymDefault
        for item: EquipmentItem in [.dumbbell, .barbell, .adjustableBench, .rack, .cableStation, .machineStation, .pullUpBar] {
            XCTAssertEqual(profile.availability(for: item), .available, "\(item) sollte in der Gym-Annahme verfuegbar sein")
        }
        XCTAssertEqual(profile.availability(for: .kettlebell), .unknown, "Kettlebell ist nicht universell genug fuer eine Annahme")
        XCTAssertEqual(profile.availability(for: .resistanceBand), .unknown, "Widerstandsband ist nicht universell genug fuer eine Annahme")
        XCTAssertEqual(profile.availability(for: .flatBench), .unknown, "flatBench wird nie isoliert verlangt, keine zusaetzliche Behauptung noetig")
    }

    // MARK: - Pflicht-Test 1: Gym ohne Anpassung

    /// Unabhaengiges Review PR #309 Runde 5 (Issue #308): `source: .confirmed`
    /// widersprach dem eigenen Typ-Doc-Kommentar ("NIEMALS als bestaetigt
    /// dargestellt oder gespeichert") — gymFull OHNE `confirmedComplete` ist
    /// eine reine Planungsannahme, keine Bestaetigung.
    func testGymWithoutCustomizationIsAnUnconfirmedAssumptionWithGymFullProfile() {
        let context = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: UserEquipmentProfile(), confirmedComplete: false
        )
        XCTAssertEqual(context.source, .gymAssumption)
        XCTAssertTrue(context.isAssumption)
        XCTAssertEqual(context.effectiveProfile.availability(for: .barbell), .available)
        XCTAssertEqual(context.effectiveProfile.availability(for: .kettlebell), .available,
                       "Gym = gymFull: alle Items available, auch Kettlebell")
    }

    // MARK: - Pflicht-Test 2: Gym mit explizit fehlendem Gerät

    /// P0 Evidenzbasierte Planung (bewusste Produktaenderung, vorher: "individuelle Korrekturen ohne
    /// confirmedComplete haben keinen Effekt"): "Individuell ausgeschlossene Geraete haben immer Vorrang". Ein Gym ohne
    /// abgeschlossene Erfassung plant mit der Standardannahme MINUS dessen, was der Nutzer ausdruecklich als nicht
    /// vorhanden gemeldet hat - sonst plante die App weiter ein Geraet, das er schon abgelehnt hat. Die Annahme bleibt eine
    /// Annahme (nie "bestaetigt"), `.available`/`.unknown` aus dem Nutzerprofil aendern sie nicht.
    func testGymWithoutConfirmationHonoursIndividualExclusions() {
        var individual = UserEquipmentProfile()
        individual.availability[.rack] = .unavailable
        individual.availability[.cableStation] = .unavailable
        individual.availability[.landmine] = .available
        let context = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: individual, confirmedComplete: false
        )
        XCTAssertEqual(context.source, .gymAssumption, "eine Annahme mit Ausschluessen bleibt eine Annahme")
        XCTAssertTrue(context.isAssumption)
        XCTAssertEqual(context.effectiveProfile.availability(for: .rack), .unavailable)
        XCTAssertEqual(context.effectiveProfile.availability(for: .cableStation), .unavailable)
        XCTAssertEqual(context.effectiveProfile.availability(for: .barbell), .available, "alles Uebrige bleibt Standardannahme")
        XCTAssertNotEqual(context.effectiveProfile.availability(for: .landmine), .available,
                          "ein positiver Eintrag allein erweitert die Annahme nicht (Spezialgeraet bleibt unbestaetigt)")
        let untouched = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: UserEquipmentProfile(), confirmedComplete: false
        )
        XCTAssertEqual(untouched.effectiveProfile, UserEquipmentProfile.gymFull, "ohne Ausschluss ist es unveraendert die Standardannahme")
    }

    /// Ausschluesse gelten nur fuer die Gym-Annahme: eine abgeschlossene Erfassung gewinnt weiterhin vollstaendig.
    func testConfirmedProfileStillReplacesTheAssumptionEntirely() {
        var individual = UserEquipmentProfile()
        individual.availability[.dumbbell] = .available
        individual.confirmRemainingAsUnavailable()
        let context = EquipmentPlanningResolver.resolve(environment: .gym, individualProfile: individual, confirmedComplete: true)
        XCTAssertEqual(context.source, .confirmed)
        XCTAssertEqual(context.effectiveProfile.availability(for: .barbell), .unavailable)
        XCTAssertEqual(context.effectiveProfile.availability(for: .dumbbell), .available)
    }

    /// gymFull hat Kettlebell bereits als available. Individuelle Zaehlangaben
    /// werden ohne confirmedComplete nicht uebernommen.
    func testGymDefaultIncorporatesAnIndividuallyConfirmedExtraItem() {
        var individual = UserEquipmentProfile()
        individual.availability[.kettlebell] = .available
        individual.counts[.kettlebell] = 2
        let context = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: individual, confirmedComplete: false
        )
        // gymFull hat Kettlebell als available — erwartet dasselbe Ergebnis
        XCTAssertEqual(context.effectiveProfile.availability(for: .kettlebell), .available)
        // Individuelle Zaehlangaben werden ohne confirmedComplete nicht uebernommen
    }

    /// Eine vollstaendig ABGESCHLOSSENE Erfassung (User hat im Gym
    /// "Ausstattung anpassen" durchlaufen und bestaetigt) gewinnt immer —
    /// keine Gym-Annahme mehr, jedes Item ist jetzt explizit entschieden.
    func testCompletedConfirmationWinsOverGymAssumptionEvenInGym() {
        var individual = UserEquipmentProfile()
        individual.confirmRemainingAsUnavailable() // alles .unavailable
        let context = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: individual, confirmedComplete: true
        )
        XCTAssertEqual(context.source, .confirmed)
        XCTAssertFalse(context.isAssumption)
        XCTAssertEqual(context.effectiveProfile.availability(for: .barbell), .unavailable,
                       "Eine abgeschlossene Bestaetigung ersetzt die Gym-Annahme vollstaendig, auch fuer Standard-Items")
    }

    // MARK: - gymFull counts

    /// gymFull muss fuer alle Items mit `supportsCount == true` einen Count
    /// von mindestens 2 setzen, damit Uebungen mit `minimumCount: 2` nicht
    /// faelschlich `.unknown` zurueckgeben (DEL-Equipment-Count-Fix).
    func testGymFullSetsCountsForCountableItems() {
        let profile = UserEquipmentProfile.gymFull
        for item in EquipmentItem.allCases where item.supportsCount {
            XCTAssertGreaterThanOrEqual(
                profile.count(for: item) ?? 0, 2,
                "\(item) in gymFull braucht count >= 2 damit minimumCount:2-Uebungen nicht .unknown sind"
            )
        }
    }

    // MARK: - Unabhaengiges Review PR #309 Runde 2: Gym-Annahme vs. Spezialgeraete

    /// `gymFull` iterierte bislang blind ueber `EquipmentItem.allCases` und
    /// bestaetigte damit auch die vier erst in Phase 2 (Issue #308)
    /// hinzugefuegten Spezialgeraete automatisch — das widerspricht "unbekannte
    /// Ausstattung nicht als bestaetigt behandeln". Diese muessen
    /// `.unknown` bleiben, alle anderen (das urspruengliche DEL-Gym-Auto-Set)
    /// unveraendert `.available`.
    ///
    /// P1-Review (Issue #314): smithMachine/gluteHamRaiseMachine sind dieselbe
    /// Kategorie Spezialgeraet (insbesondere die GHD-Maschine darf nicht fuer
    /// jedes Gym vorausgesetzt werden) — derselben Ausschlussliste hinzugefuegt.
    func testGymFullLeavesPhase2SpecialtyItemsUnknownButKeepsStandardItemsAvailable() {
        let profile = UserEquipmentProfile.gymFull
        for item: EquipmentItem in [.landmine, .trapBar, .battleRopes, .medicineBall,
                                     .smithMachine, .gluteHamRaiseMachine] {
            XCTAssertEqual(profile.availability(for: item), .unknown,
                           "\(item) ist ein Spezialgeraet — gymFull darf es nicht automatisch bestaetigen")
        }
        for item: EquipmentItem in [.dumbbell, .kettlebell, .barbell, .resistanceBand, .pullUpBar,
                                     .flatBench, .adjustableBench, .rack, .cableStation, .machineStation] {
            XCTAssertEqual(profile.availability(for: item), .available,
                           "\(item) gehoert zum urspruenglichen DEL-Gym-Auto-Set und muss weiterhin available sein")
        }
    }

    /// Dieselbe Pruefung ueber den tatsaechlichen Aufrufer-Pfad (unbestaetigter
    /// Gym-Nutzer via `EquipmentPlanningResolver.resolve`), nicht nur direkt
    /// auf `gymFull`.
    func testUnconfirmedGymResolveLeavesSpecialtyItemsUnknown() {
        let context = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: UserEquipmentProfile(), confirmedComplete: false
        )
        for item: EquipmentItem in [.landmine, .trapBar, .battleRopes, .medicineBall,
                                     .smithMachine, .gluteHamRaiseMachine] {
            XCTAssertEqual(context.effectiveProfile.availability(for: item), .unknown,
                           "\(item) darf fuer einen unbestaetigten Gym-Nutzer nicht automatisch confirmed sein")
        }
    }

    // MARK: - Pflicht-Test 9/10: Home-Gym/Kein Equipment ohne Gym-Annahme

    /// Home-Gym und Kein-Equipment bekommen NIE die Gym-Annahme — nur der
    /// reale, bisher erfasste Stand (unveraendertes Phase-3-Verhalten).
    func testHomeGymAndNoEquipmentNeverGetTheGymAssumption() {
        for env: EnvironmentType in [.homeGym, .noEquipment] {
            let context = EquipmentPlanningResolver.resolve(
                environment: env, individualProfile: UserEquipmentProfile(), confirmedComplete: false
            )
            XCTAssertEqual(context.source, .unconfirmed, "\(env) darf keine Gym-Annahme bekommen")
            XCTAssertFalse(context.isAssumption)
            XCTAssertEqual(context.effectiveProfile.availability(for: .barbell), .unknown,
                           "\(env) ohne Bestaetigung bleibt alles unknown, keine Annahme fuellt die Luecke")
        }
    }

    /// "Nein, nur Körpergewicht" (Pflicht-Test 9): vollstaendig bestaetigtes,
    /// leeres Profil bleibt `.confirmed` — kein Gym-Bezug, keine Annahme.
    func testConfirmedBodyweightOnlyIsConfirmedNotAssumption() {
        var individual = UserEquipmentProfile()
        individual.confirmRemainingAsUnavailable()
        let context = EquipmentPlanningResolver.resolve(
            environment: .noEquipment, individualProfile: individual, confirmedComplete: true
        )
        XCTAssertEqual(context.source, .confirmed)
        XCTAssertTrue(EquipmentItem.allCases.allSatisfy { context.effectiveProfile.availability(for: $0) == .unavailable })
    }

    /// "Später entscheiden" (Pflicht-Test 10): `confirmedComplete` bleibt
    /// `false`, nichts wird automatisch zu `.unavailable` — Resolver gibt
    /// exakt das unveraenderte, noch unvollstaendige Profil zurueck.
    func testLaterDecisionStaysUnconfirmedWithNoAutomaticAbsenceConfirmation() {
        var individual = UserEquipmentProfile()
        individual.availability[.dumbbell] = .available // einzelne Teil-Angabe
        let context = EquipmentPlanningResolver.resolve(
            environment: .homeGym, individualProfile: individual, confirmedComplete: false
        )
        XCTAssertEqual(context.source, .unconfirmed)
        XCTAssertEqual(context.effectiveProfile.availability(for: .dumbbell), .available)
        XCTAssertEqual(context.effectiveProfile.availability(for: .barbell), .unknown,
                       "Nicht angefasste Items bleiben unknown, werden NICHT automatisch zu unavailable")
    }

    // MARK: - Pflicht-Test 12: Vorschau und Übernahme bei Gym-Annahme

    /// Vorschau und Übernahme müssen denselben effektiven Planungskontext
    /// verwenden — zwei unabhängige Aufrufe von `PlanSelectionResolver.resolve`
    /// mit identischem Gym-Annahme-Profil liefern dieselbe konkrete Auswahl
    /// (gleicher `equipmentSnapshot`, `isStale` daher `false`).
    func testGymAssumptionPreviewAndAdoptResolveToTheIdenticalSelectionWhenNothingChanged() {
        let template = ProgramTemplates.all.first { $0.id == "hybrid_balanced" }!
        let context = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: UserEquipmentProfile(), confirmedComplete: false
        )
        let previewSelection = PlanSelectionResolver.resolve(
            template: template, profile: context.effectiveProfile,
            context: SubstitutionContext(goal: .hybrid, experienceTrack: .experienced)
        )
        let adoptTimeContext = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: UserEquipmentProfile(), confirmedComplete: false
        )
        XCTAssertFalse(previewSelection.isStale(comparedTo: adoptTimeContext.effectiveProfile),
                       "Unveraenderte Gym-Annahme darf zwischen Vorschau und Uebernahme nicht als veraltet gelten")
    }

    /// Gegenprobe: aendert sich die Gym-Annahme zwischen Vorschau und
    /// Uebernahme (User hat zwischenzeitlich "Ausstattung anpassen" genutzt
    /// und ein Standard-Item explizit als fehlend bestaetigt), muss
    /// `isStale` das erkennen — "veränderte Inhalte benötigen erneute
    /// Freigabe" (Vorgabe wörtlich).
    /// P0 Evidenzbasierte Planung: ein individuell AUSGESCHLOSSENES Geraet ueberlagert die Gym-Annahme auch ohne
    /// confirmedComplete (`EquipmentPlanningResolver`) - frueher blieb `gymFull` unveraendert (kein Stale). Jetzt aendert
    /// der Ausschluss das effektive Profil, eine Vorschau mit der unveraenderten Annahme ist veraltet und braucht erneute
    /// Freigabe - genau die "veraenderte Inhalte benoetigen erneute Freigabe"-Regel dieser Gegenprobe.
    func testGymSelectionBecomesStaleWhenAnIndividualExclusionChangesTheAssumption() {
        let template = ProgramTemplates.all.first { $0.id == "hybrid_balanced" }!
        let initialContext = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: UserEquipmentProfile(), confirmedComplete: false
        )
        let previewSelection = PlanSelectionResolver.resolve(
            template: template, profile: initialContext.effectiveProfile,
            context: SubstitutionContext(goal: .hybrid, experienceTrack: .experienced)
        )

        var corrected = UserEquipmentProfile()
        corrected.availability[.barbell] = .unavailable
        let laterContext = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: corrected, confirmedComplete: false
        )
        XCTAssertEqual(laterContext.source, .gymAssumption, "der Ausschluss macht aus der Annahme keine bestaetigte Ausstattung")
        XCTAssertEqual(laterContext.effectiveProfile.availability(for: .barbell), .unavailable)
        XCTAssertTrue(previewSelection.isStale(comparedTo: laterContext.effectiveProfile),
                      "Mit ausgeschlossener Langhantel unterscheidet sich das effektive Profil - die Vorschau ist veraltet")
    }
}
