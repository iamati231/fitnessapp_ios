#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Austausch "nur diese Session" ueber ein Backup hinweg: der Import vergibt jeder Zeile eine neue `instanceID`,
/// der Snapshot des offenen Trainings kennt nur die alten. Die Ersatz-Zeile ist archiviert.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class SessionReplacementRestoreTests: XCTestCase {

    private enum TestError: Error { case noSnapshot }

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let day: TrainingDay
        let original: Exercise   // "Back Squat", Position 0
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(AppSchema.types)
        return try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// Ohne gesaete Bibliothek haben Original und Ersatz keine Vorlagen-ID und teilen sich Position und ID.
    private func makeFixture(seedLibrary: Bool = false) throws -> Fixture {
        let container = try makeContainer()
        let context = container.mainContext
        if seedLibrary { LibrarySeeder.seedIfNeeded(in: context) }
        let plan = TrainingPlan(name: "Beine", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Beine", weekday: 2, type: .legs, plan: plan)
        context.insert(day)
        let original = Exercise(name: "Back Squat", sets: 4, orderIndex: 0, day: day)
        let sibling = Exercise(name: "Bench Press", sets: 3, orderIndex: 1, day: day)
        context.insert(original)
        context.insert(sibling)
        try context.save()
        return Fixture(container: container, context: context, day: day, original: original)
    }

    private func startSession(_ f: Fixture, daysAgo: Double = 0) throws -> WorkoutSession {
        let start = Date().addingTimeInterval(-daysAgo * 86_400)
        let session = WorkoutSession(startTime: start, endTime: start, isCompleted: false, day: f.day)
        f.context.insert(session)
        try f.context.save()
        XCTAssertTrue(TrainingDayContentSnapshotWriter.capture(for: session, in: f.context))
        return session
    }

    /// Tauscht Position 0 ueber denselben Weg wie das laufende Workout.
    private func swap(
        _ f: Fixture, in session: WorkoutSession, scope: ExerciseReplacementScope = .thisSessionOnly
    ) throws -> Exercise {
        guard case .available(let snapshot) = session.contentSnapshotState else { throw TestError.noSnapshot }
        let entry = snapshot.exercises[0]
        let alternative = try XCTUnwrap(
            ExerciseReplacementAdvisor.candidates(
                replacing: entry.planSpec, siblings: [snapshot.exercises[1].planSpec], profile: .gymFull
            ).first
        )
        return try XCTUnwrap(SessionExerciseReplacer.replace(
            entry, liveExercise: f.original, with: alternative, scope: scope, in: session, profile: nil,
            context: f.context
        ))
    }

    private func logSet(_ f: Fixture, _ exercise: Exercise, in session: WorkoutSession, weight: Double) throws {
        f.context.insert(ExerciseLog(setIndex: 0, weight: weight, reps: 5, rir: 2, exercise: exercise, session: session))
        try f.context.save()
    }

    private struct Restored {
        let container: ModelContainer
        let pool: [Exercise]
        let rows: [ResolvedSessionExercise]
    }

    /// Echter Export, echter Import. `.appendOnly` in einen leeren Speicher = neues Geraet (Onboarding),
    /// `.replace` in denselben = "Ersetzen"-Import bzw. Wiederherstellen aus der Backup-Liste.
    private func restore(
        _ f: Fixture, strategy: DataImportStrategy, seedTarget: Bool = false
    ) async throws -> Restored {
        let bundle = try DataExportService.makeExport(context: f.context)
        let target = strategy == .replace ? f.container : try makeContainer()
        // Neues Geraet mit Bibliothek: gleiche Uebungsnamen, andere Katalog-IDs.
        if seedTarget, strategy == .appendOnly { LibrarySeeder.seedIfNeeded(in: target.mainContext) }
        _ = try await DataImportService.performImport(zipData: bundle.data, context: target.mainContext, strategy: strategy)
        let session = try XCTUnwrap(
            try target.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first { !$0.isCompleted }
        )
        let day = try XCTUnwrap(session.day)
        guard case .available(let snapshot) = session.contentSnapshotState else { throw TestError.noSnapshot }
        let pool = SessionContentResolver.liveExercises(for: day, snapshot: snapshot)
        return Restored(
            container: target, pool: pool,
            rows: SessionContentResolver.resolve(snapshot: snapshot, liveExercises: pool)
        )
    }

    // MARK: - Die Ersatz-Zeile bleibt bearbeitbar

    func testSessionOnlyReplacementStaysEditableAfterARestore() async throws {
        for strategy in DataImportStrategy.allCases {
            for seedLibrary in [false, true] {
                let f = try makeFixture(seedLibrary: seedLibrary)
                let session = try startSession(f)
                let replacement = try swap(f, in: session)
                let name = replacement.name
                try logSet(f, replacement, in: session, weight: 60)

                let restored = try await restore(f, strategy: strategy, seedTarget: seedLibrary)
                let context = "\(strategy), Bibliothek: \(seedLibrary)"

                XCTAssertEqual(restored.rows.count, 2, context)
                XCTAssertEqual(restored.rows[0].exercise?.name, name, "die Session trainiert den Ersatz: \(context)")
                XCTAssertEqual(restored.rows[0].exercise?.isArchived, true, context)
                XCTAssertEqual(restored.rows[0].exercise?.logs.map(\.weight), [60], context)
                XCTAssertEqual(restored.rows[1].exercise?.name, "Bench Press", context)
                XCTAssertEqual(restored.pool.count, 3, context)
            }
        }
    }

    /// Zurueck zur Planuebung getauscht: Original (aktiv) und Ersatz (archiviert) teilen sich Name und Platz.
    func testSwappingBackToThePlanExerciseStaysEditableAfterARestore() async throws {
        let f = try makeFixture()
        let session = try startSession(f)
        let first = try swap(f, in: session)
        guard case .available(let snapshot) = session.contentSnapshotState else { throw TestError.noSnapshot }
        let planSpec = try XCTUnwrap(ExerciseLibraryData.byName["Back Squat"])
        let back = try XCTUnwrap(SessionExerciseReplacer.replace(
            snapshot.exercises[0], liveExercise: first, with: planSpec, scope: .thisSessionOnly, in: session,
            profile: nil, context: f.context
        ))
        try logSet(f, back, in: session, weight: 60)

        let restored = try await restore(f, strategy: .appendOnly)

        XCTAssertEqual(restored.rows[0].exercise?.isArchived, true)
        XCTAssertEqual(restored.rows[0].exercise?.logs.map(\.weight), [60])
    }

    /// Derselbe Austausch aus einer frueheren Einheit liegt als gleich aussehende archivierte Zeile am Tag.
    func testTheSameSwapOfAnEarlierSessionStaysOut() async throws {
        for hasLoggedToday in [true, false] {
            let f = try makeFixture(seedLibrary: true)
            let earlier = try startSession(f, daysAgo: 7)
            try logSet(f, try swap(f, in: earlier), in: earlier, weight: 50)
            earlier.isCompleted = true
            try f.context.save()

            let today = try startSession(f)
            let replacement = try swap(f, in: today)
            if hasLoggedToday { try logSet(f, replacement, in: today, weight: 60) }

            let restored = try await restore(f, strategy: .appendOnly)

            XCTAssertEqual(restored.pool.count, 3, "Saetze heute: \(hasLoggedToday)")
            XCTAssertEqual(
                restored.rows[0].exercise?.logs.map(\.weight), hasLoggedToday ? [60] : [],
                "Saetze heute: \(hasLoggedToday)"
            )
        }
    }

    /// Gleicher Ersatz frueher nie genutzt, seither eine andere Planuebung am Platz: der heutige Ersatz gewinnt.
    func testAnUnusedSwapAwayFromAnEarlierPlanExerciseLosesAgainstTodays() async throws {
        let f = try makeFixture()
        let earlier = try startSession(f, daysAgo: 7)
        let name = try swap(f, in: earlier).name
        earlier.isCompleted = true
        f.original.isArchived = true
        f.context.insert(Exercise(name: "Front Squat", sets: 4, orderIndex: 0, day: f.day))
        try f.context.save()

        let today = try startSession(f)
        guard case .available(let snapshot) = today.contentSnapshotState else { throw TestError.noSnapshot }
        let planRow = try XCTUnwrap(f.day.activeExercises.first { $0.name == "Front Squat" })
        let spec = try XCTUnwrap(ExerciseLibraryData.byName[name])
        XCTAssertNotNil(SessionExerciseReplacer.replace(
            snapshot.exercises[0], liveExercise: planRow, with: spec, scope: .thisSessionOnly, in: today,
            profile: nil, context: f.context
        ))

        let restored = try await restore(f, strategy: .appendOnly)

        XCTAssertEqual(restored.pool.count, 3)
        XCTAssertEqual(restored.rows[0].exercise?.swappedFromOriginal?.name, "Front Squat")
    }

    // MARK: - Keine andere archivierte Zeile rutscht in die Session

    func testAnArchivedLookAlikeWithoutSwapLinkStaysOut() async throws {
        let f = try makeFixture()
        let session = try startSession(f)
        let replacement = try swap(f, in: session)
        // Wie "Neu berechnen": archiviert, gleicher Name und Platz, ohne Herkunft.
        let leftover = Exercise(name: replacement.name, sets: 9, orderIndex: 0, day: f.day)
        leftover.isArchived = true
        f.context.insert(leftover)
        try f.context.save()

        let restored = try await restore(f, strategy: .appendOnly)

        XCTAssertEqual(restored.pool.count, 3)
        XCTAssertFalse(restored.pool.contains { $0.sets == 9 })
    }

    func testAPermanentSwapAdmitsNoArchivedRow() async throws {
        let f = try makeFixture()
        let session = try startSession(f)
        let replacement = try swap(f, in: session, scope: .permanentInPlan)
        let name = replacement.name

        let restored = try await restore(f, strategy: .appendOnly)

        XCTAssertEqual(restored.pool.count, 2)
        XCTAssertFalse(restored.pool.contains(where: \.isArchived))
        XCTAssertEqual(restored.rows[0].exercise?.name, name)
    }
}
#endif
