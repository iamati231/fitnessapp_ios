import XCTest
@testable import DeltiqCore

/// Kontrast der Markenfarben nach Apples Human Interface Guidelines: 4,5:1 fuer Text.
/// Die UI-Regeln darunter lesen den Quelltext, weil DeltiqUI nur auf Apple-Rechnern baut.
final class BrandContrastTests: XCTestCase {
    private func assertReadable(_ text: Int, on surface: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(
            BrandPalette.contrast(text, surface), 4.5,
            "\(String(text, radix: 16)) auf \(String(surface, radix: 16))", file: file, line: line)
    }

    func testContrastFormula() {
        XCTAssertEqual(BrandPalette.contrast(0x000000, 0xFFFFFF), 21, accuracy: 0.001)
        XCTAssertEqual(BrandPalette.contrast(0xFFFFFF, 0xFFFFFF), 1, accuracy: 0.001)
    }

    func testOrangeTextIsReadableOnLightSurfaces() {
        for surface in [BrandPalette.lightSurface, BrandPalette.lightBackground] {
            assertReadable(BrandPalette.orangeText, on: surface)
            // Orange getoente Plaketten.
            assertReadable(BrandPalette.orangeText, on: BrandPalette.blend(BrandPalette.orange, 0.16, over: surface))
        }
        // `.bordered`-Knoepfe toenen ihre Flaeche mit der Schriftfarbe; sie sitzen auf Karten.
        assertReadable(
            BrandPalette.orangeText,
            on: BrandPalette.blend(BrandPalette.orangeText, 0.15, over: BrandPalette.lightSurface))
    }

    func testBrightOrangeIsReadableAsTextOnDarkSurfaces() {
        for surface in [BrandPalette.darkSurface, BrandPalette.darkBackground] {
            assertReadable(BrandPalette.orange, on: surface)
            assertReadable(BrandPalette.orange, on: BrandPalette.blend(BrandPalette.orange, 0.16, over: surface))
        }
    }

    func testLabelsOnSolidOrangeAreReadable() {
        assertReadable(BrandPalette.onOrange, on: BrandPalette.orange)
        assertReadable(BrandPalette.onOrange, on: BrandPalette.orangeDeep)
        // Wisch-Aktionen zeichnen iOS immer in Weiss.
        assertReadable(0xFFFFFF, on: BrandPalette.orangeText)
    }

    // MARK: - Widgets und Live-Aktivitäten (AC-03)

    /// Helle Gründe der Widgets: Karte, App-Grund und der Systemgrund `.fill.tertiary` (ungefähr #EFEFF0).
    private static let lightWidgetGrounds = [
        BrandPalette.lightSurface, BrandPalette.lightBackground,
        BrandPalette.blend(0x767680, 0.12, over: 0xFFFFFF),
    ]

    func testWidgetInksAreReadableOnLightGrounds() {
        for surface in Self.lightWidgetGrounds {
            for ink in [BrandPalette.greenText, BrandPalette.yellowText, BrandPalette.cyanText, BrandPalette.orangeText] {
                assertReadable(ink, on: surface)
            }
        }
    }

    /// Die `.bordered`-Knöpfe der Zeit-Karte tönen ihre Fläche mit der Symbolfarbe; ein Symbol braucht 3:1.
    func testWidgetInksStayVisibleOnTheirOwnTint() {
        for ink in [BrandPalette.greenText, BrandPalette.cyanText, BrandPalette.orangeText] {
            let tinted = BrandPalette.blend(ink, 0.15, over: BrandPalette.lightSurface)
            XCTAssertGreaterThanOrEqual(BrandPalette.contrast(ink, tinted), 3, String(ink, radix: 16))
        }
    }

