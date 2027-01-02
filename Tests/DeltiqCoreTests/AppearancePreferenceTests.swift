import XCTest
@testable import DeltiqCore

/// „Darstellung“ gilt auch für Widgets und Live-Aktivitäten: Lesen, Spiegeln in die App-Gruppe und die Wahl
/// zwischen hell und dunkel.
final class AppearancePreferenceTests: XCTestCase {

    private var suites: [String] = []

    override func tearDown() {
        for suite in suites { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        suites = []
        super.tearDown()
    }

    private func makeDefaults() throws -> UserDefaults {
        let suite = "AppearancePreferenceTests.\(UUID().uuidString)"
        suites.append(suite)
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    func testUnknownAndMissingValuesMeanSystem() {
        XCTAssertEqual(AppearancePreference(stored: "light"), .light)
        XCTAssertEqual(AppearancePreference(stored: "dark"), .dark)
        XCTAssertEqual(AppearancePreference(stored: "system"), .system)
        XCTAssertEqual(AppearancePreference(stored: nil), .system)
        XCTAssertEqual(AppearancePreference(stored: "Hell"), .system)
        XCTAssertEqual(AppearancePreference.read(from: nil), .system)
    }

    func testTheKeyIsTheOneOfTheSettingsPicker() {
        XCTAssertEqual(AppearancePreference.defaultsKey, "pref_appearance")
    }

    func testMirrorCopiesTheChoiceAndReportsChangesOnly() throws {
        let app = try makeDefaults()
        let group = try makeDefaults()

        // Nie umgestellt: nichts zu tun.
        XCTAssertFalse(AppearancePreference.mirror(from: app, to: group))
        XCTAssertNil(group.string(forKey: "pref_appearance"))

        app.set("light", forKey: "pref_appearance")
        XCTAssertTrue(AppearancePreference.mirror(from: app, to: group))
        XCTAssertEqual(AppearancePreference.read(from: group), .light)
        XCTAssertFalse(AppearancePreference.mirror(from: app, to: group))

        app.set("system", forKey: "pref_appearance")
        XCTAssertTrue(AppearancePreference.mirror(from: app, to: group))
        XCTAssertEqual(AppearancePreference.read(from: group), .system)

        app.set("dark", forKey: "pref_appearance")
        XCTAssertFalse(AppearancePreference.mirror(from: app, to: nil))
    }

    func testHomeWidgetsForceTheChoiceOnlyOnTheirOwnFullColourBackground() {
        XCTAssertEqual(AppearancePreference.light.forcedWidgetDark(showsBackground: true, isFullColor: true), false)
        XCTAssertEqual(AppearancePreference.dark.forcedWidgetDark(showsBackground: true, isFullColor: true), true)
        XCTAssertNil(AppearancePreference.system.forcedWidgetDark(showsBackground: true, isFullColor: true))
        // StandBy und getönter Home-Bildschirm: iOS nimmt den Grund weg oder ersetzt die Farben.
        XCTAssertNil(AppearancePreference.light.forcedWidgetDark(showsBackground: false, isFullColor: true))
        XCTAssertNil(AppearancePreference.light.forcedWidgetDark(showsBackground: true, isFullColor: false))
    }

    func testTheLockScreenCardFollowsTheChoiceAndStaysDarkWhenDimmedOrFullScreen() {
        func isDark(_ preference: AppearancePreference, _ systemIsDark: Bool, dimmed: Bool = false,
                    fullScreen: Bool = false) -> Bool {
            preference.isActivityCardDark(systemIsDark: systemIsDark, isDimmed: dimmed, isFullScreen: fullScreen)
        }
        XCTAssertTrue(isDark(.system, true))
        XCTAssertFalse(isDark(.system, false))
        XCTAssertFalse(isDark(.light, true))
        XCTAssertTrue(isDark(.dark, false))
        XCTAssertTrue(isDark(.light, false, dimmed: true))
        XCTAssertTrue(isDark(.light, false, fullScreen: true))
    }
}
