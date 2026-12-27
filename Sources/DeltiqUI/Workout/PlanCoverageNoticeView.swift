#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import DeltiqCore

/// Phase 4: sagt dem Nutzer, was ein Plan NICHT abdeckt - eine fehlende Muskelgruppe oder
/// ein fehlendes Grundmuster, jeweils mit Grund (kein passendes Geraet im Katalog, Einheitsdauer zu kurz,
/// Vorlage trainiert es nicht direkt). Die Testmatrix wertet so einen CONFLICT nur als "Nutzer ist
/// informiert", WEIL diese Karte ihn zeigt (`PlanConflictSurface.coverageNotice`); die Hinweise kommen
/// aus derselben Analyse (`PlanCoverageNotice`), die die Matrix bewertet. Genutzt vom Builder-Ergebnis,
/// von der Vorlagen-Vorschau und - als Hinweiszeile - von der Onboarding-Karte.
@available(iOS 17.0, macOS 14.0, *)
struct PlanCoverageNoticeView: View {
    let notices: [PlanCoverageNotice]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(String(localized: "plan.coverageNotice.title", bundle: .module), systemImage: "info.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.blue)
            ForEach(notices) { notice in
                Text("• " + Self.text(for: notice))
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    /// "<Gegenstand>: <Grund>" - Gegenstand ist der lokalisierte Muskel- bzw. Bewegungsmuster-Name.
    static func text(for notice: PlanCoverageNotice) -> String {
        let subject: String
        switch notice.subject {
        case let .muscle(muscle):
            subject = String(localized: muscle.localizedName)
        case let .pattern(pattern):
            // Erst ein String, dann LocalizationValue: ein interpolierter Literal direkt darin waere der Schluessel "plan.pattern.%@".
            let patternKey = "plan.pattern.\(pattern.rawValue)"
            subject = String(localized: String.LocalizationValue(patternKey), bundle: .module)
        }
        let key: String
        switch notice.cause {
        case .catalog:  key = "plan.coverageNotice.catalog"
        case .catalogFlagged: key = "plan.coverageNotice.catalogFlagged"
        case .time:     key = "plan.coverageNotice.time"
        case .template: key = "plan.coverageNotice.template"
        case .indirect: key = "plan.coverageNotice.indirect"
        }
        return String(format: String(localized: String.LocalizationValue(key), bundle: .module), subject)
    }
}
#endif
