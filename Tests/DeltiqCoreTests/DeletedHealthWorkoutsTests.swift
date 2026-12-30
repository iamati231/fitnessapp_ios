import XCTest
@testable import DeltiqCore

/// Review TR3-02: ein geloeschtes, aus Health importiertes Training darf der naechste Import nicht neu anlegen.
final class DeletedHealthWorkoutsTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "DeletedHealthWorkoutsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testNothingIsRememberedAtFirst() {
        XCTAssertEqual(DeletedHealthWorkouts.all(in: defaults), [])
    }

    func testRememberedIDsAccumulate() {
        DeletedHealthWorkouts.remember("A-1", in: defaults)
        DeletedHealthWorkouts.remember("B-2", in: defaults)
        DeletedHealthWorkouts.remember("A-1", in: defaults)

        XCTAssertEqual(DeletedHealthWorkouts.all(in: defaults), ["A-1", "B-2"])
    }

    func testMergingABackupKeepsLaterDeletions() {
        DeletedHealthWorkouts.remember("after-backup", in: defaults)

        DeletedHealthWorkouts.merge("in-backup-1,in-backup-2", into: defaults)

        XCTAssertEqual(DeletedHealthWorkouts.all(in: defaults), ["after-backup", "in-backup-1", "in-backup-2"])
    }
}
