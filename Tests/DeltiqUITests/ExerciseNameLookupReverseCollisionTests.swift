#if canImport(SwiftUI) && canImport(UIKit)
import XCTest
@testable import DeltiqUI

/// Modul-12-Audit (Migration), Fund 1. Teilen sich zwei Library-Eintraege
/// dieselbe Translation, liess der Reverse-Lookup-Cache frueher den zuletzt
/// verarbeiteten gewinnen, und der Backfill schrieb Bestandsnamen auf eine
/// moeglicherweise falsche Uebung um. Ein mehrdeutiger Name faellt jetzt aus
/// der Map. Das damalige Beispiel "Leg Press Calf Raise" ist seit PR #338
/// eindeutig (die Schlitten-Variante heisst "Sled Leg Press Calf Raise").
final class ExerciseNameLookupReverseCollisionTests: XCTestCase {
    func testAmbiguousTranslationResolvesToNilInsteadOfGuessing() {
        let map = ExerciseNameLookup.unambiguousMap([
            (translation: "Shared", key: "exercise.name.a"),
            (translation: "Shared", key: "exercise.name.b"),
            (translation: "Own", key: "exercise.name.c"),
        ])
        XCTAssertNil(map["Shared"],
                     "a translation shared by two distinct library entries must not be silently resolved to either one")
        XCTAssertEqual(map["Own"], "exercise.name.c")
    }

    func testFormerlySharedNameResolvesToItsOwnEntry() {
        XCTAssertEqual(ExerciseNameLookup.canonicalBaseName(forStoredName: "Leg Press Calf Raise"),
                       "Leg Press Calf Raise")
        XCTAssertEqual(ExerciseNameLookup.localizationKey(forStoredName: "Leg Press Calf Raise"),
                       "exercise.name.calfPressLegPress")
    }

    func testUnambiguousForeignLocaleNameStillResolvesCorrectly() {
        XCTAssertEqual(
            ExerciseNameLookup.canonicalBaseName(forStoredName: "Treadmill"),
            "Treadmill",
            "an unambiguous EN/TR translation must still resolve to its DE base name"
        )
    }

    func testGenuineCustomNameWithNoLibraryMatchStaysNil() {
        XCTAssertNil(ExerciseNameLookup.canonicalBaseName(forStoredName: "Mein ganz eigener Custom-Name 12345"))
    }
}
#endif
