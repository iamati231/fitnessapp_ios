import Foundation

/// Auf Zeit nach "Training fortsetzen": der neue Player weiss nur, was gespeichert ist.
public enum ForTimeResume {
    /// Die eingefrorene Zielzeit, `nil` = das Training laeuft noch. Sind alle Kaestchen abgehakt, gilt die
    /// gespeicherte Zeit, auch wenn die Uhr seither ueber den Deckel gelaufen ist. `storedSeconds` allein
    /// genuegt nicht: ein fehlgeschlagenes "Speichern" laesst den Wert stehen, ohne dass das Training fertig war.
    public static func finishedSeconds(
        checkedBoxes: Int,
        totalBoxes: Int,
        storedSeconds: Int?,
        elapsedSeconds: Int,
        capSeconds: Int?
    ) -> Int? {
        if totalBoxes > 0, checkedBoxes >= totalBoxes, let storedSeconds { return storedSeconds }
        if let capSeconds, elapsedSeconds >= capSeconds { return capSeconds }
        return nil
    }
}
