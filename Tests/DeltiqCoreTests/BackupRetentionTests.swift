import XCTest
import DeltiqCore

/// Review DA-05/ES-05: Neue Sicherungen eines Anlasses duerfen nicht die eines anderen verdraengen.
final class BackupRetentionTests: XCTestCase {

    private struct Generation: Equatable {
        let reason: BackupFilename.Reason
        let day: Int
    }

    private func expired(_ generations: [Generation], keeping limit: Int = 5) -> [Generation] {
        BackupRetention.expired(
            generations, keeping: limit,
            reason: { $0.reason },
            date: { Date(timeIntervalSince1970: Double($0.day) * 86_400) }
        )
    }

    func testNewerSafetyBackupsDoNotPushOutTheAutomaticOnes() {
        let older = [Generation(reason: .automatic, day: 1), Generation(reason: .automatic, day: 2)]
        let newer = (3...4).map { Generation(reason: .preImport, day: $0) }
            + [Generation(reason: .preReset, day: 5)]
            + (6...7).map { Generation(reason: .manual, day: $0) }

        XCTAssertEqual(expired(older + newer), [])
    }

    func testThePreResetBackupSurvivesAnyNumberOfNewerOnes() {
        let preReset = Generation(reason: .preReset, day: 1)
        let newer = (2...8).flatMap {
            [Generation(reason: .automatic, day: $0), Generation(reason: .manual, day: $0),
             Generation(reason: .preImport, day: $0)]
        }

        XCTAssertFalse(expired([preReset] + newer).contains(preReset))
    }

    func testEachReasonKeepsItsNewestOnes() {
        let automatic = (1...7).map { Generation(reason: .automatic, day: $0) }
        let manual = (8...10).map { Generation(reason: .manual, day: $0) }

        XCTAssertEqual(
            expired(automatic + manual).sorted { $0.day < $1.day },
            [Generation(reason: .automatic, day: 1), Generation(reason: .automatic, day: 2)]
        )
    }

    func testNothingExpiresBelowTheLimit() {
        XCTAssertEqual(expired([Generation(reason: .manual, day: 1)]), [])
        XCTAssertEqual(expired([]), [])
    }
}
