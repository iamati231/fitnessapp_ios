import XCTest

/// Audit C1-02: Der TestFlight-Ablauf darf nur bei Versions-Tags starten, nicht
/// bei jedem Push auf `dev`.
final class ReleaseTriggerTests: XCTestCase {

    func testTestFlightRunsOnlyForVersionTags() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("codemagic.yaml")
        let yaml = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
        let workflow = try XCTUnwrap(yaml.range(of: "\n  testflight:\n"))
        let start = try XCTUnwrap(yaml.range(of: "\n    triggering:\n", range: workflow.upperBound..<yaml.endIndex))
        // Der Block endet beim naechsten Schluessel auf derselben Einrueckung.
        let lines = yaml[start.upperBound...].split(separator: "\n", omittingEmptySubsequences: false)
        let block = lines.prefix(while: { $0.isEmpty || $0.hasPrefix("      ") })
            .map { $0.trimmingCharacters(in: .whitespaces) }

        XCTAssertTrue(block.contains("- tag"))
        XCTAssertFalse(block.contains("- push"), "kein Release bei Branch-Pushes")
        XCTAssertFalse(block.contains("branch_patterns:"))
        XCTAssertTrue(block.contains("- pattern: 'v*'"))
    }
}
