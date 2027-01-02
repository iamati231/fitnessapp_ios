import XCTest
@testable import DeltiqCore

/// `ExerciseGifOverrides.swift` wird aus `exercise_gif_overrides.json` gepflegt. Weichen beide ab, loescht
/// der naechste Generatorlauf Zuordnungen oder bringt entfernte zurueck.
final class ExerciseGifOverridesSyncTests: XCTestCase {

    func testSwiftTableMatchesTheJSONSource() throws {
        let root = URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent() // Testdatei
            .deletingLastPathComponent() // DeltiqCoreTests
            .deletingLastPathComponent() // Tests
        let data = try Data(contentsOf: root.appendingPathComponent("exercise_gif_overrides.json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])

        var expected: [String: String] = [:]
        for (name, file) in json {
            let key = ExerciseMediaProvider.normalizedKey(for: name)
            XCTAssertTrue(expected[key] == nil || expected[key] == file, "zwei Dateien fuer '\(key)'")
            expected[key] = file
        }
        let swift = ExerciseGifOverrides.byNormalizedName
        XCTAssertEqual(expected.filter { swift[$0.key] != $0.value }, [:], "nur oder anders im JSON")
        XCTAssertEqual(swift.filter { expected[$0.key] != $0.value }, [:], "nur oder anders in Swift")
    }
}
