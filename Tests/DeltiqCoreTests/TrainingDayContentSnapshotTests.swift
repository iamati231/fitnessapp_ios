import XCTest
@testable import DeltiqCore

/// P8-Vorbereitung, Paket A (`docs/P8_STUFE2_VERSIONIERUNG_PLAN.md`): deckt
/// Encode/Decode-Roundtrip und die explizit geforderten Trainingsvarianten
/// ab (Reihenfolge/Duplikate, Superset, Cardio/Time-Based, Zirkel-Parameter)
/// sowie die drei unterscheidbaren Lese-Fälle (kein Snapshot, gültig leer,
/// beschädigt/nicht unterstützt). Reine Core-Logik, kein SwiftData — läuft
/// auf Linux.
final class TrainingDayContentSnapshotTests: XCTestCase {

    private func makeExercise(
        orderIndex: Int,
        instanceID: UUID? = UUID(),
        name: String = "Bench Press",
        templateID: UUID? = UUID(),
        customName: String? = nil,
        role: ExerciseRole = .workingSet,
        supersetId: UUID? = nil,
        isCardio: Bool = false,
        isTimeBased: Bool = false,
        cardioEquipment: CardioEquipment = .none,
        sets: Int = 3,
        repsMin: Int = 8,
        repsMax: Int = 12,
        restSeconds: Int = 90,
        targetRir: Float = 2.0,
        targetDistanceKm: Double? = nil,
        targetDurationMinutes: Int? = nil
    ) -> TrainingDayContentSnapshot.ExerciseEntry {
        .init(
            orderIndex: orderIndex, instanceID: instanceID, exerciseTemplateID: templateID, nameSnapshot: name,
            customNameSnapshot: customName, role: role, supersetId: supersetId,
            isCardio: isCardio, isTimeBased: isTimeBased, cardioEquipment: cardioEquipment,
            sets: sets, repsMin: repsMin, repsMax: repsMax, restSeconds: restSeconds,
            targetRir: targetRir, targetDistanceKm: targetDistanceKm,
            targetDurationMinutes: targetDurationMinutes
        )
    }

    private func makeSnapshot(
        exercises: [TrainingDayContentSnapshot.ExerciseEntry],
        timeFormat: WorkoutTimeFormat? = nil,
        timeCapMinutes: Int? = nil,
        circuitRounds: Int? = nil,
        circuitRestSeconds: Int? = nil,
        circuitMode: CircuitRoundMode? = nil
    ) -> TrainingDayContentSnapshot {
        .init(
            dayNameSnapshot: "Push A", dayCustomNameSnapshot: nil, dayLocalizationKeySnapshot: "day.pushA",
            weekday: 2, dayType: .chest, timeFormat: timeFormat, timeCapMinutes: timeCapMinutes,
            circuitRounds: circuitRounds, circuitRestSeconds: circuitRestSeconds, circuitMode: circuitMode,
            exercises: exercises
        )
    }

    // MARK: - Roundtrip: Normalfall

