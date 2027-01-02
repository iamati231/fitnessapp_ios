import XCTest
@testable import DeltiqCore

final class ExerciseMediaProviderTests: XCTestCase {

    // MARK: Namensnormalisierung

    func testNormalizesCaseAndTrimsWhitespace() {
        XCTAssertEqual(ExerciseMediaProvider.normalizedKey(for: "  Back Squat  "), "back squat")
        XCTAssertEqual(
            ExerciseMediaProvider.normalizedKey(for: "Bench Press"),
            ExerciseMediaProvider.normalizedKey(for: "BENCH PRESS")
        )
    }

    func testNormalizesUmlautsAndSharpS() {
        // 1:1-Port-Anforderung an .scripts/build_exercise_gif_map.py:normalize() —
        // dieselben Transformationsregeln, damit generierte Keys und
        // Laufzeit-Lookup zusammenpassen.
        XCTAssertEqual(ExerciseMediaProvider.normalizedKey(for: "Reißen (Snatch)"), "reissen snatch")
        XCTAssertEqual(ExerciseMediaProvider.normalizedKey(for: "Schrägbank Öl für Ärmel"), "schragbank ol fur armel")
    }

    func testCollapsesPunctuationAndMultipleSpaces() {
        XCTAssertEqual(ExerciseMediaProvider.normalizedKey(for: "Chin-Up"), "chin up")
        XCTAssertEqual(ExerciseMediaProvider.normalizedKey(for: "  Cable   Pushdown -- (Rope) "), "cable pushdown rope")
    }

    /// Klammern werden nur als Satzzeichen entfernt, ihr INHALT bleibt
    /// erhalten. "Cable Pushdown (Bar)" und "Cable Pushdown (Rope)" sind zwei
    /// verschiedene Uebungen in `ExerciseLibraryData` — wuerden sie auf
    /// denselben Key kollabieren, bekaeme eine der beiden am Ende das GIF der
    /// anderen untergeschoben.
    func testKeepsParentheticalQualifiersDistinct() {
        let bar = ExerciseMediaProvider.normalizedKey(for: "Cable Pushdown (Bar)")
        let rope = ExerciseMediaProvider.normalizedKey(for: "Cable Pushdown (Rope)")
        XCTAssertEqual(bar, "cable pushdown bar")
        XCTAssertEqual(rope, "cable pushdown rope")
        XCTAssertNotEqual(bar, rope)
    }

    /// Fruehere deutsche Katalognamen landen auf dem Key ihres englischen Nachfolgers - GIF-Overrides und Mapping
    /// (englisch verschluesselt) finden sie weiter.
    func testLegacyGermanNamesShareTheKeyOfTheirEnglishSuccessor() {
        XCTAssertEqual(ExerciseMediaProvider.normalizedKey(for: "Bankdrücken"), ExerciseMediaProvider.normalizedKey(for: "Bench Press"))
        XCTAssertEqual(ExerciseMediaProvider.normalizedKey(for: "Kniebeuge"), ExerciseMediaProvider.normalizedKey(for: "Back Squat"))
    }

    /// Haerteste Garantie gegen ein falsches GIF: alle 186 echten
    /// Bibliotheks-Namen muessen nach der Normalisierung weiterhin
    /// eindeutige Keys ergeben. Eine Kollision hier wuerde bedeuten, dass
    /// eine Uebung nach dem naechsten Skript-Lauf stillschweigend das GIF
    /// einer anderen erbt.
    func testRealLibraryNamesStayUniqueAfterNormalization() {
        let keys = ExerciseLibraryData.all.map { ExerciseMediaProvider.normalizedKey(for: $0.name) }
        let unique = Set(keys)
        if keys.count != unique.count {
            let counts = Dictionary(grouping: keys, by: { $0 }).mapValues { $0.count }
            let collisions = counts.filter { $0.value > 1 }.keys.sorted()
            XCTFail("Normalisierungs-Kollisionen in der echten Bibliothek: \(collisions)")
        }
    }

    // MARK: Matching-Reihenfolge + Override-Prioritaet

