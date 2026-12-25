import XCTest
@testable import DeltiqCore

/// Audit S3-03: Dateiname und Link eigener Übungsmedien wandern durch die
/// Sicherung. Ein Import darf dabei nur Namen übernehmen, die die App selbst
/// vergibt, und nur die Links, die auch der Editor annimmt.
final class CustomExerciseMediaRulesTests: XCTestCase {

    func testAcceptsAppGeneratedFilenames() {
        for ext in ["mp4", "mov", "gif", "MOV", "m4v"] {
            let name = "\(UUID().uuidString).\(ext)"
            XCTAssertTrue(CustomExerciseMediaRules.isValidFilename(name), name)
        }
    }

    func testRejectsPathsAndForeignNames() {
        let uuid = UUID().uuidString
        for name in ["", "video.mp4", uuid, "\(uuid).", "../\(uuid).mp4", "a/\(uuid).mp4",
                     "\(uuid).mp4/..", "..\\\(uuid).mp4", "\(uuid).m p4", "\(uuid).mp4.exe.zipzipzip"] {
            XCTAssertFalse(CustomExerciseMediaRules.isValidFilename(name), name)
        }
    }

    func testOnlyYouTubeShortsLinksAreSupported() {
        for link in ["https://youtube.com/shorts/abc123", "https://www.youtube.com/shorts/abc123",
                     "https://m.youtube.com/shorts/abc123"] {
            XCTAssertTrue(CustomExerciseMediaRules.isSupportedYouTubeURL(link), link)
        }
        for link in ["", "https://youtube.com/watch?v=abc", "https://youtu.be/abc",
                     "https://example.org/shorts/abc", "javascript:alert(1)"] {
            XCTAssertFalse(CustomExerciseMediaRules.isSupportedYouTubeURL(link), link)
        }
    }
}
