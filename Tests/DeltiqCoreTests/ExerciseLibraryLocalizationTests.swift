import XCTest
@testable import DeltiqCore

/// DEL-111 / DEL-113: Smoke-Tests fuer die Localization-Key-Annotation der
/// Library-Lifts.
///
/// Historie:
///   - DEL-111 hat die i18n-Infrastruktur etabliert (`localizationKey` auf
///     `ExerciseTemplateSpec`) und 13 kanonische Lifts annotiert. Der Rest
///     der Library war absichtlich `nil` (Catalog-Drift-Guard).
///   - DEL-113 erweitert das auf alle ~119 Library-Eintraege. Damit kippt
///     der ehemalige "nil ist OK"-Test in sein Gegenteil: **kein** Library-
///     Eintrag darf jetzt mehr `nil` haben.
final class ExerciseLibraryLocalizationTests: XCTestCase {

    /// Smoke-Test fuer die kanonischen 5 Compounds + Klassiker. Wenn jemand
    /// den deutschen `name` umbenennt, ohne den localizationKey mitzudenken,
    /// faengt dieser Test das.
    func testCanonicalLiftsCarryLocalizationKey() {
        let expectations: [(germanName: String, expectedKey: String)] = [
            ("Back Squat",                 "exercise.name.squat"),
            ("Bench Press",                "exercise.name.benchpress"),
            ("Conventional Deadlift", "exercise.name.deadlift"),
            ("Standing Overhead Press",    "exercise.name.overheadpress"),
            ("Barbell Bent-Over Row",      "exercise.name.barbellrow"),
            ("Chin-Up",                    "exercise.name.pullup"),
            ("Cable Pulldown",              "exercise.name.cablePulldown"),
            ("Dumbbell Curl",              "exercise.name.bicepcurl"),
            ("Leg Press",                  "exercise.name.legpress"),
            ("Plank",                      "exercise.name.plank"),
            ("Outdoor Run",                "exercise.name.run"),
        ]

        for (germanName, expectedKey) in expectations {
            guard let entry = ExerciseLibraryData.all.first(where: { $0.name == germanName }) else {
                XCTFail("Library-Eintrag '\(germanName)' fehlt — Rename?")
                continue
            }
            XCTAssertEqual(entry.localizationKey, expectedKey,
                           "'\(germanName)' sollte localizationKey '\(expectedKey)' tragen, ist aber '\(entry.localizationKey ?? "nil")'")
        }
    }

    /// DEL-113: Stichprobe der neu annotierten Lifts. Falls hier was bricht,
    /// hat jemand entweder den deutschen Namen umbenannt oder den Catalog-
    /// Key umgeschmissen.
    func testDEL113NewlyAnnotatedLiftsCarryLocalizationKey() {
        let samples: [(germanName: String, expectedKey: String)] = [
            ("Incline Bench Press",                 "exercise.name.inclineBenchPress"),
            ("Hammer Curl",                         "exercise.name.hammerCurl"),
            ("Dumbbell Bulgarian Split Squat",      "exercise.name.bulgarianSplitSquatDB"),
            ("Goblet Squat",                        "exercise.name.gobletSquat"),
            ("Push-Up",                             "exercise.name.pushup"),
            ("Burpees",                             "exercise.name.burpee"),
            ("Reverse Cable Fly",                   "exercise.name.reverseCableFly"),
            ("Kettlebell Swing",                    "exercise.name.kettlebellSwing"),
            ("Romanian Deadlift",                   "exercise.name.romanianDeadlift"),
        ]

        for (germanName, expectedKey) in samples {
            guard let entry = ExerciseLibraryData.all.first(where: { $0.name == germanName }) else {
                XCTFail("Library-Eintrag '\(germanName)' fehlt")
                continue
            }
            XCTAssertEqual(entry.localizationKey, expectedKey,
                           "'\(germanName)' sollte localizationKey '\(expectedKey)' tragen, ist aber '\(entry.localizationKey ?? "nil")'")
        }
    }

