import XCTest
@testable import DeltiqCore

/// Jeder Trainingsort behält seine eigene Geräteliste. Vorher gab es eine Liste für alle: nach Home-Gym → Gym →
/// Home-Gym war die eingetragene Home-Gym-Liste leer.
final class LocationEquipmentTests: XCTestCase {
    private let homeList = LocationEquipment(
        profile: UserEquipmentProfile(
            availability: [.dumbbell: .available, .rack: .unavailable, .pullUpBar: .unknown],
            counts: [.dumbbell: 2]
        ),
        confirmedComplete: true
    )

    func testHomeListSurvivesASwitchToGymAndBack() {
        var stored = StoredLocationEquipment()
        let atGym = stored.switchLocation(from: .homeGym, to: .gym, leaving: homeList)
        let start = LocationEquipment.editorStart(at: .homeGym, stored: stored[.homeGym])
        let back = stored.switchLocation(from: .gym, to: .homeGym, leaving: atGym)

        XCTAssertEqual(start.equipment, homeList.profile, "the editor shows the home list again")
        XCTAssertTrue(start.touched, "a confirmed list is saved as confirmed again")
        XCTAssertEqual(back, homeList)
    }

    func testAnotherLocationDoesNotInheritTheHomeList() {
        var stored = StoredLocationEquipment()
        XCTAssertEqual(stored.switchLocation(from: .homeGym, to: .gym, leaving: homeList), LocationEquipment())
    }

    func testGymKeepsItsOwnList() {
        let gymList = LocationEquipment(
            profile: UserEquipmentProfile(availability: [.barbell: .available, .cableStation: .unavailable]),
            confirmedComplete: true
        )
        var stored = StoredLocationEquipment()
        _ = stored.switchLocation(from: .gym, to: .homeGym, leaving: gymList)
        XCTAssertEqual(stored.switchLocation(from: .homeGym, to: .gym, leaving: homeList), gymList)
    }

    func testFirstHomeGymStartsWithNothingTicked() {
        let start = LocationEquipment.editorStart(at: .homeGym, stored: nil)
        XCTAssertTrue(start.equipment.statesNothing)
        XCTAssertFalse(start.touched)
    }

    func testUnconfirmedHomeSelectionComesBackUnconfirmed() {
        let partial = LocationEquipment(profile: UserEquipmentProfile(availability: [.kettlebell: .available]))
        let start = LocationEquipment.editorStart(at: .homeGym, stored: partial)
        XCTAssertEqual(start.equipment, partial.profile)
        XCTAssertFalse(start.touched)
    }

    /// Ohne Bestätigung gilt im Gym die Standardannahme, ausdrückliche Ausschlüsse gehen vor.
    func testGymStartKeepsExclusionsOnTopOfTheAssumption() {
        let excluded = LocationEquipment(profile: UserEquipmentProfile(availability: [.cableStation: .unavailable]))
        let start = LocationEquipment.editorStart(at: .gym, stored: excluded)
        XCTAssertEqual(start.equipment.availability(for: .cableStation), .unavailable)
        XCTAssertEqual(start.equipment.availability(for: .dumbbell), .available)
        XCTAssertFalse(start.touched)
    }

    func testStoredListsSurviveEncoding() {
        var stored = StoredLocationEquipment()
        stored.store(homeList, at: .homeGym)
        stored.store(LocationEquipment(confirmedComplete: true), at: .noEquipment)

        let decoded = StoredLocationEquipment(raw: stored.raw)
        XCTAssertEqual(decoded[.homeGym], homeList)
        XCTAssertEqual(decoded[.noEquipment], LocationEquipment(confirmedComplete: true))
        XCTAssertNil(decoded[.gym])
        XCTAssertFalse(stored.raw.contains { $0.contains(";") }, "the backup joins the entries with a semicolon")
    }

    func testStoringAgainReplacesTheOldList() {
        var stored = StoredLocationEquipment()
        stored.store(homeList, at: .homeGym)
        let smaller = LocationEquipment(profile: UserEquipmentProfile(availability: [.kettlebell: .available]))
        stored.store(smaller, at: .homeGym)
        XCTAssertEqual(stored[.homeGym], smaller)
    }

    /// Beim Import ersetzt die Sicherung nur die Orte, die sie selbst nennt.
    func testMergeKeepsTheListsTheOtherSideDoesNotName() {
        let gymList = LocationEquipment(profile: UserEquipmentProfile(availability: [.barbell: .available]))
        var stored = StoredLocationEquipment()
        stored.store(homeList, at: .homeGym)
        stored.store(LocationEquipment(confirmedComplete: true), at: .gym)
        var incoming = StoredLocationEquipment()
        incoming.store(gymList, at: .gym)

        let merged = StoredLocationEquipment(raw: StoredLocationEquipment.merged(stored.raw, with: incoming.raw))
        XCTAssertEqual(merged[.homeGym], homeList)
        XCTAssertEqual(merged[.gym], gymList)
        XCTAssertEqual(
            StoredLocationEquipment.merged(stored.raw, with: []), stored.raw,
            "a backup without stored lists removes nothing")
    }

    func testUnreadableEntriesAreSkipped() {
        let stored = StoredLocationEquipment(raw: [
            "homeGym|available|dumbbell", "homeGym|available|gone", "moon|available|rack",
            "homeGym|count|dumbbell:x", "garbage"
        ])
        XCTAssertEqual(
            stored[.homeGym],
            LocationEquipment(profile: UserEquipmentProfile(availability: [.dumbbell: .available]))
        )
    }
}
