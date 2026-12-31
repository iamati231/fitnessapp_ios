import XCTest

/// Layout-Befunde aus dem HIG-Review. SwiftUI baut nur in der Apple-CI, deshalb prueft der Test den Quelltext.
final class HIGLayoutTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DeltiqCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Repo
        return try String(contentsOf: root.appendingPathComponent("Sources/DeltiqUI/\(path)"), encoding: .utf8)
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    func testHeaderTitlesScaleWithTheSystemTextSize() throws {
        let theme = try source("Theme.swift")
        XCTAssertTrue(theme.contains("@ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 24"))
        XCTAssertTrue(theme.contains("@ScaledMetric(relativeTo: .caption2) private var eyebrowSize: CGFloat = 11"))
        XCTAssertFalse(theme.contains(".frame(height: 52)"), "a fixed header height clips larger text")
    }
}
