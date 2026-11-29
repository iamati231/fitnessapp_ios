#if canImport(SwiftData)
import XCTest
@testable import DeltiqData
import DeltiqCore

/// Audit-Fund: alle 3 Custom-Erstellungsstellen (DayEditorView.addCustomExercise,
/// ActiveWorkoutView.addAdHocCustomExercise, ExerciseLibraryEditorSheet) riefen
/// nur `ExerciseTemplate(name:equipment:primaryMuscle:isCustom:isSystemCompound:)`
/// auf und bekamen dadurch immer die Isolations-Init-Defaults (0.35/0.35/0.25/
/// 0.20/0.30/.medium), unabhaengig vom gewaehlten isSystemCompound-Flag.
final class ExerciseTemplateCustomLoadFactorsTests: XCTestCase {

    private func makeCustomTemplate(isCompound: Bool) -> ExerciseTemplate {
        let loadFactors = ExerciseTemplate.customLoadFactors(isCompound: isCompound)
        return ExerciseTemplate(
            name: "Test-Uebung",
            equipment: .barbell,
            primaryMuscle: .back,
            isCustom: true,
            isSystemCompound: isCompound,
            systemicFatigueFactor: loadFactors.systemicFatigueFactor,
            localMuscleDamageFactor: loadFactors.localMuscleDamageFactor,
            cnsDemandFactor: loadFactors.cnsDemandFactor,
            axialLoadFactor: loadFactors.axialLoadFactor,
            technicalComplexityFactor: loadFactors.technicalComplexityFactor,
            recoveryClass: loadFactors.recoveryClass
        )
    }

    func testCustomCompoundExerciseGetsHigherLoadFactorsThanIsolation() {
        let compound = makeCustomTemplate(isCompound: true)
        let isolation = makeCustomTemplate(isCompound: false)

        XCTAssertGreaterThan(compound.axialLoadFactor, isolation.axialLoadFactor)
        XCTAssertGreaterThan(compound.cnsDemandFactor, isolation.cnsDemandFactor)
        // Isolation-Zweig bleibt unveraendert bei den bisherigen Init-Defaults.
        XCTAssertEqual(isolation.axialLoadFactor, 0.20)
        XCTAssertEqual(isolation.cnsDemandFactor, 0.25)
    }
}
#endif
