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
}
