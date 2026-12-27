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
            ForEach(PlanCoverageNotice.lines(notices)) { line in
                Text("• " + Self.text(for: line))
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

    /// "<Gegenstaende>: <Grund>" - die lokalisierten Muskel- bzw. Bewegungsmuster-Namen, durch Komma getrennt. Die
    /// Saetze im Katalog stimmen deshalb fuer einen wie fuer mehrere Namen.
    static func text(for line: PlanCoverageNotice.Line) -> String {
        let subjects = line.subjects.map { name(of: $0) }.joined(separator: ", ")
        let key: String
        switch line.cause {
        case .catalog:  key = "plan.coverageNotice.catalog"
        case .catalogFlagged: key = "plan.coverageNotice.catalogFlagged"
        case .time:     key = "plan.coverageNotice.time"
        case .template: key = "plan.coverageNotice.template"
        case .indirect: key = "plan.coverageNotice.indirect"
        }
        return String(format: String(localized: String.LocalizationValue(key), bundle: .module), subjects)
    }

    private static func name(of subject: PlanCoverageNotice.Subject) -> String {
        switch subject {
        case let .muscle(muscle):
            return String(localized: muscle.localizedName)
        case let .pattern(pattern):
            // Erst ein String, dann LocalizationValue: ein interpolierter Literal direkt darin waere der Schluessel "plan.pattern.%@".
            let patternKey = "plan.pattern.\(pattern.rawValue)"
            return String(localized: String.LocalizationValue(patternKey), bundle: .module)
        }
    }
}
#endif
