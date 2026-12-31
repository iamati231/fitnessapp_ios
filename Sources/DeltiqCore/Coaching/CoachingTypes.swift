import Foundation

/// Persoenlicher Kommunikations-Stil. Steuert den Tonfall, in dem
/// die App Insights, Recovery-Hinweise und Plateau-Warnungen kommuniziert.
///
///   * `.analytical` — Fakten, Zahlen, neutrales Reporting. Fuer Datenmenschen.
///   * `.motivating` — Positiv-bestaerkend. Fokussiert auf Erfolge + Erholung.
///   * `.strict` — Direkt, fordernd, unbequem. Klartext bei Plan-Abweichungen.
///
/// Persistiert als String (rawValue) auf `UserBodyProfile`, sodass Lightweight-
/// Migration der pre-DEL-100-Daten ohne Schema-Bruch funktioniert.
public enum CoachingTone: String, Codable, Sendable, CaseIterable {
    case analytical
    case motivating
    case strict

    public var label: String {
        switch self {
        case .analytical: return "Analytisch"
        case .motivating: return "Motivierend"
        case .strict:     return "Streng"
        }
    }

    public var symbol: String {
        switch self {
        case .analytical: return "chart.bar.fill"
        case .motivating: return "flame.fill"
        case .strict:     return "bolt.fill"
        }
    }

    public var blurb: String {
        switch self {
        case .analytical: return "Fakten & Daten. Neutrales Feedback zu Load und Progression."
        case .motivating: return "Positiv & bestärkend. Fokus auf Erfolge und Erholung."
        case .strict:     return "Direkt & fordernd. Klartext, wenn du vom Plan abweichst."
        }
    }
}

/// Trainings-Hauptziel fuer die Coaching-Engine UND (seit dem
/// Smart-Onboarding-Epic) fuer das Quiz-/Template-Matching
/// (`ProgramTemplate.targetGoals`, `QuizAnswers.goal`). Bis dahin gab es
/// hier zwei getrennte Enums (`TrainingGoal` + `GoalType` aus DEL-090) mit
/// einem verlustbehafteten Mapper dazwischen (`OnboardingView.mappedQuizGoal`,
/// jetzt entfernt) — konsolidiert auf dieses eine Enum.
///
/// **Abnehmen hat genau EINEN Fall: `.weightLoss`.** Eine erste Phase-2-
/// Fassung hatte zusaetzlich ein `.fatloss` (ehemals `GoalType.fatloss`)
/// als vermeintlich eigenstaendige Intensitaets-Achse angelegt — das
/// erzeugte zwei konkurrierende "Abnehmen"-Bedeutungen nebeneinander: alle
/// 20 Templates taggten `.fatloss`, aber Quiz-Auswahl/Persistenz nutzten
/// `.weightLoss`, wodurch Abnehmen-Nutzer nie einen Ziel-Matchbonus
/// bekamen. `.fatloss` wurde deshalb wieder entfernt, BEVOR es uebers
/// Quiz waehlbar war — betrifft also nur Template-Tags, nicht
/// `UserBodyProfile.trainingGoalRaw`. Trotzdem toleriert der Getter dort
/// den alten Rohwert "fatloss" (siehe Kommentar an `trainingGoal`), falls
/// ein bereits auf diesem Branch gelaufener Build ihn doch geschrieben hat.
public enum TrainingGoal: String, Codable, Sendable, CaseIterable {
    case hypertrophy
    case strength
    case hybrid
    /// Abnehmen/Fettabbau als eigenständige Coaching-Achse. Die
    /// Goal-Matrix gibt Weight-Loss-Usern andere Tages-Empfehlungen
    /// (z.B. "häng noch Cardio dran") als Aufbau-Usern ("ruh dich aus").
    /// RawValue-Stabilität: neue Cases NUR anhängen, nie umbenennen —
    /// der String persistiert in UserBodyProfile.trainingGoalRaw.
    case weightLoss
    case functional
    /// Planung-&-Trainingsbegleitung-Epic, P2.2 (docs/PLANUNG_BEGLEITUNG_AUDIT.md,
    /// Konflikt 1, ENTSCHIEDEN) als eigenständige Zielkarte — unabhängig vom
    /// optionalen Laufcoach (`cardioCoachingEnabled`/`CardioGoal`) und von
    /// reinen Laufeinheiten im Plan (`TrainingTypeKind.running`/`.cycling`,
    /// bereits bestehend). Additiv ans Ende angehängt (RawValue-Stabilität,
    /// siehe Dateikommentar oben) — KEINE Migration, bestehende
    /// `trainingGoalRaw`-Werte bleiben unverändert lesbar.
    ///
    /// Review-Korrektur nach P2.2: `label`/`blurb` nennen bewusst WEDER
    /// "Laufen" NOCH "Radfahren" — welche Ausdauerform (Laufen/Radfahren/
    /// beides, `EnduranceModality` in `PlanningContext.swift`) gilt, ist
    /// eine eigene, spätere Entscheidung (Audit §5-Zustandstabelle), die
    /// dieses Ziel nicht vorwegnehmen darf. Ebenso KEINE automatische
    /// Kopplung an den Laufcoach — dieser Fall bleibt ausdrücklich optional
    /// und getrennt.
    ///
    /// Zusätzlich: diese Zielkarte ist aktuell NUR im Core/in Tests
    /// vorhanden — `TrainingGoal.currentlySelectableInUI` (unten in dieser
    /// Datei) blendet sie bewusst aus neuen UI-Picker-Auswahlen aus, bis ein
    /// tragfähiger Ziel→Plan-Pfad existiert. Ein BEREITS gespeichertes
    /// `.endurance`-Profil (aus dem kurzen P2.2-Zwischenstand, in dem es
    /// waehlbar war) bleibt davon unberuehrt: `selectableInUI(current:)`
    /// zeigt einen solchen Bestandswert weiterhin an, siehe dortiger
    /// Kommentar — kein Auto-Rewrite auf `.hybrid`.
    case endurance

