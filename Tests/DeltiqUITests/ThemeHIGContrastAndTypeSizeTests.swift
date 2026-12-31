import XCTest

/// apple-design-Skill-Audit (HIG-Review): zwei Critical-Funde im gemeinsamen
/// Theme.swift, app-weit wirksam seit jeder Screen auf diese Tokens baut.
///
/// 1. `Color.Deltiq.textTertiary` lag bei 30% Deckkraft - nur 2.1:1 (Light) /
///    2.7:1 (Dark) Kontrast gegen `surface`, unter dem 4.5:1-Minimum fuer
///    Text < 18pt (HIG accessibility.md). Betraf u.a. den Fokus-Hinweistext
///    in ProgressHomeView und jeden Chevron in DeltiqRow.
/// 2. Eyebrow-/Section-Titel-Labels (DeltiqHeader, DeltiqSection,
///    sectionHeader(_:), sectionHeaderForKey(_:)) waren 10pt - 1pt unter
///    Apples iOS-Minimum von 11pt (HIG typography.md).
///
/// Liest den Produktionscode direkt von Disk, kein SwiftUI-Import noetig.
final class ThemeHIGContrastAndTypeSizeTests: XCTestCase {

    private var themeSource: String {
        get throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent() // DeltiqUITests
                .deletingLastPathComponent() // Tests
                .deletingLastPathComponent() // repo root
                .appendingPathComponent("Sources/DeltiqUI/Theme.swift")
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    func testTextTertiaryMeetsMinimumTextContrast() throws {
        let contents = try themeSource
        XCTAssertFalse(
            contents.contains("opacity(0.30)"),
            "textTertiary must not regress to 30% opacity (2.1:1/2.7:1 contrast, below the 4.5:1 "
                + "HIG minimum for text under 18pt)."
        )
        XCTAssertTrue(
            contents.contains("Color.black.opacity(0.55)") && contents.contains("Color.white.opacity(0.55)"),
            "textTertiary must use >=55% opacity in both light and dark to clear 4.5:1 contrast "
                + "against Color.Deltiq.surface in both modes."
        )
    }

    /// App-Review UI2-09: nicht gewaehlte Tabs lagen bei 35% Deckkraft, rund 2,4:1.
    func testUnselectedTabsAreReadable() throws {
        let root = try UISourceScan.code(of: "RootView.swift")
        XCTAssertTrue(root.contains("deltiqLight: .black.opacity(0.6), deltiqDark: .white.opacity(0.6)"))
    }

    /// App-Review UI2-25: 44-pt-Trefferflaeche fuer Zurueck und Kopfzeilen-Aktionen, Abschnittstitel als Ueberschrift.
    func testHeaderTapTargetsAndSectionHeadings() throws {
        let theme = try themeSource
        XCTAssertEqual(theme.components(separatedBy: ".frame(width: 44, height: 44)").count - 1, 2)
        XCTAssertEqual(theme.components(separatedBy: ".accessibilityAddTraits(.isHeader)").count - 1, 2)
    }

    func testNoEyebrowOrSectionLabelsBelowHIGMinimumTypeSize() throws {
        let contents = try themeSource
        XCTAssertFalse(
            contents.contains("size: 10, weight: .heavy"),
            "Eyebrow/section-header labels must be >=11pt (HIG typography.md: iOS minimum is 11pt), "
                + "not 10pt."
        )
        XCTAssertFalse(
            contents.contains("size: 10, weight: .bold"),
            "DeltiqPill's label must be >=11pt (HIG typography.md: iOS minimum is 11pt), not 10pt."
        )
    }
}
