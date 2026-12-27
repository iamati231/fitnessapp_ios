import Foundation

/// Phase 4: WO der Nutzer eine Einschraenkung eines Plans
/// (`PlanQualityReport.limitations`) tatsaechlich sieht.
///
/// Ein CONFLICT der Testmatrix zaehlt nur dann als "Nutzer ist informiert", wenn sein
/// Befund eine Oberflaeche hat. Ein Befund OHNE Oberflaeche (`PlanQualityReport.Finding.
/// userSurface == nil`) ist kein hinnehmbarer Konflikt, sondern ein App-Defekt: die
/// Matrix wertet ihn als `invisibleConflict` (FAIL). Die Zuordnung steht hier an EINER
/// Stelle; `PlanConflictVisibilityTests` prueft sie gegen den UI-Quelltext.
public enum PlanConflictSurface: String, Sendable, CaseIterable, Hashable {
    /// `PlanBuilderView`: roter Hinweis plus gesperrte Uebernahme (`planBuilder.result.distributionConflict`).
    case builderDistributionConflict
    /// `PlanBuilderView`: Leer-Zustand statt eines Plans (`planBuilder.result.empty.*`).
    case builderEmptyState
    /// `TemplatePreviewView.equipmentStatusBanner` (Equipment unbekannt/Annahme).
    case templatePreviewEquipmentBanner
    /// `TemplatePreviewView.baselineConflictBanner` (ein kritischer Konflikt sperrt die Uebernahme).
    case templatePreviewBaselineBanner
    /// `PlanCoverageNoticeView`: Builder-Ergebnis, Vorlagen-Vorschau; auf der Onboarding-Karte
    /// als Hinweiszeile (dort fuehrt "Fertig" ohne Vorschau direkt zur Top-Empfehlung).
    case coverageNotice
}

public extension PlanQualityReport.Finding {
    /// `nil` = der Nutzer sieht diese Einschraenkung nirgends.
    var userSurface: PlanConflictSurface? {
        switch code {
        case "distributionConflict":
            return .builderDistributionConflict
        case "emptyPool":
            return .builderEmptyState
        case "equipmentUnknown":
            return .templatePreviewEquipmentBanner
        case "baselineConflict", "baselineEmptiesDay":
            return .templatePreviewBaselineBanner
        case "poolLacksMuscle", "poolLacksPattern", "timeTooShortForMuscle", "timeTooShortForPattern",
             "templateLacksMuscle", "templateIndirectOnlyMuscle", "templateLacksPattern":
            return .coverageNotice
        default:
            return nil
        }
    }
}

/// Eine nutzersichtbare Abdeckungs-Einschraenkung: "Rücken fehlt, weil ...". Reine Daten -
/// DeltiqUI rendert daraus lokalisierten Text (`PlanCoverageNoticeView`).
public struct PlanCoverageNotice: Sendable, Hashable, Identifiable {
    public enum Subject: Sendable, Hashable {
        case muscle(MuscleGroup)
        case pattern(PlanMovementPattern)

        var key: String {
            switch self {
            case let .muscle(muscle): return "muscle." + muscle.rawValue
            case let .pattern(pattern): return "pattern." + pattern.rawValue
            }
        }
    }

    public enum Cause: String, Sendable, Hashable, CaseIterable {
        /// Der Katalog hat fuer Equipment/Stufe/Baseline keine Uebung dafuer.
        case catalog
        /// Wie `catalog`, aber im Start-Check wurden Beschwerden gemeldet: die Auswahl ist dann vorsichtiger, der
        /// Hinweis darf die Luecke also nicht allein der Ausstattung zuschreiben.
        case catalogFlagged
        /// Das Zeitbudget einer Einheit reicht nicht fuer volle Abdeckung.
        case time
        /// Ein kuratierter Plan trainiert es von sich aus GAR nicht.
        case template
        /// Ein kuratierter Plan belastet es nur indirekt (Sekundaermuskel einer Mehrgelenksuebung),
        /// das Trainingsziel verlangt aber direkte Arbeit (`TrainingGoal.directlyRequiredMuscles`).
        case indirect
    }

    public let subject: Subject
    public let cause: Cause
    public var id: String { cause.rawValue + "-" + subject.key }

    /// Alle Abdeckungs-Befunde als Hinweise, in Befund-Reihenfolge, ohne Duplikate.
    public static func notices(from limitations: [PlanQualityReport.Finding]) -> [PlanCoverageNotice] {
        var seen = Set<String>()
        var result: [PlanCoverageNotice] = []
        for finding in limitations {
            guard finding.userSurface == .coverageNotice, let subject = finding.subject else { continue }
            let cause: Cause
            switch finding.code {
            case "poolLacksMuscle", "poolLacksPattern": cause = .catalog
            case "timeTooShortForMuscle", "timeTooShortForPattern": cause = .time
            case "templateIndirectOnlyMuscle": cause = .indirect
            default: cause = .template
            }
            let notice = PlanCoverageNotice(subject: subject, cause: cause)
            if seen.insert(notice.id).inserted { result.append(notice) }
        }
        return result
    }

    /// Eine Zeile der Hinweis-Karte: alle Gegenstaende mit derselben Ursache.
    public struct Line: Sendable, Hashable, Identifiable {
        public let cause: Cause
        public let subjects: [Subject]
        public var id: Cause { cause }
    }

    /// Je Ursache eine Zeile, damit sich ihr Satz nicht je Luecke wiederholt. Ursachen und Gegenstaende bleiben in
    /// der Reihenfolge der Hinweise.
    public static func lines(_ notices: [PlanCoverageNotice]) -> [Line] {
        var causes: [Cause] = []
        for notice in notices where !causes.contains(notice.cause) { causes.append(notice.cause) }
        return causes.map { cause in
            Line(cause: cause, subjects: notices.filter { $0.cause == cause }.map(\.subject))
        }
    }

    /// Builder-Ergebnis (`PlanBuilderView`) und Empfehlung im Onboarding: dieselbe Analyse wie die Testmatrix. Bei
    /// gemeldeten Beschwerden wird aus `catalog` die Ursache `catalogFlagged`.
    public static func notices(for result: PlanGenerator.Result, input: PlanGeneratorInput) -> [PlanCoverageNotice] {
        let found = notices(from: PlanQualityAnalyzer.analyze(result, input: input).limitations)
        guard input.baselineSafetyStatus == .flagged else { return found }
        return found.map { $0.cause == .catalog ? PlanCoverageNotice(subject: $0.subject, cause: .catalogFlagged) : $0 }
    }

    /// Vorlage (`TemplatePreviewView`/Onboarding-Karte): dieselbe Analyse wie die Testmatrix,
    /// auf der Auswahl, die Vorschau und Speichern gemeinsam verwenden. `goal`: das Trainingsziel des
    /// Nutzers - es entscheidet, welche Muskeln direkt trainiert sein muessen (`nil` = unbekannt).
    public static func notices(
        forResolved selection: ResolvedPlanSelection, requestedDays: Int,
        profile: UserEquipmentProfile, bands: BaselineBands?, goal: TrainingGoal? = nil
    ) -> [PlanCoverageNotice] {
        let report = PlanQualityAnalyzer.analyze(
            resolved: selection, requestedDays: requestedDays, profile: profile, bands: bands ?? .conservative,
            goal: goal
        )
        return notices(from: report.limitations)
    }
}