    // MARK: - Verdrahtung

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Alle Swift-Dateien der Oberflaeche als (Name, Zeilen).
    private static func uiSources() throws -> [(name: String, lines: [String])] {
        let folder = root.appendingPathComponent("Sources/DeltiqUI")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        return try enumerator.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8).components(separatedBy: .newlines)) }
    }

    /// Die Zeile, an der die Modifier-Kette von Zeile `index` haengt.
    private static func owner(of index: Int, in lines: [String]) -> String {
        func indent(_ line: String) -> Int { line.prefix { $0 == " " }.count }
        let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(".") else { return trimmed }
        for earlier in stride(from: index - 1, through: max(0, index - 60), by: -1) {
            let candidate = lines[earlier].trimmingCharacters(in: .whitespaces)
            if candidate.isEmpty || candidate.hasPrefix(".") || candidate.hasPrefix("//") || candidate.hasPrefix(")") {
                continue
            }
            if indent(lines[earlier]) <= indent(lines[index]) { return candidate }
        }
        return trimmed
    }

    /// Helles Orange als Schrift oder Symbol ist nur in Diagrammen erlaubt.
    func testBrightOrangeIsNeverATextColour() throws {
        let pattern = #"foregroundStyle\([^)]*Color\.deltiqOrange\b"#
        var hits: [String] = []
        for file in try Self.uiSources() {
            for (index, line) in file.lines.enumerated()
            where line.range(of: pattern, options: .regularExpression) != nil {
                if Self.owner(of: index, in: file.lines).contains("Mark(") { continue }
                hits.append("\(file.name):\(index + 1)")
            }
        }
        XCTAssertEqual(hits.sorted(), [])
    }

    /// System-Orange (#FF9500) ist als Schrift noch blasser; es bleibt fuer getoente Flaechen und Diagramme.
    func testSystemOrangeIsOnlyATintedSurface() throws {
        let pattern = #"(?<![A-Za-z0-9_])(Color)?\.orange\b(?!\)?\.opacity)"#
        var hits: [String] = []
        for file in try Self.uiSources() {
            for (index, line) in file.lines.enumerated()
            where line.range(of: pattern, options: .regularExpression) != nil {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                if Self.owner(of: index, in: file.lines).contains("Mark(") { continue }
                hits.append("\(file.name):\(index + 1)")
            }
        }
        XCTAssertEqual(hits.sorted(), [])
    }

    /// Wisch-Aktionen beschriftet iOS immer weiss: dafuer gibt es die dunkle Flaeche.
    func testSwipeActionsUseTheDarkOrange() throws {
        var hits: [String] = []
        for file in try Self.uiSources() {
            var depth = 0
            var inside = false
            for (index, line) in file.lines.enumerated() {
                if line.contains(".swipeActions") { inside = true }
                guard inside else { continue }
                if line.contains("tint(Color.deltiqOrange)") || line.contains("tint(Color.deltiqOrangeText)") {
                    hits.append("\(file.name):\(index + 1)")
                }
                depth += line.filter { $0 == "{" }.count - line.filter { $0 == "}" }.count
                if depth <= 0, line.contains("}") { inside = false }
            }
        }
        XCTAssertEqual(hits.sorted(), [])
    }

    /// Die Belastungs-Plaketten schreiben mit derselben Farbe, mit der sie sich toenen.
    func testLoadLevelCapsulesUseTheReadableOrange() throws {
        for name in ["PlanBuilderView.swift", "PlanLoadLevel+DisplayColor.swift"] {
            let file = try XCTUnwrap(try Self.uiSources().first { $0.name == name })
            XCTAssertTrue(
                file.lines.contains { $0.contains("case .medium: return Color.deltiqOrangeText") }, name)
        }
    }

    /// Ein abgeblendetes Orange ist im Dunkelmodus zu dunkel fuer schwarze Schrift.
    func testADimmedButtonDoesNotKeepBlackTextOnHalfOrange() throws {
        let recipe = try XCTUnwrap(try Self.uiSources().first { $0.name == "RecipeDetailView.swift" })
        XCTAssertFalse(recipe.lines.contains { $0.contains("Color.deltiqOrange.opacity(isSaving") })
    }

    /// Home-Bildschirm-Widgets haben hellen Grund. Die dunkle Insel bleibt hell-orange; die Karten der
    /// Live-Aktivitaeten waehlen den Ton nach ihrem Grund (WidgetAppearanceWiringTests).
    func testHomeScreenWidgetsWriteInTheReadableOrange() throws {
        for name in ["WaterTrackerWidget.swift", "MacroProgressWidget.swift"] {
            let code = try String(
                contentsOf: Self.root.appendingPathComponent("App/DeltiqWidgets/\(name)"), encoding: .utf8)
            for bright in [".foregroundStyle(.orange)", ".foregroundStyle(deltiqOrange)", ".tint(deltiqOrange)"] {
                XCTAssertFalse(code.contains(bright), "\(name): \(bright)")
            }
        }
    }

    /// Auf satter Orangeflaeche steht keine weisse Schrift.
    func testNoWhiteTextOnSolidOrange() throws {
        let surface = #"(background|fill)\(([A-Za-z]+ \? )?(Color\.deltiqOrange(\.gradient)?(?![.\w])|Color\.Deltiq\.primaryGradient|Color\.accentColor)|^\s*Color\.deltiqOrange\.gradient,"#
        let white = #"foregroundStyle\((Color)?\.white|\? \.white|\? Color\.white"#
        var hits: [String] = []
        for file in try Self.uiSources() {
            for (index, line) in file.lines.enumerated()
            where line.range(of: surface, options: .regularExpression) != nil {
                for near in max(0, index - 10)...min(file.lines.count - 1, index + 4)
                where file.lines[near].range(of: white, options: .regularExpression) != nil {
                    hits.append("\(file.name):\(near + 1)")
                }
            }
        }
        XCTAssertEqual(Set(hits).sorted(), [])
    }

    func testEveryProminentButtonUsesTheReadableStyle() throws {
        var hits: [String] = []
        for file in try Self.uiSources() where file.name != "Theme.swift" {
            for (index, line) in file.lines.enumerated()
            where line.contains("buttonStyle(.borderedProminent)") && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                hits.append("\(file.name):\(index + 1)")
            }
        }
        XCTAssertEqual(hits.sorted(), [])
    }

    func testAppTintAndSystemAccentUseTheReadableOrange() throws {
        let app = try String(contentsOf: Self.root.appendingPathComponent("App/Deltiq/DeltiqApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains(".tint(Color.deltiqOrangeText)"))

        // Systemdialoge nehmen die Akzentfarbe aus dem Asset-Katalog.
        let asset = try String(
            contentsOf: Self.root.appendingPathComponent("App/Deltiq/Assets.xcassets/AccentColor.colorset/Contents.json"),
            encoding: .utf8)
        let colors = try XCTUnwrap(
            (try JSONSerialization.jsonObject(with: Data(asset.utf8)) as? [String: Any])?["colors"] as? [[String: Any]])
        func hex(_ entry: [String: Any]) -> Int {
            let parts = (entry["color"] as? [String: Any])?["components"] as? [String: String] ?? [:]
            return ["red", "green", "blue"].reduce(0) { $0 << 8 | (Int(parts[$1]?.dropFirst(2) ?? "", radix: 16) ?? 0) }
        }
        XCTAssertEqual(colors.filter { $0["appearances"] == nil }.map(hex), [BrandPalette.orangeText])
        XCTAssertEqual(colors.filter { $0["appearances"] != nil }.map(hex), [BrandPalette.orange])
    }
}
