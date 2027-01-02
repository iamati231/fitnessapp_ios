import XCTest

/// Widgets und Live-Aktivitäten: „Darstellung“, VoiceOver, Schriftgrenze und getönter Home-Bildschirm.
/// Quelltext-Pruefung, weil die Extension und DeltiqUI nur auf Apple-Rechnern bauen.
final class WidgetAppearanceWiringTests: XCTestCase {

    private static func source(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // DeltiqCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // root
            .appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private static func widget(_ name: String) throws -> String {
        try source("App/DeltiqWidgets/\(name)")
    }

    private static let homeWidgets = ["WaterTrackerWidget.swift", "MacroProgressWidget.swift"]
    private static let activities = ["RestTimerLiveActivity.swift", "TimedWorkoutLiveActivity.swift"]

    // MARK: - AC-02: die Einstellung kommt an

    func testTheAppMirrorsTheSettingIntoTheAppGroupAtLaunchAndOnChange() throws {
        let code = try Self.source("Sources/DeltiqUI/RootView.swift")
        XCTAssertTrue(code.contains(".onChange(of: appearanceRaw, initial: true)"))
        XCTAssertTrue(code.contains("AppearancePreference.mirror(from: .standard, to: group)"))
        XCTAssertTrue(code.contains("UserDefaults(suiteName: SharedStore.appGroupIdentifier)"))
    }

    func testTheExtensionReadsTheCopyInTheAppGroup() throws {
        let code = try Self.widget("WidgetAppearance.swift")
        XCTAssertTrue(code.contains("UserDefaults(suiteName: SharedStore.appGroupIdentifier)"))
    }

    func testBothHomeWidgetsApplyTheSetting() throws {
        for name in Self.homeWidgets {
            let code = try Self.widget(name)
            XCTAssertTrue(code.contains("HomeWidgetAppearance(preference: entry.appearance)"), name)
            XCTAssertFalse(code.contains(".containerBackground("), "\(name): Grund nur über HomeWidgetAppearance")
        }
    }

    // MARK: - AC-01: Grund und Schrift der Karten gehören zusammen

    func testBothLiveActivitiesDrawThroughTheSharedCard() throws {
        for name in Self.activities {
            let code = try Self.widget(name)
            XCTAssertTrue(code.contains("ActivityCard { scheme in"), name)
            XCTAssertFalse(code.contains(".activityBackgroundTint("), "\(name): Grund nur über ActivityCard")
            XCTAssertFalse(code.contains(".foregroundStyle(.white)"), "\(name): Weiß passt nicht zur hellen Karte")
        }
        let card = try Self.widget("WidgetAppearance.swift")
        for part in [".foregroundStyle(", ".environment(\\.colorScheme, scheme)", ".activityBackgroundTint(",
                     ".activitySystemActionForegroundColor("] {
            XCTAssertTrue(card.contains(part), part)
        }
    }

    // MARK: - AC-09, AC-12, AC-13

    func testRingsBarsAndIslandSymbolsHaveSpokenNames() throws {
        for name in Self.homeWidgets {
            XCTAssertTrue(try Self.widget(name).contains(".accessibilityValue("), name)
        }
        for name in Self.activities {
            XCTAssertTrue(try Self.widget(name).contains(".accessibilityLabel("), name)
        }
        XCTAssertFalse(try Self.widget("MacroProgressWidget.swift").contains("size: 9"), "Beschriftung mind. 11 pt")
    }

    func testRestCardAndWaterButtonsCapTheTextSize() throws {
        for name in ["RestTimerLiveActivity.swift", "WaterTrackerWidget.swift"] {
            XCTAssertTrue(try Self.widget(name).contains(".dynamicTypeSize(...DynamicTypeSize.xLarge)"), name)
        }
    }

    func testProgressIsMarkedForTheTintedHomeScreen() throws {
        for name in Self.homeWidgets {
            let code = try Self.widget(name)
            XCTAssertTrue(code.contains(".widgetAccentable()"), name)
            // Farbe ist dort weg: das erreichte Ziel braucht ein Zeichen.
            XCTAssertTrue(code.contains("Image(systemName: \"checkmark\")"), name)
        }
    }

    /// Die Extension hat ihren eigenen Katalog; jeder Text braucht alle drei Sprachen.
    func testTheWidgetCatalogIsCompleteInGermanEnglishAndTurkish() throws {
        let data = Data(try Self.widget("Localizable.xcstrings").utf8)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: [String: Any]])
        var missing: [String] = []
        for (key, entry) in strings {
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            for language in ["de", "en", "tr"] where localizations[language] == nil {
                missing.append("\(key) [\(language)]")
            }
        }
        XCTAssertEqual(missing.sorted(), [])
        for key in ["%lld von %lld Gramm", "%lld von %lld Kilokalorien", "%lld von %lld Millilitern",
                    "%lld Milliliter Wasser hinzufügen"] {
            XCTAssertNotNil(strings[key], key)
        }
    }
}