    func testOverrideWinsOverResolvedMap() {
        let gif = ExerciseMediaProvider.gifFileName(
            forExerciseName: "Bench Press",
            overrides: ["bench press": "override.gif"],
            resolved: ["bench press": "resolved.gif"]
        )
        XCTAssertEqual(gif, "override.gif")
    }

    func testFallsBackToResolvedMapWhenNoOverridePresent() {
        let gif = ExerciseMediaProvider.gifFileName(
            forExerciseName: "Bench Press",
            overrides: [:],
            resolved: ["bench press": "resolved.gif"]
        )
        XCTAssertEqual(gif, "resolved.gif")
    }

    func testOverrideForDifferentExerciseDoesNotLeakIntoAnotherLookup() {
        let gif = ExerciseMediaProvider.gifFileName(
            forExerciseName: "Back Squat",
            overrides: ["bench press": "override.gif"],
            resolved: ["back squat": "resolved.gif"]
        )
        XCTAssertEqual(gif, "resolved.gif")
    }

    // MARK: nil bei fehlendem GIF

    func testReturnsNilWhenNameInNeitherMap() {
        let gif = ExerciseMediaProvider.gifFileName(
            forExerciseName: "Komplett unbekannte Uebung",
            overrides: ["bench press": "a.gif"],
            resolved: ["back squat": "b.gif"]
        )
        XCTAssertNil(gif)
    }

    /// Custom (User-erstellte) Uebungen stehen nie in den generierten
    /// Tabellen — die Fallback-Default-Parameter (echte generierte Daten)
    /// muessen fuer einen frei erfundenen Namen ebenfalls `nil` liefern,
    /// nie raten.
    func testReturnsNilForUnknownNameAgainstRealGeneratedTables() {
        XCTAssertNil(ExerciseMediaProvider.gifFileName(forExerciseName: "Mein ganz spezieller Custom-Lift #42"))
    }

    // MARK: Konsistenz der generierten Daten

    /// Jeder Override sollte die Automatik bewusst ersetzen/korrigieren,
    /// nicht denselben Wert zufaellig duplizieren — waere ein Hinweis auf
    /// einen stehengebliebenen Override, der keinen Zweck mehr erfuellt.
    func testOverridesDoNotTriviallyDuplicateTheAutomaticMatch() {
        for (key, gif) in ExerciseGifOverrides.byNormalizedName {
            if let resolvedGif = ExerciseGifResolution.byNormalizedName[key] {
                XCTAssertNotEqual(
                    gif, resolvedGif,
                    "Override fuer \(key) dupliziert den automatischen Treffer, statt ihn zu ersetzen"
                )
            }
        }
    }

    /// GIF_OVERRIDES_TASK: konkreter End-to-End-Beleg gegen die ECHTEN
    /// generierten Tabellen (nicht nur injizierte Test-Dicts) — fuer
    /// "Back Squat" liefert die automatische Fuzzy-Suche nichts Sicheres
    /// (siehe GIF_MATCH_REPORT.md), der manuell per Tiefensuche gesetzte
    /// Override muss trotzdem durchkommen.
    func testRealOverrideFromDeepSearchResolves() {
        XCTAssertEqual(
            ExerciseMediaProvider.gifFileName(forExerciseName: "Back Squat"),
            "1436.gif"
        )
    }

