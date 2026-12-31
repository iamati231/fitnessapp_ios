import XCTest

/// Review UI2-03/-04/-14/-16: Rekorde, Verlauf und Uebersichten in der gewaehlten Einheit und Sprache.
final class HistoryScreenTextTests: XCTestCase {
    func testRecordsAndHistoryShowTheChosenWeightUnit() throws {
        for path in ["History/PRHistoryView.swift", "History/WorkoutHistoryView.swift"] {
            let code = try UISourceScan.code(of: path)
            XCTAssertFalse(code.contains(" kg\""), path)
            XCTAssertFalse(code.contains(" kg ×"), path)
            XCTAssertFalse(code.contains(" kg ("), path)
            XCTAssertTrue(code.contains("WeightUnit(rawSetting: weightUnitRaw)"), path)
        }
    }

    func testNoGermanOnlyTextsInRecordsHistoryAndWeightCharts() throws {
        let records = try UISourceScan.code(of: "History/PRHistoryView.swift")
        XCTAssertFalse(records.contains("\"Alle\""))
        XCTAssertFalse(records.contains(" Runden"))
        XCTAssertFalse(try UISourceScan.code(of: "History/WorkoutHistoryView.swift").contains("\"d. MMM\""))
        XCTAssertFalse(try UISourceScan.code(of: "Progress/MuscleVolumeProgressView.swift").contains(" sets\""))
        for path in ["ProgressOverviewView.swift", "DashboardView.swift"] {
            XCTAssertFalse(try UISourceScan.code(of: path).contains("\"Gewicht ("), path)
        }
    }

    /// Ohne Sprachangabe wird im Tuerkischen aus "i" ein "I" ohne Punkt.
    func testTheseScreensUppercaseWithTheUserLanguage() throws {
        for path in ["DashboardView.swift", "FourWeekReviewView.swift", "MeasurementView.swift",
                     "ProgressOverviewView.swift", "Theme.swift", "Components/TrainingCalendarCard.swift",
                     "History/PRHistoryView.swift", "History/WorkoutHistoryView.swift",
                     "Progress/CardioProgressView.swift", "Progress/MuscleGroupDetailView.swift",
                     "Progress/MuscleVolumeProgressView.swift", "Progress/StrengthProgressView.swift"] {
            XCTAssertFalse(try UISourceScan.code(of: path).contains(".uppercased()"), path)
        }
    }

    /// Ein Training heisst nicht "1 Trainings".
    func testTheHistoryCountHasASingularAndNoDoubledTurkishLast() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        func value(_ key: String, _ language: String) throws -> String {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], key)
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], key)
            let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
            return try XCTUnwrap(unit?["value"] as? String, "\(key)/\(language)")
        }
        for key in ["dashboard.history.countOnly", "dashboard.history.countWithLast"] {
            for language in ["de", "en"] {
                XCTAssertNotEqual(try value("\(key).one", language), try value("\(key).other", language), key)
            }
        }
        XCTAssertFalse(try value("dashboard.history.countWithLast.other", "tr").contains(" son "))
    }
}