    public var label: String {
        switch self {
        case .hypertrophy: return "Muskelaufbau"
        case .strength:    return "Maximalkraft"
        case .hybrid:      return "Funktionell / Hybrid"
        case .weightLoss:  return "Abnehmen / Fettabbau"
        case .functional:  return "Funktionelle Fitness"
        case .endurance:   return "Ausdauer"
        }
    }

    public var symbol: String {
        switch self {
        case .hypertrophy: return "figure.strengthtraining.traditional"
        case .strength:    return "scalemass.fill"
        case .hybrid:      return "figure.mixed.cardio"
        case .weightLoss:  return "flame.fill"
        case .functional:  return "figure.cooldown"
        case .endurance:   return "figure.run"
        }
    }

    public var blurb: String {
        switch self {
        case .hypertrophy: return "Volumen, Pump, sichtbares Muskelwachstum."
        case .strength:    return "Maximales 1RM, niedrige Reps, schwere Hauptlifts."
        case .hybrid:      return "Kraft + Ausdauer + Mobilität — alles fließt zusammen."
        case .weightLoss:  return "Kaloriendefizit, Muskelerhalt, Alltagsbewegung."
        case .functional:  return "Alltagstaugliche Bewegungsmuster, Mobilität, kein reiner Kraft- oder Muskelfokus."
        case .endurance:   return "Aerobe Leistungsfähigkeit und Grundlagenausdauer steigern, lange ruhige Einheiten plus gezielte Tempoarbeit."
        }
    }
}

public extension TrainingGoal {
    /// Review-Korrektur nach P2.2: `.endurance` existiert im Core
    /// (RawValue-Vertrag, Katalog-Anbindung, Lokalisierung) und ist ab
    /// sofort GUELTIG, aber NOCH NICHT ueber die UI waehlbar — ein
    /// tragfaehiger Ziel→Plan-Pfad (Ausdauerform Laufen/Radfahren/beides,
    /// Laufcoach-Trennung, siehe docs/PLANUNG_BEGLEITUNG_AUDIT.md §5) ist
    /// weder implementiert noch getestet. `OnboardingView`s Coaching-Style-
    /// Schritt UND `ProfileEditorView`s Zielauswahl verwenden BEIDE diese
    /// EINE Liste statt je einer eigenen Filterbedingung, die haetten
    /// auseinanderlaufen koennen — ein Schalter an einer Stelle, sobald P3
    /// den Pfad liefert.
    ///
    /// Lebt bewusst HIER im Core statt im SwiftUI-gated
    /// `DomainEnums+Localization.swift` (frueherer Ort) — reine
    /// `CaseIterable`-Filterung ohne jede SwiftUI-Abhaengigkeit, dadurch
    /// echt auf Linux testbar statt nur syntaktisch geprueft.
    static var currentlySelectableInUI: [TrainingGoal] {
        allCases.filter { $0 != .endurance }
    }

