#if canImport(SwiftUI) && canImport(UIKit)
import XCTest
import DeltiqCore
@testable import DeltiqUI

/// Audit-Fund: `MuscleGroupDetailView` las `MuscleVolumeBucket.label` direkt
/// (bewusst hartcodiert deutsch, siehe Core-Doc-Kommentar) statt wie
/// `DashboardView` seit DEL-180 ueber den Catalog-Lookup zu gehen. Dieser
/// Test deckt die gemeinsame `localizedLabel`-Extension ab, die jetzt von
/// beiden Views genutzt wird. Keine Annahme ueber den konkreten uebersetzten
/// Text (`String(localized:bundle:)` kann in CI auf den rohen Key statt der
/// Uebersetzung zurueckfallen, siehe FoodCatalogEntryDisplayNameTests) — nur
/// dass jeder Bucket ein eigenes, nicht-leeres Label bekommt.
@available(iOS 17.0, macOS 14.0, *)
final class MuscleVolumeBucketLocalizedLabelTests: XCTestCase {
    func testAllBucketsResolveToDistinctNonEmptyLocalizedLabels() {
        let labels = MuscleVolumeBucket.allCases.map(\.localizedLabel)
        XCTAssertTrue(labels.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(labels).count, MuscleVolumeBucket.allCases.count,
                        "jeder Bucket muss ein eigenes, unterscheidbares Label liefern")
    }
}
#endif
