#if canImport(SwiftData)
import XCTest
@testable import DeltiqData
import DeltiqCore

/// DEL-209: Whitelist-Settings-Portabilität. Nutzt eine isolierte
/// UserDefaults-Suite, damit Tests den echten App-State nicht anfassen.
final class SettingsPortabilityTests: XCTestCase {

    private var defaults: UserDefaults!

    /// DEL-232: Suite-Name PRO TESTMETHODE, nicht pro Klasse.
    ///
    /// Vorher war das eine Konstante, alle vier Tests teilten also dieselbe
    /// Suite — und `setUp` wie `tearDown` loeschten jeweils die KOMPLETTE
    /// Domain. UserDefaults-Suites sind aber plist-Dateien auf der Platte und
    /// damit prozessuebergreifend geteilt, waehrend `swift test --parallel`
    /// die Tests in getrennten Prozessen NEBENEINANDER ausfuehrt. Das
    /// tearDown des einen Tests hat dem anderen mitten im Lauf die Keys
    /// weggewischt.
    ///
    /// Symptom war ein Test, der je nach Timing durchlief oder nicht:
    /// `collect` fand statt vier gesetzten Keys nur noch einen. Genau die Art
    /// Flake, die man als "Test ist kaputt" abtut und die dann echte
    /// Regressionen verdeckt.
    private var suiteName = ""

    override func setUpWithError() throws {
        // `name` ist auf Apple-Plattformen "-[SettingsPortabilityTests testFoo]"
        // und auf swift-corelibs "SettingsPortabilityTests.testFoo" — enthaelt
        // also in beiden Faellen Klasse UND Methode und ist damit eindeutig.
        // Klammern und Leerzeichen muessen raus, weil der Suite-Name als
        // Dateiname landet; die Ersetzungen sind No-ops, wenn das Muster fehlt.
        let methodID = name
            .replacingOccurrences(of: "-[", with: "")
            .replacingOccurrences(of: "]", with: "")
            .replacingOccurrences(of: " ", with: ".")
        suiteName = "DeltiqTests.\(methodID)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
    }

    func testRoundtripPreservesAllKinds() {
        defaults.set("lbs", forKey: "weight_unit")
        defaults.set(true, forKey: "pref_water_reminder")
        defaults.set(2, forKey: "pref_water_reminder_hours")
        defaults.set(false, forKey: "pref_timer_sound")

        let collected = SettingsPortability.collect(from: defaults)

        let target = UserDefaults(suiteName: suiteName + ".target")!
        target.removePersistentDomain(forName: suiteName + ".target")
        defer { target.removePersistentDomain(forName: suiteName + ".target") }

        let result = SettingsPortability.apply(collected, to: target)
        XCTAssertEqual(result.applied, 4)
        XCTAssertEqual(result.skipped, 0)
        XCTAssertEqual(target.string(forKey: "weight_unit"), "lbs")
        XCTAssertTrue(target.bool(forKey: "pref_water_reminder"))
        XCTAssertEqual(target.integer(forKey: "pref_water_reminder_hours"), 2)
        XCTAssertFalse(target.bool(forKey: "pref_timer_sound"))
    }

    func testUntouchedKeysAreNotCollected() {
        // Nichts gesetzt → leere Sammlung; der Import lässt Ziel-Defaults
        // unangetastet statt sie mit Pseudo-Werten zu überschreiben.
        XCTAssertTrue(SettingsPortability.collect(from: defaults).isEmpty)
    }

    func testUnknownKeysAreRejected() {
        // Sicherheits-Invariante: ein manipuliertes ZIP darf keine
        // beliebigen UserDefaults schreiben.
        //
        // DEL-230: Der frühere `XCTAssertNil(...forKey: "AppleLanguages")`
        // konnte NIE halten. `AppleLanguages` ist ein System-Key: UserDefaults
        // loest ihn ueber die globale Domain auf und liefert immer die
        // Sprachliste des Geraets zurueck — voellig unabhaengig davon, ob die
        // App je etwas geschrieben hat. Der Test behauptete also eine
        // Sicherheitsluecke, wo keine war. Die Invariante selbst hielt: der
        // Key wurde korrekt als `skipped` gezaehlt.
        //
        // Richtige Pruefung fuer einen System-Key ist deshalb nicht "ist nil",
        // sondern "wurde nicht auf unseren Wert gesetzt".
        let languagesBefore = defaults.array(forKey: "AppleLanguages") as? [String]

        let result = SettingsPortability.apply([
            ("isResetting", "true"),                 // internes Crash-Gate
            ("AppleLanguages", "hacked"),            // System-Key
            ("weight_unit", "kg"),                   // legitim
        ], to: defaults)

        XCTAssertEqual(result.applied, 1)
        XCTAssertEqual(result.skipped, 2)
        // App-eigener, nicht-gewhitelisteter Key: der darf wirklich nil bleiben.
        XCTAssertNil(defaults.object(forKey: "isResetting"))
        // System-Key: unveraendert, insbesondere nicht auf "hacked".
        XCTAssertNotEqual(defaults.string(forKey: "AppleLanguages"), "hacked")
        XCTAssertEqual(defaults.array(forKey: "AppleLanguages") as? [String], languagesBefore)
        XCTAssertEqual(defaults.string(forKey: "weight_unit"), "kg")
    }