    /// GIF_OVERRIDES_TASK: die neu in die Bibliothek aufgenommenen Uebungen
    /// sind nur ueber ihren direkten Override auffindbar (kein Fuzzy-Match
    /// noetig) — stellt sicher, dass Name und Override-Key tatsaechlich
    /// zusammenpassen (keine Tippfehler zwischen ExerciseLibraryData.swift
    /// und exercise_gif_overrides.json).
    func testNewlyAddedExercisesResolveViaRealOverrides() {
        let expectations: [(name: String, gifFile: String)] = [
            ("Power Clean", "0648.gif"),
            ("Reverse Crunch", "0872.gif"),
            ("Dumbbell Burpee", "1201.gif"),
        ]
        for (name, gifFile) in expectations {
            XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: name), gifFile)
        }
    }

    // MARK: GIF_OVERRIDES_TASK_2 (Runde 3)

    /// Die 15 Praezisions-Varianten (Abschnitt 2) + 3 eigene
    /// Tiefensuche-Treffer (Abschnitt 3) muessen ueber ihren Override
    /// auffindbar sein — dasselbe GIF, das vorher (zu ungenau) an die
    /// FORCE_NO_GIF-Uebung haengte, bzw. ein frisch recherchierter Treffer.
    func testRound3PrecisionVariantsResolveViaRealOverrides() {
        let expectations: [(name: String, gifFile: String)] = [
            ("Lying Leg-Hip Raise", "0865.gif"),
            ("Machine Inner Chest Press", "1301.gif"),
            ("Cable Seated Crunch", "0212.gif"),
            ("Cable Cross-Over Variation", "0155.gif"),
            ("Kettlebell Seated Press", "0546.gif"),
            ("Kettlebell Double Push Press", "0528.gif"),
            ("Kettlebell Thruster", "0550.gif"),
            ("Cable Bar Lateral Pulldown", "0150.gif"),
            ("Kettlebell Plyo Push-Up", "0545.gif"),
            ("Cable Supine Reverse Fly", "0240.gif"),
            ("Smith Shoulder Press", "0766.gif"),
            ("Dumbbell Seated Triceps Extension", "2188.gif"),
            ("Kettlebell Turkish Get-Up (Squat Style)", "0551.gif"),
            ("Dumbbell Seated Calf Raise", "1379.gif"),
            ("Kettlebell Alternating Renegade Row", "0521.gif"),
            ("Band Close-Grip Pulldown", "0974.gif"),
        ]
        for (name, gifFile) in expectations {
            XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: name), gifFile,
                           "'\(name)' sollte per Override '\(gifFile)' auflösen")
        }
    }

    /// Skull Crusher: direkter 100%-Treffer (Bewegung + Equipment identisch)
    /// aus der zweiten Volldatensatz-Suche (Abschnitt 3) — keine neue
    /// Uebung, nur ein Override auf den bestehenden Library-Eintrag.
    func testSkullCrusherResolvesViaRealOverride() {
        XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: "Skull Crusher"), "0060.gif")
    }

    /// GIF_OVERRIDES_TASK_2, Abschnitt 1: diese 16 Uebungen hatten bisher
    /// einen (zu ungenauen) Override, der jetzt bewusst entfernt und durch
    /// `FORCE_NO_GIF` blockiert wurde — die passend benannte Nachfolge-
    /// Uebung traegt das GIF stattdessen. Haerteste Garantie gegen ein
    /// stillschweigend zurueckkehrendes falsches Match: direkt gegen die
    /// echten generierten Tabellen, nicht nur gegen injizierte Test-Dicts.
    func testForceExcludedExercisesResolveToNilAgainstRealGeneratedTables() {
        let names = [
            "Kettlebell Clean to Front Squat",
            "Kettlebell Overhead Press", "Kettlebell Push Press", "Kettlebell Thruster einarmig",
            "Latzug (weit)", "Liegestütze auf Kettlebell",
            "Trizepsstrecker über Kopf (KH)", "Turkish Get-Up",
            "Wadenheben (KH)",
        ]
        for name in names {
            XCTAssertNil(ExerciseMediaProvider.gifFileName(forExerciseName: name),
                         "'\(name)' sollte nach FORCE_NO_GIF kein GIF mehr liefern")
        }
    }

    // MARK: GIF_TIEFENSUCHE (Runde 4)

    /// Bulgarische Kniebeuge (KH), Brustdrücken (Maschine), Schulterdrücken
    /// (Maschine), Reverse Cable Fly, Kabel Crunch, Kabel Crossover: die
    /// Runde-3-FORCE_NO_GIF-Ablehnung war zu vorschnell — die Tiefensuche
    /// hat einen echten, per Bild gesichteten Datensatz-Treffer gefunden.
    func testRound4RevokedForceExcludesResolveViaRealOverrides() {
        let expectations: [(name: String, gifFile: String)] = [
            ("Dumbbell Bulgarian Split Squat", "0410.gif"),
            ("Machine Chest Press", "0577.gif"),
            ("Machine Shoulder Press", "0587.gif"),
            ("Reverse Cable Fly", "0154.gif"),
            ("Cable Crunch", "0175.gif"),
            ("Cable Crossover", "1269.gif"),
        ]
        for (name, gifFile) in expectations {
            XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: name), gifFile,
                           "'\(name)' sollte nach Rücknahme aus FORCE_NO_GIF per Override '\(gifFile)' auflösen")
        }
    }

    /// Weitere, bisher unsichere/ohne-GIF-Uebungen, die GIF_TIEFENSUCHE per
    /// Volltextsuche + Bild-Sichtung aufgeloest hat (kein FORCE_NO_GIF
    /// beteiligt — waren vorher einfach ohne Treffer oder mehrdeutig).
    func testRound4ResolvedExistingExercisesResolveViaRealOverrides() {
        let expectations: [(name: String, gifFile: String)] = [
            ("Chest-Supported Dumbbell Row", "0327.gif"),
            ("Australian Pull-Up", "0499.gif"),
            ("Wrist Curl", "0401.gif"),
            ("Band Curls", "0968.gif"),
            ("Bodyweight Lunges", "3470.gif"),
            ("Side Plank", "0705.gif"),
            ("Reverse Grip Machine Lat Pulldown", "0673.gif"),
            ("Cable Woodchopper", "0862.gif"),
            ("Plank", "3665.gif"),
            ("Outdoor Run", "0685.gif"),
            ("Easy Run", "0685.gif"),
            ("Long Run", "0685.gif"),
            ("Tempo Run", "0685.gif"),
            ("Intervals", "0685.gif"),
            ("Run Interval", "0685.gif"),
            ("Treadmill", "0684.gif"),
        ]
        for (name, gifFile) in expectations {
            XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: name), gifFile,
                           "'\(name)' sollte per Override '\(gifFile)' auflösen")
        }
    }

    /// Die 10 neuen Runde-4-Uebungen (GIF_TIEFENSUCHE, Abschnitt "Neue
    /// Alternativen") muessen ueber ihren Override auffindbar sein.
    func testRound4NewExercisesResolveViaRealOverrides() {
        let expectations: [(name: String, gifFile: String)] = [
            ("Lying Leg Raise Flat Bench", "0620.gif"),
            ("March Sit (Wall)", "0624.gif"),
            ("Walking on Incline Treadmill", "3666.gif"),
            ("Barbell Standing Close Grip Military Press", "1456.gif"),
            ("Kettlebell One Arm Push Press", "0540.gif"),
            ("Kettlebell Two Arm Military Press", "0553.gif"),
            ("Barbell One Arm Floor Press", "0065.gif"),
            ("Kettlebell One Arm Clean and Jerk", "0537.gif"),
        ]
        for (name, gifFile) in expectations {
            XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: name), gifFile,
                           "'\(name)' sollte per Override '\(gifFile)' auflösen")
        }
    }

    /// Dubletten-Bereinigung: "Einbeinige Split-Kniebeuge (KH)" (Runde 3)
    /// war dasselbe GIF wie "Dumbbell Bulgarian Split Squat" — die Neuanlage
    /// wurde geloescht, ihr Name darf im generierten Mapping keinen Treffer
    /// mehr liefern (weder Override noch zufaelliger Fuzzy-Match).
    func testRemovedDuplicateExerciseNoLongerResolves() {
        XCTAssertNil(ExerciseMediaProvider.gifFileName(forExerciseName: "Einbeinige Split-Kniebeuge (KH)"))
    }

    // MARK: GIF_ROUND_5_TASK (Runde 5)

    /// Freigegebene Overrides auf zwei bestehende Uebungen, die zuvor nur
    /// unsicher/ohne GIF waren (siehe Top-3-Kandidaten im Report — keiner
    /// davon war die richtige Zuordnung).
    func testRound5ApprovedOverridesResolveViaRealOverrides() {
        let expectations: [(name: String, gifFile: String)] = [
            ("Standing Overhead Press", "1457.gif"),
        ]
        for (name, gifFile) in expectations {
            XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: name), gifFile,
                           "'\(name)' sollte per Override '\(gifFile)' auflösen")
        }
    }

    /// PR-#316-Review (Punkt 1): "Leg Press" (0760, Smith-Maschine), "Standing Leg Curl" (0795, ohne
    /// Maschine) und "Assisted Dip" (0009, Brust-Dip) zeigten je eine andere Ausfuehrung als die App-Uebung.
    /// Diese Dateien duerfen nicht zurueckkommen. Leg Press und Assisted Dip haben seit 2027-01-02 die
    /// passende Animation, Standing Leg Curl hat keine.
    func testFormerlyMismatchedOverridesDoNotComeBack() {
        XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: "Leg Press"), "0739.gif")
        XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: "Assisted Dip"), "0019.gif")
        XCTAssertNil(ExerciseMediaProvider.gifFileName(forExerciseName: "Standing Leg Curl"))
    }

    /// Animationen fuer bis dahin bildlose Uebungen; jede Datei wurde vor der Zuordnung angesehen.
    func testAnimationsAddedIn2027ResolveViaRealOverrides() {
        let expectations: [(name: String, gifFile: String)] = [
            ("Bodyweight Squat", "3119.gif"), ("Nordic Curls", "1766.gif"), ("Lying Leg Raise", "0620.gif"),
            ("Sled Leg Press Calf Raise", "1391.gif"), ("Standing Cable Calf Raise", "1375.gif"),
            ("Single-Leg Cable Calf Raise", "1376.gif"), ("Band Calf Raise", "1369.gif"),
            ("Single-Leg Band Calf Raise", "0999.gif"), ("Band Overhead Press", "0997.gif"),
            ("Band Romanian Deadlift", "1023.gif"), ("Glute Bridge (on Bench)", "3523.gif"),
        ]
        for (name, gifFile) in expectations {
            XCTAssertEqual(ExerciseMediaProvider.gifFileName(forExerciseName: name), gifFile, name)
        }
    }

    /// Dubletten-Bereinigung: beide Runde-4-Neuanlagen duerfen im
    /// generierten Mapping keinen Treffer mehr liefern, nachdem ihre GIFs
    /// jetzt direkt an den Originalen haengen.
    func testRound5RemovedDuplicateExercisesNoLongerResolve() {
        for name in ["Assistierte Brust-Dips (kniend)", "Schulterdrücken stehend (LH, breiter Griff)"] {
            XCTAssertNil(ExerciseMediaProvider.gifFileName(forExerciseName: name),
                        "'\(name)' wurde entfernt und sollte kein GIF mehr liefern")
        }
    }

    /// Pike Liegestütze bleibt trotz dreier gepruefter Kandidaten (Ball,
    /// Hanging Pike, Pike-to-Cobra) ohne GIF — keiner ist dieselbe Bewegung.
    func testPikePushupStillHasNoGif() {
        XCTAssertNil(ExerciseMediaProvider.gifFileName(forExerciseName: "Pike Push-up"))
    }

    // MARK: GIF-Bibliotheks-Epic — CI-Gate gegen fehlende Bundle-Dateien

    /// Ein Override/Resolution-Eintrag auf eine nie ins Bundle kopierte Datei
    /// wuerde zur Laufzeit denselben Platzhalter zeigen wie "kein GIF
    /// hinterlegt" — nur stillschweigend statt nachvollziehbar. Prueft direkt
    /// gegen das Dateisystem, nicht nur gegen die generierten Tabellen
    /// untereinander.
    func testEveryReferencedGifFileExistsInTheBundleDirectory() throws {
        let gifsDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DeltiqUI/ExerciseGifs")
        let existingFiles = Set(try FileManager.default.contentsOfDirectory(atPath: gifsDir.path))

        let allReferences = ExerciseGifOverrides.byNormalizedName
            .merging(ExerciseGifResolution.byNormalizedName, uniquingKeysWith: { override, _ in override })
        let missing = allReferences.filter { !existingFiles.contains($0.value) }
        XCTAssertTrue(missing.isEmpty, "Referenzierte, aber im Bundle fehlende GIF-Dateien: \(missing)")
    }
}