    /// DEL-113 Catalog-Drift-Guard: **jeder** Library-Eintrag traegt jetzt
    /// einen Key. Wer einen neuen Lift hinzufuegt, ohne den Key zu setzen,
    /// faellt hier auf die Nase — und wird gezwungen, die xcstrings
    /// nachzuziehen.
    func testEveryLibraryEntryHasLocalizationKey() {
        let missing = ExerciseLibraryData.all
            .filter { $0.localizationKey == nil || $0.localizationKey?.isEmpty == true }
            .map(\.name)
        XCTAssertTrue(missing.isEmpty,
                      "DEL-113-Invariante verletzt — die folgenden Library-Eintraege haben keinen localizationKey: \(missing)")
    }

    /// DEL-113: Catalog-Keys folgen dem Namespace `exercise.name.*`. Wer aus
    /// Versehen ein `exercises.name.*` (Plural) tippt, soll hier kassieren.
    func testAllLocalizationKeysUseCanonicalNamespace() {
        for entry in ExerciseLibraryData.all {
            guard let key = entry.localizationKey else { continue }
            XCTAssertTrue(key.hasPrefix("exercise.name."),
                          "'\(entry.name)' hat einen Key ausserhalb des `exercise.name.*` Namespaces: '\(key)'")
        }
    }