    /// Review TR3-02: die Liste geloeschter Health-Importe reist mit und wird beim Einspielen vereinigt.
    func testDeletedHealthWorkoutsAreMergedOnApply() {
        DeletedHealthWorkouts.remember("after-backup", in: defaults)

        let result = SettingsPortability.apply(
            [(DeletedHealthWorkouts.defaultsKey, "in-backup-1,in-backup-2")], to: defaults)

        XCTAssertEqual(result.applied, 1)
        XCTAssertEqual(DeletedHealthWorkouts.all(in: defaults), ["after-backup", "in-backup-1", "in-backup-2"])
    }

    func testMalformedValuesAreSkipped() {
        let result = SettingsPortability.apply([
            ("pref_water_reminder", "banana"),       // kein Bool
            ("pref_water_reminder_hours", "drei"),   // kein Int
        ], to: defaults)
        XCTAssertEqual(result.applied, 0)
        XCTAssertEqual(result.skipped, 2)
    }

    /// Review DA-13: das Stangengewicht der Plaettchen-Rechnung wandert mit.
    func testBarWeightTravelsAndRejectsAbsurdValues() {
        defaults.set(15.5, forKey: "pref_bar_weight_kg")
        XCTAssertEqual(SettingsPortability.collect(from: defaults).map { $0.value }, ["15.5"])

        let result = SettingsPortability.apply([("pref_bar_weight_kg", "1e30")], to: defaults)

        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(defaults.double(forKey: "pref_bar_weight_kg"), 15.5)
    }

    /// Review DA-03: ein riesiger Vorlauf liesse die Zeit-Workouts nie starten.
    func testPrerollSecondsAreLimited() {
        _ = SettingsPortability.apply([("pref_preroll_seconds", "100000")], to: defaults)
        XCTAssertEqual(defaults.integer(forKey: "pref_preroll_seconds"), 60)

        _ = SettingsPortability.apply([("pref_preroll_seconds", "-5")], to: defaults)
        XCTAssertEqual(defaults.integer(forKey: "pref_preroll_seconds"), 0)
    }

    /// Die Erinnerungs-Planung (Core: `ReminderPreferences`) liest dieselben
    /// fuenf Keys, die der Export/Import mitnimmt. Driften die Listen
    /// auseinander, plant ein Import andere Werte, als die settings.csv
    /// mitbringt - oder liest Schalter, die gar nicht portabel sind.
    func testReminderPreferenceKeysAreAllPortable() {
        let portable = Set(SettingsPortability.whitelist.map { $0.key })
        let reminderKeys = [
            ReminderPreferences.waterEnabledKey,
            ReminderPreferences.waterIntervalHoursKey,
            ReminderPreferences.measurementEnabledKey,
            ReminderPreferences.measurementWeekdayKey,
            ReminderPreferences.measurementHourKey,
        ]
        for key in reminderKeys {
            XCTAssertTrue(portable.contains(key), "\(key) fehlt in SettingsPortability.whitelist")
        }
    }

    /// Die Schalter fuer das Schreiben nach Apple Health (Kraft/Cardio) sind
    /// bewusst NICHT portabel: Die Berechtigung ist geraetegebunden, ein
    /// importiertes "an" auf einem Geraet ohne Freigabe waere ein
    /// inkonsistenter Zustand (wie beim Workout-Import-Schalter).
    func testHealthWritePreferenceKeysAreNotPortable() {
        let portable = Set(SettingsPortability.whitelist.map { $0.key })
        XCTAssertFalse(portable.contains(HealthWritePreferences.strengthEnabledKey))
        XCTAssertFalse(portable.contains(HealthWritePreferences.cardioEnabledKey))
    }
}
#endif
