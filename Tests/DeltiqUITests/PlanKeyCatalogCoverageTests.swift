import XCTest
import DeltiqCore
#if canImport(SwiftData)
import DeltiqData
#endif

/// Phase 5 (#312, Lokalisierung DE/EN/TR): Schluessel, die der Core als DATEN
/// traegt (`ProgramTemplate`/`DaySpec`, vom Generator erzeugte Tag-Keys), kennt
/// `LocalizationCatalogParityTests` nicht - es scannt nur `Sources/DeltiqUI`.
/// Fehlte so ein Key, zeigte die UI den ROHEN Key ("plan.day.fullBody1x") statt
/// eines Namens: betraf jeden 1-Tages-Plan und das 7-Tage-Template (Vorschau UND
/// bereits gespeicherte Plaene, weil `localizationKey` mitpersistiert wird).
///
/// Katalog per `#filePath` gelesen (nicht ueber `Bundle`), aus demselben Grund wie
/// in `LocalizationCatalogParityTests`: `swift test` kompiliert den Katalog nicht.
final class PlanKeyCatalogCoverageTests: XCTestCase {

    private static let languages = ["de", "en", "tr"]

    private func catalog() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(root["strings"] as? [String: Any])
    }

    /// Zerlegt `key1[·key2[&key3]][#rest]` (siehe `resolveDayLocalizationKey`) in
    /// die einzelnen Katalog-Keys; `#rest` ist ein roher Suffix und kein Key.
    private func catalogKeys(of raw: String) -> [String] {
        raw.prefix { $0 != "#" }.split(separator: "·").flatMap { $0.split(separator: "&") }.map(String.init)
    }

    private func problems(of raw: String, in strings: [String: Any]) -> [String] {
        catalogKeys(of: raw).flatMap { key -> [String] in
            guard let entry = strings[key] as? [String: Any] else { return ["'\(key)' fehlt im Katalog"] }
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            return Self.languages.compactMap { language in
                let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return ((unit?["value"] as? String) ?? "").isEmpty ? "'\(key)' ohne \(language)-Wert" : nil
            }
        }
    }

    func testEveryShippedTemplateCarriesCompleteResolvableKeys() throws {
        let strings = try catalog()
        var failures = Set<String>()
        for template in ProgramTemplates.all {
            let templateKeys: [(label: String, key: String?)] = [
                ("localizationKey", template.localizationKey), ("taglineKey", template.taglineKey),
                ("descriptionKey", template.descriptionKey), ("focusKey", template.focusKey),
            ]
            for (label, key) in templateKeys {
                guard let key, !key.isEmpty else { failures.insert("\(template.id): \(label) fehlt"); continue }
                problems(of: key, in: strings).forEach { failures.insert("\(template.id).\(label): \($0)") }
            }
            for day in template.days + (template.equipmentVariants ?? []).flatMap(\.days) {
                guard let key = day.localizationKey, !key.isEmpty else {
                    failures.insert("\(template.id): Tag '\(day.name)' ohne localizationKey"); continue
                }
                problems(of: key, in: strings).forEach { failures.insert("\(template.id)/\(day.name): \($0)") }
            }
        }
        XCTAssertTrue(failures.isEmpty, "Katalog-Luecken in Plan-Templates (UI zeigt den rohen Key):\n" + failures.sorted().joined(separator: "\n"))
    }

    /// Jeder vom Generator vergebene Tages-Key (Trainingsart-/Muskel-/Zonen-Teile,
    /// "Ganzkoerper N"-Suffix, Buchstaben-Disambiguierung) muss aufloesbar sein.
    func testEveryGeneratedDayKeyResolvesInGermanEnglishAndTurkish() throws {
        let strings = try catalog()
        let equipmentSets: [Set<Equipment>] = [
            [.barbell, .dumbbell, .machine, .cable, .bodyweight],
            [.dumbbell, .kettlebell, .bodyweight],
            [.band, .bodyweight],
            [.bodyweight],
        ]
        var failures = Set<String>()
        var checkedDays = 0
        for goal in TrainingGoal.allCases {
            let modalities: [EnduranceModality?] = goal == .endurance || goal == .hybrid ? [.running, .cycling, .both] : [nil]
            for modality in modalities {
                for days in 1...7 {
                    for level in DifficultyLevel.allCases {
                        for preferences in equipmentSets {
                            let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
                                goal: goal, enduranceModality: modality, totalDaysPerWeek: days,
                                sessionDurationMinutes: 45, experience: level, equipmentPreferences: preferences
                            )
                            let input = PlanGeneratorInput(
                                selections: selections, equipmentPreferences: preferences,
                                usesFixedWeekdays: false, trainingGoal: goal
                            )
                            for day in PlanGenerator.generate(from: input).days {
                                checkedDays += 1
                                guard let key = day.spec.localizationKey, !key.isEmpty else {
                                    failures.insert("Tag '\(day.spec.name)' ohne localizationKey (\(goal), \(days) Tage)"); continue
                                }
                                problems(of: key, in: strings).forEach { failures.insert("'\(key)': \($0)") }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(checkedDays, 1000, "Die Matrix muss tatsaechlich Tage erzeugen")
        XCTAssertTrue(failures.isEmpty, "Generierte Tag-Keys ohne Katalog-Eintrag:\n" + failures.sorted().joined(separator: "\n"))
    }

    #if canImport(SwiftData)
    /// Die Plan-Namen der "Plan bauen"-Huelle und des Leer-Plans stehen als Keys auf dem
    /// persistierten `TrainingPlan` (nicht im Core-Template-Katalog) — ohne Eintrag zeigte
    /// die Plan-Liste den rohen Key bzw. EN/TR dauerhaft den deutschen Namen.
    func testPersistedPlanNameKeysResolveInGermanEnglishAndTurkish() throws {
        let strings = try catalog()
        for key in [TrainingPlan.generatedPlanLocalizationKey, TrainingPlan.blankPlanLocalizationKey] {
            XCTAssertEqual(problems(of: key, in: strings), [], "'\(key)' muss in de/en/tr vorhanden sein")
        }
    }
    #endif
}