    /// Zwei Uebungen mit demselben deutschen Namen sind im Picker nicht zu
    /// unterscheiden (so geschehen mit "Hampelmann": Star Jump und Jumping Jack).
    func testNoTwoLibraryEntriesShareAGermanName() throws {
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])

        var keysByGermanName: [String: [String]] = [:]
        for key in ExerciseLibraryData.all.compactMap(\.localizationKey) {
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            let unit = (localizations?["de"] as? [String: Any])?["stringUnit"] as? [String: Any]
            let name = try XCTUnwrap(unit?["value"] as? String, "\(key) hat keinen deutschen Namen")
            keysByGermanName[name.lowercased(), default: []].append(key)
        }

        let duplicates = keysByGermanName.filter { $0.value.count > 1 }
        XCTAssertTrue(duplicates.isEmpty, "Doppelte deutsche Uebungsnamen: \(duplicates)")
    }

    /// GIF_OVERRIDES_TASK: die 18 per GIF-Tiefensuche neu aufgenommenen
    /// Uebungen muessen denselben Vertrag erfuellen wie jeder andere
    /// Library-Eintrag — eigener Key, keine Kollision mit einem
    /// bestehenden Key. Lokalisierte DE/EN/TR-Werte selbst werden im
    /// Build-Skript (`load_en_names` gegen `Localizable.xcstrings`)
    /// geprueft; hier geht es um die Swift-Seite der Zuordnung.
    func testNewlyAddedExercisesCarryDistinctLocalizationKeys() {
        let expectations: [(germanName: String, expectedKey: String)] = [
            ("Dumbbell Arnold Press", "exercise.name.dumbbellArnoldPress"),
            ("Kettlebell Arnold Press", "exercise.name.kettlebellArnoldPress"),
            ("Dumbbell Rear Lunge", "exercise.name.dumbbellReverseLunge"),
            ("Barbell Rear Lunge", "exercise.name.barbellReverseLunge"),
            ("Barbell Lateral Lunge", "exercise.name.barbellLateralLunge"),
            ("Kettlebell Windmill", "exercise.name.kettlebellWindmill"),
            ("Kettlebell Pistol Squat", "exercise.name.kettlebellPistolSquat"),
            ("Kettlebell Bent Press", "exercise.name.kettlebellBentPress"),
            ("Power Clean", "exercise.name.powerClean"),
            ("Barbell Low Bar Squat", "exercise.name.lowBarBackSquat"),
            ("Barbell Hack Squat", "exercise.name.barbellHackSquat"),
            ("Smith Hack Squat", "exercise.name.smithHackSquat"),
            ("Reverse Crunch", "exercise.name.reverseCrunch"),
            ("Cable Reverse Crunch", "exercise.name.cableReverseCrunch"),
            ("Barbell Wrist Curl", "exercise.name.barbellWristCurl"),
            ("Cable Wrist Curl", "exercise.name.cableWristCurl"),
            ("Band Pull-Through", "exercise.name.bandPullThrough"),
            ("Dumbbell Burpee", "exercise.name.dumbbellBurpee"),
        ]

        for (germanName, expectedKey) in expectations {
            guard let entry = ExerciseLibraryData.all.first(where: { $0.name == germanName }) else {
                XCTFail("Neue Uebung '\(germanName)' fehlt in ExerciseLibraryData — wurde sie umbenannt oder versehentlich entfernt?")
                continue
            }
            XCTAssertEqual(entry.localizationKey, expectedKey,
                           "'\(germanName)' sollte localizationKey '\(expectedKey)' tragen, ist aber '\(entry.localizationKey ?? "nil")'")
        }

        let keys = expectations.map(\.expectedKey)
        XCTAssertEqual(Set(keys).count, keys.count, "Die neuen localizationKeys duerfen sich nicht untereinander doppeln")

        let otherKeys = Set(ExerciseLibraryData.all
            .filter { entry in !expectations.contains { $0.germanName == entry.name } }
            .compactMap(\.localizationKey))
        let collisions = keys.filter(otherKeys.contains)
        XCTAssertTrue(collisions.isEmpty, "Neue localizationKeys kollidieren mit bestehenden Eintraegen: \(collisions)")
    }

    /// GIF_OVERRIDES_TASK_2: 15 Praezisions-Varianten fuer per `FORCE_NO_GIF`
    /// ausgeschlossene Eintraege + 3 eigene Tiefensuche-Treffer (Abschnitt 3).
    /// Wie bei den Runde-2-Uebungen gilt: DE/EN/TR-Textwerte selbst werden im
    /// Build-Skript gegen `Localizable.xcstrings` geprueft (TR == EN fuer
    /// alle 18 Keys, verifiziert); hier nur die Swift-seitige Verdrahtung.
    func testRound3ExercisesCarryDistinctLocalizationKeys() {
        let expectations: [(germanName: String, expectedKey: String)] = [
            ("Lying Leg-Hip Raise", "exercise.name.lyingLegHipRaise"),
            ("Machine Inner Chest Press", "exercise.name.machineInnerChestPress"),
            ("Cable Seated Crunch", "exercise.name.cableSeatedCrunch"),
            ("Cable Cross-Over Variation", "exercise.name.cableCrossOverVariation"),
            ("Kettlebell Seated Press", "exercise.name.kettlebellSeatedPress"),
            ("Kettlebell Double Push Press", "exercise.name.kettlebellDoublePushPress"),
            ("Kettlebell Thruster", "exercise.name.kettlebellThruster"),
            ("Cable Bar Lateral Pulldown", "exercise.name.cableBarLateralPulldown"),
            ("Kettlebell Plyo Push-Up", "exercise.name.kettlebellPlyoPushUp"),
            ("Cable Supine Reverse Fly", "exercise.name.cableSupineReverseFly"),
            ("Smith Shoulder Press", "exercise.name.smithShoulderPress"),
            ("Dumbbell Seated Triceps Extension", "exercise.name.dumbbellSeatedTricepsExtension"),
            ("Kettlebell Turkish Get-Up (Squat Style)", "exercise.name.kettlebellTurkishGetUpSquatStyle"),
            ("Dumbbell Seated Calf Raise", "exercise.name.dumbbellSeatedCalfRaise"),
            ("Kettlebell Alternating Renegade Row", "exercise.name.kettlebellRenegadeRow"),
            ("Band Close-Grip Pulldown", "exercise.name.bandCloseGripPulldown"),
        ]

        for (germanName, expectedKey) in expectations {
            guard let entry = ExerciseLibraryData.all.first(where: { $0.name == germanName }) else {
                XCTFail("Neue Uebung '\(germanName)' fehlt in ExerciseLibraryData — wurde sie umbenannt oder versehentlich entfernt?")
                continue
            }
            XCTAssertEqual(entry.localizationKey, expectedKey,
                           "'\(germanName)' sollte localizationKey '\(expectedKey)' tragen, ist aber '\(entry.localizationKey ?? "nil")'")
        }

        let keys = expectations.map(\.expectedKey)
        XCTAssertEqual(Set(keys).count, keys.count, "Die neuen localizationKeys duerfen sich nicht untereinander doppeln")

        let otherKeys = Set(ExerciseLibraryData.all
            .filter { entry in !expectations.contains { $0.germanName == entry.name } }
            .compactMap(\.localizationKey))
        let collisions = keys.filter(otherKeys.contains)
        XCTAssertTrue(collisions.isEmpty, "Neue localizationKeys kollidieren mit bestehenden Eintraegen: \(collisions)")
    }

    /// Gegenprobe zu `testSystemCompoundsAreBarbellLiftsOnly` (siehe
    /// ExerciseLibraryDataTests): keine der Runde-3-Uebungen nutzt Barbell,
    /// also darf keine davon `isSystemCompound` tragen — das Flag ist
    /// exklusiv fuer die kanonischen 5 Langhantel-Lifts reserviert, auch
    /// wenn das Quell-JSON ein generisches "compound"-Flag mitliefert.
    func testRound3ExercisesDoNotClaimSystemCompoundFlag() {
        let names = [
            "Machine Inner Chest Press",
            "Kettlebell Seated Press", "Kettlebell Double Push Press",
            "Kettlebell Thruster", "Cable Bar Lateral Pulldown",
            "Kettlebell Plyo Push-Up", "Smith Shoulder Press",
            "Kettlebell Turkish Get-Up (Squat Style)",
        ]
        for name in names {
            guard let entry = ExerciseLibraryData.all.first(where: { $0.name == name }) else {
                XCTFail("Neue Uebung '\(name)' fehlt in ExerciseLibraryData")
                continue
            }
            XCTAssertFalse(entry.isSystemCompound, "'\(name)' ist kein Barbell-Lift und darf isSystemCompound nicht setzen")
        }
    }

    /// GIF_TIEFENSUCHE: "Einbeinige Split-Kniebeuge (KH)" (Runde 3) war ein
    /// echtes Duplikat von "Dumbbell Bulgarian Split Squat" — dieselbe
    /// Bewegung (hinterer Fuss auf Bank), per Bild-Sichtung bestaetigt.
    /// Die Neuanlage wurde geloescht, das Original bekommt den Override
    /// zurueck. Haerteste Garantie, dass die Dublette nicht wieder
    /// auftaucht: der Name darf in der Library schlicht nicht mehr existieren.
    func testDuplicateSingleLegSplitSquatWasRemoved() {
        XCTAssertNil(
            ExerciseLibraryData.all.first(where: { $0.name == "Einbeinige Split-Kniebeuge (KH)" }),
            "Dubletten-Uebung haette in Runde 4 entfernt werden muessen"
        )
        XCTAssertNotNil(
            ExerciseLibraryData.all.first(where: { $0.name == "Dumbbell Bulgarian Split Squat" }),
            "Original 'Bulgarische Kniebeuge (KH)' darf durch die Dubletten-Bereinigung nicht verschwinden"
        )
    }

    /// GIF_TIEFENSUCHE.md, Abschnitt "Neue Alternativen": 10 weitere
    /// Praezisions-Uebungen aus der Volltext-Tiefensuche. DE/EN/TR-Werte
    /// (TR == EN) werden wie bei Runde 3 im Build-Skript gegen
    /// Localizable.xcstrings geprueft; hier nur die Swift-Verdrahtung.
    func testRound4ExercisesCarryDistinctLocalizationKeys() {
        let expectations: [(germanName: String, expectedKey: String)] = [
            ("Lying Leg Raise Flat Bench", "exercise.name.lyingLegRaiseFlatBench"),
            ("March Sit (Wall)", "exercise.name.marchSitWall"),
            ("Walking on Incline Treadmill", "exercise.name.walkingInclineTreadmill"),
            ("Barbell Standing Close Grip Military Press", "exercise.name.barbellStandingCloseGripMilitaryPress"),
            ("Kettlebell One Arm Push Press", "exercise.name.kettlebellOneArmPushPress"),
            ("Kettlebell Two Arm Military Press", "exercise.name.kettlebellTwoArmMilitaryPress"),
            ("Barbell One Arm Floor Press", "exercise.name.barbellOneArmFloorPress"),
            ("Kettlebell One Arm Clean and Jerk", "exercise.name.kettlebellOneArmCleanAndJerk"),
        ]

        for (germanName, expectedKey) in expectations {
            guard let entry = ExerciseLibraryData.all.first(where: { $0.name == germanName }) else {
                XCTFail("Neue Uebung '\(germanName)' fehlt in ExerciseLibraryData — wurde sie umbenannt oder versehentlich entfernt?")
                continue
            }
            XCTAssertEqual(entry.localizationKey, expectedKey,
                           "'\(germanName)' sollte localizationKey '\(expectedKey)' tragen, ist aber '\(entry.localizationKey ?? "nil")'")
        }

        let keys = expectations.map(\.expectedKey)
        XCTAssertEqual(Set(keys).count, keys.count, "Die neuen localizationKeys duerfen sich nicht untereinander doppeln")

        let otherKeys = Set(ExerciseLibraryData.all
            .filter { entry in !expectations.contains { $0.germanName == entry.name } }
            .compactMap(\.localizationKey))
        let collisions = keys.filter(otherKeys.contains)
        XCTAssertTrue(collisions.isEmpty, "Neue localizationKeys kollidieren mit bestehenden Eintraegen: \(collisions)")
    }

    /// Gegenprobe wie bei Runde 3: drei der neuen Uebungen nutzen zwar
    /// Barbell, sind aber nicht Teil der kanonischen Big Five und duerfen
    /// daher `isSystemCompound` nicht tragen.
    func testRound4BarbellExercisesDoNotClaimSystemCompoundFlag() {
        let names = [
            "Barbell Standing Close Grip Military Press",
            "Barbell One Arm Floor Press",
        ]
        for name in names {
            guard let entry = ExerciseLibraryData.all.first(where: { $0.name == name }) else {
                XCTFail("Neue Uebung '\(name)' fehlt in ExerciseLibraryData")
                continue
            }
            XCTAssertEqual(entry.equipment, .barbell, "'\(name)' sollte Barbell-Equipment nutzen")
            XCTAssertFalse(entry.isSystemCompound, "'\(name)' ist nicht Teil der kanonischen Big Five und darf isSystemCompound nicht setzen")
        }
    }

    /// GIF_ROUND_5_TASK: "Assistierte Brust-Dips (kniend)" und
    /// "Schulterdrücken stehend (LH, breiter Griff)" (Runde 4) wurden
    /// entfernt, weil ihre GIFs jetzt direkt den Originalen "Dip
    /// (assistiert)" bzw. "Standing Overhead Press" zugeordnet sind —
    /// echte Duplikate. Haerteste Garantie: die Namen duerfen in der
    /// Library nicht mehr existieren.
    func testRound5DuplicateExercisesWereRemoved() {
        for name in ["Assistierte Brust-Dips (kniend)", "Schulterdrücken stehend (LH, breiter Griff)"] {
            XCTAssertNil(
                ExerciseLibraryData.all.first(where: { $0.name == name }),
                "Dubletten-Uebung '\(name)' haette in Runde 5 entfernt werden muessen"
            )
        }
    }

    /// Das Override in Runde 5 darf das `isSystemCompound`-Flag des
    /// kanonischen Big-Five-Lifts nicht veraendern — nur die GIF-Zuordnung
    /// (in exercise_gif_overrides.json) kommt hinzu, die Spec bleibt gleich.
    func testSchulterdrueckenStehendStaysSystemCompoundAfterRound5Override() {
        guard let entry = ExerciseLibraryData.all.first(where: { $0.name == "Standing Overhead Press" }) else {
            XCTFail("'Schulterdrücken (stehend)' fehlt in ExerciseLibraryData")
            return
        }
        XCTAssertTrue(entry.isSystemCompound, "'Schulterdrücken (stehend)' ist einer der kanonischen Big Five und muss isSystemCompound behalten")
        XCTAssertEqual(entry.equipment, .barbell)
    }
}
