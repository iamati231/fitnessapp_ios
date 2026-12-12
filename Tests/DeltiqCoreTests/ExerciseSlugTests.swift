import XCTest
@testable import DeltiqCore

/// Issue 336: Der Slug (`localizationKey` ohne `exercise.name.`) ist der stabile Schluessel der Tabellen, die Uebungen
/// aufeinander abbilden (`alternatives`, `ReviewedSubstitutionCatalog`). Anzeigenamen duerfen sich aendern, der Slug nicht.
final class ExerciseSlugTests: XCTestCase {

    func testEverySpecHasAUniqueSlugDerivedFromItsLocalizationKey() {
        for spec in ExerciseLibraryData.all {
            XCTAssertEqual(spec.localizationKey, "exercise.name." + spec.slug, "\(spec.name): Slug muss aus dem localizationKey kommen")
            XCTAssertNotNil(spec.slug.range(of: "^[A-Za-z0-9]+$", options: .regularExpression), "\(spec.name): Slug '\(spec.slug)' ist kein reiner Bezeichner")
        }
        XCTAssertEqual(Set(ExerciseLibraryData.all.map(\.slug)).count, ExerciseLibraryData.all.count, "Slugs muessen eindeutig sein")
        XCTAssertEqual(ExerciseLibraryData.bySlug.count, ExerciseLibraryData.all.count)
    }

    func testBySlugAndByNameAgree() {
        for spec in ExerciseLibraryData.all {
            XCTAssertEqual(ExerciseLibraryData.bySlug[spec.slug]?.name, spec.name)
            XCTAssertEqual(ExerciseLibraryData.byName[spec.name]?.slug, spec.slug)
        }
    }

    func testSlugIgnoresTheDisplayName() {
        let renamed = ExerciseTemplateSpec(name: "Renamed Bench", equipment: .barbell, primaryMuscle: .chest, localizationKey: "exercise.name.benchpress")
        XCTAssertEqual(renamed.slug, ExerciseLibraryData.byName["Bench Press"]?.slug)
        XCTAssertEqual(ExerciseTemplateSpec(name: "No Key", equipment: .barbell, primaryMuscle: .chest).slug, "No Key")
    }

    /// Persistierte Plaene tragen teils noch den alten deutschen Namen - die Tabelle muss ihn ueber die Alias-Schicht treffen.
    func testLegacyNameResolvesTheSameCuratedAlternativeAsTheCanonicalName() {
        let canonical = ExerciseLibraryData.resolveAlternative(forExerciseName: "Bench Press", targetEnvironment: .noEquipment)
        guard case .swap(let target) = canonical else { return XCTFail("Bench Press braucht einen Ersatz ohne Geraet: \(canonical)") }
        XCTAssertEqual(target.slug, ExerciseLibraryData.alternatives["benchpress"]?[.noEquipment])
        XCTAssertEqual(ExerciseLibraryData.resolveAlternative(forExerciseName: "Bankdrücken", targetEnvironment: .noEquipment), canonical)
    }

    /// Der Slug-Einstieg ist der primaere, die Namens-Bruecke darf nie etwas anderes liefern.
    func testSlugEntryPointsAgreeWithTheNameBridge() {
        for spec in ExerciseLibraryData.all {
            for env in EnvironmentType.allCases {
                XCTAssertEqual(
                    ExerciseLibraryData.resolveAlternative(forSlug: spec.slug, targetEnvironment: env),
                    ExerciseLibraryData.resolveAlternative(forExerciseName: spec.name, targetEnvironment: env),
                    "\(spec.slug) / \(env)")
                XCTAssertEqual(
                    ExerciseLibraryData.isCompatibleWith(slug: spec.slug, environment: env),
                    ExerciseLibraryData.isCompatibleWith(exerciseName: spec.name, environment: env),
                    "\(spec.slug) / \(env)")
            }
        }
    }

    func testMissingOrUnknownSlugIsKeptAndNeverCompatible() {
        for slug: ExerciseSlug? in [nil, "doesNotExist"] {
            XCTAssertEqual(ExerciseLibraryData.resolveAlternative(forSlug: slug, targetEnvironment: .homeGym), .keep)
            XCTAssertFalse(ExerciseLibraryData.isCompatibleWith(slug: slug, environment: .gym))
        }
    }

    /// Gespeicherte Vorlagen tragen nur den Key; sie muessen denselben Slug ergeben wie der Katalog-Eintrag.
    func testSlugFromStoredLocalizationKeyMatchesTheCatalogSlug() {
        XCTAssertEqual(ExerciseTemplateSpec.slug(forLocalizationKey: "exercise.name.benchpress"), "benchpress")
        for spec in ExerciseLibraryData.all {
            guard let key = spec.localizationKey else { continue }
            XCTAssertEqual(ExerciseTemplateSpec.slug(forLocalizationKey: key), spec.slug)
        }
    }
}