    /// Fuer einen Picker, der einen BEREITS
    /// gespeicherten Wert anzeigen muss. Ein gespeichertes `.endurance` ist
    /// KEIN hypothetischer Fall — der Wert war im P2.2-Zwischenstand kurz
    /// waehlbar und bleibt unabhaengig davon ein gueltiger Core-/Importwert
    /// (`UserBodyProfile.trainingGoal` decodiert jeden bekannten RawValue
    /// verlustfrei, kein Auto-Rewrite auf `.hybrid`). Haengt `current` an
    /// `currentlySelectableInUI` an, wenn er dort NICHT enthalten ist —
    /// sonst zeigt ein `.menu`-Picker ohne passenden Tag-Eintrag keine
    /// sinnvolle Auswahl statt des tatsaechlich gespeicherten Werts. Neue
    /// Auswahl bleibt trotzdem gesperrt: nur der BEREITS gesetzte Wert wird
    /// ergaenzt, nicht jeder sonst gesperrte Fall pauschal freigegeben.
    static func selectableInUI(current: TrainingGoal) -> [TrainingGoal] {
        let base = currentlySelectableInUI
        return base.contains(current) ? base : base + [current]
    }
}

/// Coaching-Kontext, in dem die App eine Insight-Message ausgeben
/// will. Wird vom Caller anhand der Trainings-Analyse (DEL-099 Recovery-
/// Scores etc.) gewaehlt. RawValue wird in den Localization-Key fuer die
/// Matrix `coaching.{context}.{tone}.{goal}` eingesetzt.
public enum CoachingContext: String, Sendable {
    case restDay
    /// CNS-Score ueber Schwelle — schwere Compounds sind heute keine
    /// gute Idee.
    case cnsOverloaded
    /// Frische Bestleistung im letzten Workout.
    ///
    /// **DEL-242 — NICHT loeschen, obwohl kein Emitter existiert.** Keiner der
    /// drei Kontext-Waehler in `DashboardView` liefert diesen Case; die
    /// Auswahl passiert in `activeCoachingContext`. Es liegen aber je acht
    /// Catalog-Keys (`coaching.newPR.*` bzw. `coaching.plateauDetected.*`)
    /// dreisprachig fertig im Catalog und warten nur auf den Trigger.
    ///
    /// Wichtig: `dead_catalog_v3.py` wuerde diese Keys nach einem Loeschen
    /// NICHT als unbenutzt melden — sein Interpolations-Muster matcht nur das
    /// Praefix `coaching.`. Es gibt hier also kein Sicherheitsnetz, das den
    /// Fehler auffangen wuerde.
    ///
    /// Die Datenquelle fuer `newPR` liegt mit `PersonalRecordSync.recordPRs`
    /// bereits vor — Verdrahten ist die bessere Option als Loeschen.
    case newPR
    /// Stagnation ueber mehrere Wochen erkannt.
    ///
    /// Anders als `newPR` hat dieser Case SEHR WOHL einen
    /// Emitter — `DashboardView.activeCoachingContext` waehlt ihn (Prioritaet
    /// 3) sobald ein `cachedPlateauFinding` vorliegt, gesteuert ueber
    /// `@AppStorage("pref_plateau_detection_enabled")` (Default: an). Der
    /// fehlende Audit-Netz-Hinweis von `newPR` gilt hier trotzdem weiter:
    /// `dead_catalog_v3.py` matcht nur das Praefix `coaching.`, erkennt also
    /// auch diese Catalog-Keys nicht als in Gebrauch.
    case plateauDetected

    // MARK: - DEL-206 Goal-Based Daily Coaching (Matrix-Kontexte)
    //
    // Tagesaktuelle Empfehlungen, die den Workout-State (heute/gestern)
    // mit dem TrainingGoal kreuzen. Goal-Matrix-Keys wie die P1-Warnungen:
    // `coaching.{context}.{tone}.{goal}` — ein Kraft-Morgen löst bei
    // Weight-Loss "häng Cardio dran" aus, bei Muscle-Gain "ruh dich aus".

