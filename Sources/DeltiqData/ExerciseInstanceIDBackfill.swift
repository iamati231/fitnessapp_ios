#if canImport(SwiftData)
import Foundation
import SwiftData

public enum ExerciseInstanceIDBackfill {

    /// - Returns: Anzahl der nachgetragenen Zeilen.
    @MainActor
    @discardableResult
    public static func runIfNeeded(in context: ModelContext) -> Int {
        0
    }
}
#endif
