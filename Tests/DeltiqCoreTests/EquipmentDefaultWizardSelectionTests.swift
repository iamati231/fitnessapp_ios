import XCTest
@testable import DeltiqCore

/// Ticket "Gym: Alle Gewichte und Geraete standardmaessig beruecksichtigen":
/// deckt `Equipment.defaultWizardSelection`, das `PlanBuilderView`s
/// Equipment-Wizard einmalig vorbefuellt (siehe dortige `.onAppear`-Doku).
final class EquipmentDefaultWizardSelectionTests: XCTestCase {

    /// P1 Planwahl: dieselbe Policy wie die Gym-Annahme (`UserEquipmentProfile.gymAssumption`) - alles, was ein
    /// uebliches Studio hat; Kettlebell und Widerstandsband nur auf ausdrueckliche Wahl.
    func testGymWithoutExplicitInputSelectsTheUsualStudioEquipmentButNotKettlebellOrBand() {
        let result = Equipment.defaultWizardSelection(forEnvironment: .gym, hasExplicitInput: false)
        XCTAssertEqual(result, Set(Equipment.allCases).subtracting([.kettlebell, .band]))
        XCTAssertEqual(result?.contains(.kettlebell), false)
        XCTAssertEqual(result?.contains(.band), false)
        // Dieselbe Policy wie die Annahme: jede vorausgewaehlte Kategorie hat ein verfuegbares Item im Gym-Profil.
        let assumed = UserEquipmentProfile.gymAssumption.legacyEquipmentPreferences
        XCTAssertEqual(result, assumed, "Wizard-Vorauswahl und Gym-Annahme muessen dieselben Kategorien meinen")
    }

    func testGymWithExplicitInputAppliesNoDefault() {
        // Cardio-Handoff/"Plan anpassen"/Onboarding geben die Auswahl schon
        // vor - der Gym-Default darf sie nie ueberschreiben.
        let result = Equipment.defaultWizardSelection(forEnvironment: .gym, hasExplicitInput: true)
        XCTAssertNil(result)
    }

    func testNonGymEnvironmentsApplyNoDefault() {
        for environment: EnvironmentType in [.homeGym, .noEquipment] {
            XCTAssertNil(
                Equipment.defaultWizardSelection(forEnvironment: environment, hasExplicitInput: false),
                "\(environment) soll den bestehenden (leeren) Default behalten"
            )
        }
    }

    /// Review PL1-02: "+" in der Planliste startet ohne Vorgabe. Was der Nutzer fuer sein Home-Gym erfasst hat, gehoert
    /// in die Auswahl, wie im Onboarding - sonst entsteht ein reiner Koerpergewichtsplan.
    func testHomeGymStartsWithTheStatedEquipment() {
        let stated: Set<Equipment> = [.bodyweight, .dumbbell, .barbell]
        XCTAssertEqual(
            Equipment.defaultWizardSelection(forEnvironment: .homeGym, hasExplicitInput: false, stated: stated), stated)
    }

    /// Der ganze Weg: ein Home-Gym ohne jede Angabe bleibt leer (Vorgabe des Nutzers).
    func testAHomeGymWithNothingEnteredStaysEmpty() {
        let context = EquipmentPlanningResolver.resolve(
            environment: .homeGym, individualProfile: UserEquipmentProfile(), confirmedComplete: false)
        XCTAssertNil(Equipment.defaultWizardSelection(
            forEnvironment: .homeGym, hasExplicitInput: false, stated: context.builderEquipmentPreferences))
    }

    func testNothingStatedKeepsTheEmptySelection() {
        for environment: EnvironmentType in [.homeGym, .noEquipment] {
            XCTAssertNil(Equipment.defaultWizardSelection(
                forEnvironment: environment, hasExplicitInput: false, stated: [.bodyweight]))
        }
    }

    func testStatedEquipmentNeverOverridesExplicitInputOrTheGymDefault() {
        XCTAssertNil(Equipment.defaultWizardSelection(
            forEnvironment: .homeGym, hasExplicitInput: true, stated: [.dumbbell]))
        XCTAssertEqual(
            Equipment.defaultWizardSelection(forEnvironment: .gym, hasExplicitInput: false, stated: [.dumbbell]),
            Set(Equipment.allCases).subtracting([.kettlebell, .band]))
    }
}
