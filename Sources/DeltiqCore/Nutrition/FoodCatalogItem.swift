import Foundation

/// Ein einzelner Lebensmittel-Katalogeintrag. Reiner, unveraenderlicher
/// Werttyp — kein SwiftData-Import, keine Validierung im Typ selbst
/// (Validierung lebt in den Tests/Daten; der Typ wird nur aus
/// vertrauenswuerdigen statischen Literalen in `FoodCatalogData` konstruiert).
///
/// Mengen-Einheiten (Spec 4.2):
/// - Gramm ist die Standardmengeneinheit, immer verfuegbar.
/// - Stueck nur sinnvoll, wenn `pieceWeightGrams` gesetzt ist.
/// - Milliliter nur sinnvoll, wenn `densityGramsPerMl` gesetzt ist — niemals
///   pauschal 1 ml = 1 g annehmen.
public struct FoodCatalogItem: Identifiable, Sendable, Codable {
    /// Stabiler, lesbarer Slug (z. B. `"chicken_breast_raw"`). Persistenz-
    /// relevant fuer spaetere Tasks — nicht umbenennen ohne Migration.
    public let id: String

    /// xcstrings-Lookup-Key, Format `"nutrition.food.{id}.name"`.
    public let nameKey: String

    public let category: FoodCategory

    /// Naehrwerte pro 100 g/ml. Bekannt fuer jeden Katalogeintrag; `.unknown`
    /// ist nur fuer Eintraege moeglich, die aus Open Food Facts uebernommen
    /// wurden und einzelne Werte nicht liefern (Befund OFF-01) — ein
    /// fehlender Wert wird NIE als 0 gefuehrt.
    public let kcalPer100g: KnownValue
    public let proteinPer100g: KnownValue
    public let carbsPer100g: KnownValue
    public let fatPer100g: KnownValue

    /// Optionale Default-Portionsgroesse in Gramm (z. B. fuer "1 Portion"-UI).
    public let defaultServingGrams: Double?

    /// xcstrings-Lookup-Key fuer die Bezeichnung der Default-Portion
    /// (z. B. "1 Scheibe", "1 Glas"), falls `defaultServingGrams` gesetzt ist.
    public let servingNameKey: String?

    /// Gewicht eines Stuecks in Gramm — nur bei stueckbaren Lebensmitteln
    /// (Ei, Scheibe Brot, Banane) gesetzt.
    public let pieceWeightGrams: Double?

    /// Dichte in g/ml — NUR bei echten Fluessigkeiten gesetzt (Milch, Oel,
    /// Wasser, Saft, ...). Niemals pauschal 1.0 annehmen.
    public let densityGramsPerMl: Double?

    public init(
        id: String,
        nameKey: String,
        category: FoodCategory,
        kcalPer100g: Double,
        proteinPer100g: Double,
        carbsPer100g: Double,
        fatPer100g: Double,
        defaultServingGrams: Double? = nil,
        servingNameKey: String? = nil,
        pieceWeightGrams: Double? = nil,
        densityGramsPerMl: Double? = nil
    ) {
        self.init(
            id: id,
            nameKey: nameKey,
            category: category,
            nutrientsPer100g: NutrientValues(kcal: kcalPer100g, proteinG: proteinPer100g, carbsG: carbsPer100g, fatG: fatPer100g),
            defaultServingGrams: defaultServingGrams,
            servingNameKey: servingNameKey,
            pieceWeightGrams: pieceWeightGrams,
            densityGramsPerMl: densityGramsPerMl
        )
    }

    /// OFF-01: Variante mit explizit unbekannten Werten — der Weg, auf dem
    /// online uebernommene Open-Food-Facts-Eintraege mit Luecken in Core
    /// abgebildet werden (die statischen Katalog-Literale nutzen weiterhin
    /// den Vollstaendig-Konstruktor oben).
    public init(
        id: String,
        nameKey: String,
        category: FoodCategory,
        nutrientsPer100g: NutrientValues,
        defaultServingGrams: Double? = nil,
        servingNameKey: String? = nil,
        pieceWeightGrams: Double? = nil,
        densityGramsPerMl: Double? = nil
    ) {
        self.id = id
        self.nameKey = nameKey
        self.category = category
        self.kcalPer100g = nutrientsPer100g.kcal
        self.proteinPer100g = nutrientsPer100g.proteinG
        self.carbsPer100g = nutrientsPer100g.carbsG
        self.fatPer100g = nutrientsPer100g.fatG
        self.defaultServingGrams = defaultServingGrams
        self.servingNameKey = servingNameKey
        // Review AN1-21: 0 oder weniger heisst „nicht angegeben“, sonst zaehlt „1 Stueck“ als 0 g.
        self.pieceWeightGrams = pieceWeightGrams.flatMap { $0 > 0 ? $0 : nil }
        self.densityGramsPerMl = densityGramsPerMl.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Gibt eine Kopie mit ersetzten Naehrwerten zurueck (alle anderen Felder
    /// unveraendert). Gebraucht fuer den Rueckweg `FoodCatalogEntry` →
    /// `FoodCatalogItem` mit unbekannten Werten.
    public func withNutrients(_ values: NutrientValues) -> FoodCatalogItem {
        FoodCatalogItem(
            id: id,
            nameKey: nameKey,
            category: category,
            nutrientsPer100g: values,
            defaultServingGrams: defaultServingGrams,
            servingNameKey: servingNameKey,
            pieceWeightGrams: pieceWeightGrams,
            densityGramsPerMl: densityGramsPerMl
        )
    }
}