    func testRoundtripPreservesAStandardStrengthDay() {
        let snapshot = makeSnapshot(exercises: [
            makeExercise(orderIndex: 0, name: "Bench Press", customName: "Mein Bankdrücken"),
            makeExercise(orderIndex: 1, name: "Kurzhantel-Rudern")
        ])
        guard let json = snapshot.encodedJSON() else { return XCTFail("Encoding darf nicht scheitern") }
        guard case .success(let decoded) = TrainingDayContentSnapshot.decode(fromJSON: json) else {
            return XCTFail("Decoding des gerade erzeugten JSON darf nicht scheitern")
        }
        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.schemaVersion, TrainingDayContentSnapshot.currentSchemaVersion)
    }

    // MARK: - Neue Vorlagen-IDs nach einem Backup-Restore

    func testRelinkingFollowsFilledReplacedAndClearedTemplateIDs() throws {
        let old = UUID(), new = UUID()
        let snapshot = makeSnapshot(exercises: [
            makeExercise(orderIndex: 0, name: "Back Squat", templateID: nil),
            makeExercise(orderIndex: 1, name: "Bench Press", templateID: old),
            makeExercise(orderIndex: 2, name: "Barbell Curl", templateID: old)
        ])

        let updated = try XCTUnwrap(snapshot.relinkingTemplateIDs([
            .init(orderIndex: 0, name: "Back Squat", old: nil, new: new),
            // Planzeilen koennen noch den alten Namen tragen, der Stand den heutigen.
            .init(orderIndex: 1, name: "Bankdrücken", old: old, new: new),
            .init(orderIndex: 2, name: "Barbell Curl", old: old, new: nil)
        ]))

        XCTAssertEqual(updated.exercises.map(\.exerciseTemplateID), [new, new, nil])
        XCTAssertEqual(updated.exercises.map(\.nameSnapshot), ["Back Squat", "Bench Press", "Barbell Curl"])
        XCTAssertEqual(updated.exercises.map(\.instanceID), snapshot.exercises.map(\.instanceID))
    }

    func testRelinkingLeavesOtherEntriesAlone() {
        let old = UUID()
        let snapshot = makeSnapshot(exercises: [makeExercise(orderIndex: 0, name: "Back Squat", templateID: old)])

        XCTAssertNil(snapshot.relinkingTemplateIDs([
            .init(orderIndex: 1, name: "Back Squat", old: old, new: UUID()),
            .init(orderIndex: 0, name: "Bench Press", old: old, new: UUID()),
            .init(orderIndex: 0, name: "Back Squat", old: UUID(), new: UUID())
        ]), "nichts betroffen: der Stand wird nicht neu geschrieben")
    }

    // MARK: - Eintrag zu einer Live-Übung (Änderungen innerhalb der Session)

    func testEntryIndexPrefersTheInstanceIDOverTemplateAndPosition() {
        let id = UUID()
        let template = UUID()
        let snapshot = makeSnapshot(exercises: [
            makeExercise(orderIndex: 0, templateID: template),
            makeExercise(orderIndex: 1, instanceID: id)
        ])
        XCTAssertEqual(snapshot.entryIndex(instanceID: id, exerciseTemplateID: template, orderIndex: 0), 1)
    }

    /// Nach einem Backup-Restore trägt der Snapshot noch die alten Kennungen.
    func testEntryIndexFallsBackToTemplateAndPositionForANewInstanceID() {
        let template = UUID()
        let snapshot = makeSnapshot(exercises: [
            makeExercise(orderIndex: 0, templateID: template),
            makeExercise(orderIndex: 1, templateID: template)
        ])
        XCTAssertEqual(snapshot.entryIndex(instanceID: UUID(), exerciseTemplateID: template, orderIndex: 1), 1)
    }

    func testEntryIndexRejectsAnotherExerciseAtTheSamePosition() {
        let snapshot = makeSnapshot(exercises: [makeExercise(orderIndex: 0)])
        XCTAssertNil(snapshot.entryIndex(instanceID: UUID(), exerciseTemplateID: UUID(), orderIndex: 0))
    }

    func testEntryIndexMatchesDataWithoutInstanceIDByPositionAlone() {
        let snapshot = makeSnapshot(exercises: [
            makeExercise(orderIndex: 0),
            makeExercise(orderIndex: 1, instanceID: nil)
        ])
        // Eintrag ohne Kennung.
        XCTAssertEqual(snapshot.entryIndex(instanceID: UUID(), exerciseTemplateID: UUID(), orderIndex: 1), 1)
        // Live-Zeile ohne Kennung.
        XCTAssertEqual(snapshot.entryIndex(instanceID: nil, exerciseTemplateID: UUID(), orderIndex: 0), 0)
    }

    /// Altbestand kann eine Positionsnummer doppelt tragen: dann entscheidet die Vorlage.
    func testEntryIndexPrefersTheTemplateWhenAPositionIsTakenTwice() {
        let squat = UUID()
        let snapshot = makeSnapshot(exercises: [
            makeExercise(orderIndex: 1, instanceID: nil),
            makeExercise(orderIndex: 1, instanceID: nil, templateID: squat)
        ])
        XCTAssertEqual(snapshot.entryIndex(instanceID: nil, exerciseTemplateID: squat, orderIndex: 1), 1)
    }

    // MARK: - Reihenfolge + mehrfach vorkommende gleiche Übungen

    func testDuplicateNamedExercisesAtDifferentOrderIndexAreBothPreservedDistinctly() {
        let sharedTemplateID = UUID()
        let snapshot = makeSnapshot(exercises: [
            makeExercise(orderIndex: 0, name: "Kurzhantel-Curls", templateID: sharedTemplateID, sets: 4),
            makeExercise(orderIndex: 5, name: "Kurzhantel-Curls", templateID: sharedTemplateID, sets: 2)
        ])
        guard let json = snapshot.encodedJSON(),
              case .success(let decoded) = TrainingDayContentSnapshot.decode(fromJSON: json) else {
            return XCTFail("Roundtrip darf nicht scheitern")
        }
        XCTAssertEqual(decoded.exercises.count, 2, "beide Vorkommen bleiben erhalten, keine Namens-Deduplizierung")
        XCTAssertEqual(decoded.exercises.map(\.orderIndex), [0, 5])
        XCTAssertEqual(decoded.exercises.map(\.sets), [4, 2], "die beiden Vorkommen bleiben inhaltlich unterscheidbar")
    }

    // MARK: - Superset-Gruppierung (DEL-083) und Übungsrollen (DEL-087)

    func testSupersetGroupingAndExerciseRolesRoundtrip() {
        let supersetId = UUID()
        let snapshot = makeSnapshot(exercises: [
            makeExercise(orderIndex: 0, name: "Aufwärmen Bankdrücken", role: .warmup),
            makeExercise(orderIndex: 1, name: "Bench Press", role: .workingSet, supersetId: supersetId),
            makeExercise(orderIndex: 2, name: "Kurzhantel-Rudern", role: .workingSet, supersetId: supersetId),
            makeExercise(orderIndex: 3, name: "Dehnen", role: .cooldown)
        ])
        guard let json = snapshot.encodedJSON(),
              case .success(let decoded) = TrainingDayContentSnapshot.decode(fromJSON: json) else {
            return XCTFail("Roundtrip darf nicht scheitern")
        }
        XCTAssertEqual(decoded.exercises[0].role, .warmup)
        XCTAssertEqual(decoded.exercises[3].role, .cooldown)
        XCTAssertEqual(decoded.exercises[1].supersetId, supersetId)
        XCTAssertEqual(decoded.exercises[2].supersetId, supersetId)
        XCTAssertNotEqual(decoded.exercises[0].supersetId, supersetId, "Warmup steht NICHT im Superset")
    }

    // MARK: - Cardio / Time-Based Zielwerte

    func testCardioAndTimeBasedTargetValuesRoundtrip() {
        let snapshot = makeSnapshot(exercises: [
            makeExercise(
                orderIndex: 0, name: "Easy Run", isCardio: true, cardioEquipment: .treadmill,
                targetDistanceKm: 5.0, targetDurationMinutes: 30
            ),
            makeExercise(orderIndex: 1, name: "Unterarmstütz", isTimeBased: true, repsMin: 45, repsMax: 60)
        ])
        guard let json = snapshot.encodedJSON(),
              case .success(let decoded) = TrainingDayContentSnapshot.decode(fromJSON: json) else {
            return XCTFail("Roundtrip darf nicht scheitern")
        }
        XCTAssertTrue(decoded.exercises[0].isCardio)
        XCTAssertEqual(decoded.exercises[0].cardioEquipment, .treadmill)
        XCTAssertEqual(decoded.exercises[0].targetDistanceKm, 5.0)
        XCTAssertEqual(decoded.exercises[0].targetDurationMinutes, 30)
        XCTAssertTrue(decoded.exercises[1].isTimeBased)
        XCTAssertEqual(decoded.exercises[1].repsMin, 45, "Time-Based nutzt repsMin/repsMax als Sekunden (DEL-040), kein eigenes Feld noetig")
    }

    // MARK: - Zeitformat-/Zirkel-Parameter auf Tagesebene

    func testCircuitAndTimeFormatParametersRoundtrip() {
        let snapshot = makeSnapshot(
            exercises: [makeExercise(orderIndex: 0)],
            timeFormat: .circuit, timeCapMinutes: 20,
            circuitRounds: 5, circuitRestSeconds: 60, circuitMode: .fixedReps
        )
        guard let json = snapshot.encodedJSON(),
              case .success(let decoded) = TrainingDayContentSnapshot.decode(fromJSON: json) else {
            return XCTFail("Roundtrip darf nicht scheitern")
        }
        XCTAssertEqual(decoded.timeFormat, .circuit)
        XCTAssertEqual(decoded.circuitRounds, 5)
        XCTAssertEqual(decoded.circuitRestSeconds, 60)
        XCTAssertEqual(decoded.circuitMode, .fixedReps)
    }

    // MARK: - Gültig leerer Snapshot (kein Fehler!)

    func testEmptyExerciseListIsAValidSnapshotNotAnError() {
        let snapshot = makeSnapshot(exercises: [])
        guard let json = snapshot.encodedJSON() else { return XCTFail("Encoding darf nicht scheitern") }
        guard case .success(let decoded) = TrainingDayContentSnapshot.decode(fromJSON: json) else {
            return XCTFail("eine leere Übungsliste ist gültig (z.B. Ad-hoc vor der ersten Übung)")
        }
        XCTAssertTrue(decoded.exercises.isEmpty)
    }

    // MARK: - Drei unterscheidbare Lesefälle

    func testCorruptedJSONIsReportedAsCorruptedNotSilentlyReplaced() {
        let result = TrainingDayContentSnapshot.decode(fromJSON: "{ das ist kein JSON")
        guard case .failure(.corrupted) = result else {
            return XCTFail("beschädigtes JSON muss als .corrupted erkannt werden, nicht stillschweigend ersetzt: \(result)")
        }
    }

    func testStructurallyValidButEmptyStringIsCorruptedNotMisreadAsEmptySnapshot() {
        let result = TrainingDayContentSnapshot.decode(fromJSON: "")
        guard case .failure(.corrupted) = result else {
            return XCTFail("leerer String ist kein gültiger, leerer Snapshot, sondern unlesbar: \(result)")
        }
    }

    func testUnsupportedFutureSchemaVersionIsRejectedExplicitly() {
        // Simuliert eine künftige Payload-Version, die dieser Code noch nicht kennt —
        // von Hand gebaut, weil `currentSchemaVersion` nicht von außen überschreibbar ist
        // (das ist Absicht: niemand soll versehentlich eine falsche Version encodieren).
        let futureVersionJSON = """
        {"schemaVersion":99,"dayNameSnapshot":"Push A","dayCustomNameSnapshot":null,
        "dayLocalizationKeySnapshot":null,"weekday":2,"dayType":"chest","timeFormat":null,
        "timeCapMinutes":null,"circuitRounds":null,"circuitRestSeconds":null,"circuitMode":null,
        "exercises":[]}
        """
        let result = TrainingDayContentSnapshot.decode(fromJSON: futureVersionJSON)
        guard case .failure(.unsupportedSchemaVersion(99)) = result else {
            return XCTFail("eine unbekannte Schemaversion darf nie als aktuelle Version geraten/interpretiert werden: \(result)")
        }
    }

    // MARK: - Resume-Isolation (P8 Stufe-2-Nachbesserung): instanceID

    /// `instanceID` wurde NACH dem Ausliefern von Schema-Version 1 ergaenzt.
    /// Ein vor diesem Feld aufgenommener Snapshot (JSON ohne den Key) MUSS
    /// weiterhin als `.available` lesbar bleiben (Optional-Synthese liest
    /// einen fehlenden Key als `nil`, kein Schemaversions-Sprung noetig) —
    /// sonst wuerde dieses additive Feld rueckwirkend jeden Alt-Snapshot zu
    /// `.unreadable` machen, was der Auftrag ausdruecklich verbietet
    /// ("keinen beschädigten Snapshot ... nie stillschweigend ersetzen").
    func testExerciseEntryWithoutInstanceIDKeyDecodesAsNilNotAsCorrupted() {
        let legacyJSONWithoutInstanceIDKey = """
        {"schemaVersion":1,"dayNameSnapshot":"Push A","dayCustomNameSnapshot":null,
        "dayLocalizationKeySnapshot":"day.pushA","weekday":2,"dayType":"chest","timeFormat":null,
        "timeCapMinutes":null,"circuitRounds":null,"circuitRestSeconds":null,"circuitMode":null,
        "exercises":[{"orderIndex":0,"exerciseTemplateID":null,"nameSnapshot":"Bench Press",
        "customNameSnapshot":null,"role":"workingSet","supersetId":null,"isCardio":false,
        "isTimeBased":false,"cardioEquipment":"none","sets":3,"repsMin":8,"repsMax":12,
        "restSeconds":90,"targetRir":2,"targetDistanceKm":null,"targetDurationMinutes":null}]}
        """
        let result = TrainingDayContentSnapshot.decode(fromJSON: legacyJSONWithoutInstanceIDKey)
        guard case .success(let decoded) = result else {
            return XCTFail("ein Alt-Snapshot ohne den neuen instanceID-Key muss lesbar bleiben: \(result)")
        }
        XCTAssertEqual(decoded.exercises.count, 1)
        XCTAssertNil(decoded.exercises[0].instanceID, "fehlender Key -> nil, nicht geraten/ersetzt")
        XCTAssertEqual(decoded.exercises[0].nameSnapshot, "Bench Press", "alle anderen Felder bleiben unberuehrt lesbar")
    }

    func testInstanceIDRoundtripsWhenPresent() {
        let id = UUID()
        let snapshot = makeSnapshot(exercises: [makeExercise(orderIndex: 0, instanceID: id)])
        guard let json = snapshot.encodedJSON(),
              case .success(let decoded) = TrainingDayContentSnapshot.decode(fromJSON: json) else {
            return XCTFail("Roundtrip darf nicht scheitern")
        }
        XCTAssertEqual(decoded.exercises[0].instanceID, id)
    }

    // MARK: - TrainingDayContentSnapshotState (die drei Fälle, mit denen ein Aufrufer rechnen muss)

    func testStateDistinguishesAllThreeCasesCleanly() {
        let snapshot = makeSnapshot(exercises: [makeExercise(orderIndex: 0)])
        guard let json = snapshot.encodedJSON() else { return XCTFail() }

        let available: TrainingDayContentSnapshotState
        switch TrainingDayContentSnapshot.decode(fromJSON: json) {
        case .success(let s): available = .available(s)
        case .failure(let e): available = .unreadable(e)
        }
        XCTAssertEqual(available, .available(snapshot))

        let notCaptured = TrainingDayContentSnapshotState.notCaptured
        XCTAssertNotEqual(notCaptured, available, "kein Snapshot und ein gelesener Snapshot sind nie derselbe Fall")

        let unreadable: TrainingDayContentSnapshotState
        switch TrainingDayContentSnapshot.decode(fromJSON: "kaputt") {
        case .success(let s): unreadable = .available(s)
        case .failure(let e): unreadable = .unreadable(e)
        }
        XCTAssertEqual(unreadable, .unreadable(.corrupted))
        XCTAssertNotEqual(unreadable, notCaptured, "beschädigt ist NICHT dasselbe wie 'nie aufgenommen'")
        XCTAssertNotEqual(unreadable, available)
    }
}
