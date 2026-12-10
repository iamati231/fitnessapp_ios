#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class LibrarySeederLegacyNamesTests: XCTestCase {

    var container: ModelContainer!

    override func setUpWithError() throws {
        container = try ModelContainer(for: Schema(AppSchema.types), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    override func tearDownWithError() throws {
        container = nil
    }

    private var context: ModelContext { container.mainContext }

    private func legacyName(of spec: ExerciseTemplateSpec) -> String {
        ExerciseLegacyNames.canonicalByLegacyName.first { $0.value == spec.name }?.key ?? spec.name
    }

    private func insertSystemTemplate(_ spec: ExerciseTemplateSpec, named name: String) {
        context.insert(ExerciseTemplate(
            name: name,
            equipment: spec.equipment,
            primaryMuscle: spec.primaryMuscle,
            isCustom: false,
            difficultyLevel: spec.difficultyLevel,
            isSystemCompound: spec.isSystemCompound,
            isTimeBased: spec.isTimeBased,
            isCardio: spec.isCardio,
            localizationKey: spec.localizationKey,
            isSystemProvided: true
        ))
    }

    private func systemTemplateNames() -> [String] {
        let descriptor = FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.isCustom == false })
        return ((try? context.fetch(descriptor)) ?? []).map(\.name)
    }

    func testLegacySystemTemplatesAreRenamedWithoutCreatingDuplicates() {
        for spec in ExerciseLibraryData.all { insertSystemTemplate(spec, named: legacyName(of: spec)) }

        XCTAssertEqual(LibrarySeeder.renameLegacySystemTemplatesIfNeeded(in: context), ExerciseLegacyNames.canonicalByLegacyName.count)
        XCTAssertEqual(LibrarySeeder.backfillNewLibraryEntriesIfNeeded(in: context), 0)

        let names = systemTemplateNames()
        XCTAssertEqual(names.count, ExerciseLibraryData.all.count)
        XCTAssertEqual(Set(names), Set(ExerciseLibraryData.all.map(\.name)))
    }

    func testRenameIsIdempotent() {
        for spec in ExerciseLibraryData.all { insertSystemTemplate(spec, named: legacyName(of: spec)) }
        LibrarySeeder.renameLegacySystemTemplatesIfNeeded(in: context)
        XCTAssertEqual(LibrarySeeder.renameLegacySystemTemplatesIfNeeded(in: context), 0)
    }

    func testCustomTemplateWithALegacyNameIsNeverRenamed() throws {
        let legacy = try XCTUnwrap(ExerciseLegacyNames.canonicalByLegacyName.keys.first)
        context.insert(ExerciseTemplate(name: legacy, equipment: .bodyweight, primaryMuscle: .core, isCustom: true))

        XCTAssertEqual(LibrarySeeder.renameLegacySystemTemplatesIfNeeded(in: context), 0)
        let custom = try context.fetch(FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.isCustom == true }))
        XCTAssertEqual(custom.map(\.name), [legacy])
    }

    func testResolvedExerciseNameCanonicalizesLegacySnapshots() throws {
        let (legacy, canonical) = try XCTUnwrap(ExerciseLegacyNames.canonicalByLegacyName.first)
        let log = ExerciseLog(setIndex: 1, weight: 60, reps: 8, rir: 2)
        log.exerciseNameSnapshot = legacy
        XCTAssertEqual(log.resolvedExerciseName, canonical)

        log.exerciseNameSnapshot = "Mein eigener Curl"
        XCTAssertEqual(log.resolvedExerciseName, "Mein eigener Curl")
    }
}
#endif