    /// Heute vor 13:00 bereits ein Kraft-Workout abgeschlossen.
    case morningStrengthDone
    /// Heute vor 13:00 bereits ein reines Cardio-Workout abgeschlossen.
    case morningCardioDone
    /// Gestern hohes Volumen (>= 20 Sätze oder > 90 Min) — Recovery-Tag.
    case highFatigueYesterday

    // MARK: - DEL-167 Soft-Coaching (Plauder-Modus)
    //
    // Sekundäre Prioritätsstufe — werden nur ausgewertet, wenn KEINE der
    // P1-Warnungen oben greift. Liefern wohlwollende, kontextuelle
    // Kommentare zum jüngsten Training. Catalog-Keys folgen dem Schema
    // `coaching.soft.{context}.{tone}` (ohne Goal-Achse, weil die Soft-
    // Insights goal-agnostisch sind).

    /// Gestrige Session hatte eine signifikante Cardio-Distanz.
    case postCardio
    /// Gestrige Session hatte ein hohes Strength-Volumen.
    case postVolume
    /// Hohe Trainings-Frequenz in den letzten 7 Tagen (Konsistenz-Streak).
    case streak
    /// Heute steht ein geplantes (kein Rest-)Training an.
    case planPreview
    /// Länger nicht trainiert — sanfter Wiedereinstiegs-Hinweis.
    case reEntry

    /// Gestern trainiert (BELIEBIGE reale Session, auch spontane
    /// Workouts unterhalb der postVolume-/postCardio-Schwellen). Schließt
    /// die Lücke "User trainierte gestern moderat, Coach tut als wäre
    /// nichts gewesen und ruft den Plan-Tag aus". Rangiert vor planPreview.
    case trainedYesterday

    /// Länger als 30 Tage kein CSV-Export erstellt (oder noch nie,
    /// obwohl der User schon eine Weile trainiert). Niedrigste Priorität —
    /// nur P2-Fallback, wenn keine der Trainings-Insights greift. Catalog
    /// folgt dem gleichen Soft-Schema `coaching.soft.backupOverdue.{tone}`.
    case backupOverdue

    /// Overreaching-Muster erkannt — drei Wochen steigende
    /// Trainings-Last (>= +20%) PLUS mindestens zwei subjektiv harte
    /// Sessions (Feeling >= 4) in den letzten 14 Tagen. Höchste Soft-
    /// Priorität: eine Deload-Empfehlung ist gesundheitsrelevanter als
    /// jedes Post-Workout-Kompliment. Entscheidung via `DeloadAdvisor`.
    case deloadRecommended

    // MARK: - DEL-198 Coach-Ausbau (mehr Dialog-Anlässe)

    /// Die letzte VOLLE Trainingswoche war die volumenstärkste der
    /// gesamten Historie (>= 4 Wochen Daten). Positiver Meilenstein —
    /// rangiert vor den generischen Post-Workout-Komplimenten.
    case volumeRecord

    /// Letzte Körpermessung > 14 Tage her, obwohl der User das Feature
    /// aktiv nutzt (>= 2 Messungen vorhanden). Sanfter Mess-Reminder.
    case measurementOverdue
    /// User trackt aktiv Wasser (Einträge in den letzten 7 Tagen), hat
    /// gestern aber < 1,5 l geloggt. Sanfter Hydrations-Hinweis.
    case hydrationLow
}

public extension CoachingContext {
    /// Duerfen die `.hybrid`-Texte einspringen, wenn es fuer `goal` keinen eigenen gibt?
    ///
    /// Nicht fuer `.endurance`: die Texte schreiben Krafttraining vor. Bei `.functional` nicht nach einer
    /// Morgeneinheit, denn genau diese Texte sprechen vom Hybrid-Ziel (Review OB-04). Die Hinweise zu Ruhetag,
    /// Ueberlastung und Plateau sind zielneutral und bleiben.
    func fallsBackToHybridTexts(for goal: TrainingGoal) -> Bool {
        switch goal {
        case .endurance: return false
        case .functional: return self != .morningStrengthDone && self != .morningCardioDone
        case .hybrid, .strength, .hypertrophy, .weightLoss: return true
        }
    }
}
