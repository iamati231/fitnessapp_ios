import XCTest

/// Review PL2-07: Die Bibliothek blendete jede Katalogübung ohne Animation aus, darunter "Leg Press". Sie
/// bleiben sichtbar (mit Platzhalterbild); GIFs werden nicht nachgeladen.
final class ExerciseLibraryVisibilityTests: XCTestCase {
    func testCatalogExercisesStayVisibleWithoutAnAnimation() throws {
        let code = try UISourceScan.code(of: "Settings/ExerciseLibraryView.swift")
        let filtered = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private var filtered: [ExerciseTemplate]",
                                                               in: code))
        XCTAssertTrue(filtered.contains("ExerciseLibraryData.byName[$0.name] != nil"),
                      "a catalog exercise without a GIF must not be filtered out of the library")
    }
}
