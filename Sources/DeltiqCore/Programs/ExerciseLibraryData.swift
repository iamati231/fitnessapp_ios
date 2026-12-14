import Foundation

/// Seed library of exercise templates. `LibrarySeeder` (in `DeltiqData`) reads
/// this list on first app launch and writes one `ExerciseTemplate` row per spec.
///
/// Idempotency: the seeder checks for existing rows before inserting, so editing
/// this list does NOT auto-update existing installs. New entries are picked up;
/// modified or removed entries require a manual user library reset.
public enum ExerciseLibraryData {

    /// Primaerer Lookup: Slug -> Spec. Tabellen, die Uebungen aufeinander abbilden (`alternatives`,
    /// `ReviewedSubstitutionCatalog`), sind nach Slug geschluesselt und ueberleben so jede Umbenennung.
    /// `uniquingKeysWith` bewusst defensiv: ein Konflikt soll nie abstuerzen (`ExerciseSlugTests` prueft Eindeutigkeit).
    public static let bySlug: [ExerciseSlug: ExerciseTemplateSpec] = Dictionary(
        all.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })

    /// Lookup fuer Aufrufer, die nur einen Namen halten (gespeicherte Plan-/Log-Zeilen, UI, Suche), inkl. der alten
    /// deutschen Namen aus `ExerciseLegacyNames`. Defensiv wie `bySlug`.
    public static let byName: [String: ExerciseTemplateSpec] = {
        var map = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        for (legacy, canonical) in ExerciseLegacyNames.canonicalByLegacyName {
            if let spec = map[canonical] { map[legacy] = spec }
        }
        return map
    }()

    public static let all: [ExerciseTemplateSpec] = [
        // ── BARBELL · CHEST ────────────────────────────────────────────────
        // Bench Press = klassischer Compound, hoher Brust-Schaden +
        // moderater systemic Hit (kein axialer Loading-Stress wie Squat).
        ExerciseTemplateSpec(name: "Bench Press",                     equipment: .barbell, primaryMuscle: .chest,      isSystemCompound: true,
                             systemicFatigueFactor: 0.55, localMuscleDamageFactor: 0.60, cnsDemandFactor: 0.55, axialLoadFactor: 0.20, technicalComplexityFactor: 0.50, recoveryClass: .high,
                             localizationKey: "exercise.name.benchpress",
                             equipmentRequirement: .all([.item(.barbell), .any([.item(.flatBench), .item(.adjustableBench)])])),
        ExerciseTemplateSpec(name: "Incline Bench Press",           equipment: .barbell, primaryMuscle: .chest, localizationKey: "exercise.name.inclineBenchPress",
                             equipmentRequirement: .all([.item(.barbell), .item(.adjustableBench)])),
        ExerciseTemplateSpec(name: "Decline Bench Press",           equipment: .barbell, primaryMuscle: .chest, localizationKey: "exercise.name.declineBenchPress",
                             equipmentRequirement: .all([.item(.barbell), .item(.adjustableBench)])),
        ExerciseTemplateSpec(name: "Close-Grip Bench Press",          equipment: .barbell, primaryMuscle: .triceps, localizationKey: "exercise.name.closeGripBenchPress",
                             equipmentRequirement: .all([.item(.barbell), .any([.item(.flatBench), .item(.adjustableBench)])])),

        // ── BARBELL · BACK ─────────────────────────────────────────────────
        // Deadlift = systemic-king. Hoechste Axial-Load aller Lifts.
        ExerciseTemplateSpec(name: "Conventional Deadlift",            equipment: .barbell, primaryMuscle: .back,       difficultyLevel: .advanced, isSystemCompound: true,
                             systemicFatigueFactor: 0.95, localMuscleDamageFactor: 0.75, cnsDemandFactor: 0.95, axialLoadFactor: 1.00, technicalComplexityFactor: 0.80, recoveryClass: .extreme,
                             localizationKey: "exercise.name.deadlift",
                             equipmentRequirement: .item(.barbell),
                             movementPattern: .hipHinge),
        ExerciseTemplateSpec(name: "Sumo Deadlift",                    equipment: .barbell, primaryMuscle: .hamstrings, difficultyLevel: .advanced,
                             systemicFatigueFactor: 0.90, localMuscleDamageFactor: 0.75, cnsDemandFactor: 0.90, axialLoadFactor: 0.95, technicalComplexityFactor: 0.75, recoveryClass: .extreme,
                             localizationKey: "exercise.name.sumoDeadlift",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Bent-Over Row",            equipment: .barbell, primaryMuscle: .back,       isSystemCompound: true,
                             localizationKey: "exercise.name.barbellrow",
                             equipmentRequirement: .item(.barbell),
                             movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Pendlay Row",                      equipment: .barbell, primaryMuscle: .back, localizationKey: "exercise.name.pendlayRow",
                             equipmentRequirement: .item(.barbell),
                             movementPattern: .horizontalPull),
        // Kein Datensatz-GIF zeigt tatsaechlich einen T-Bar-Row
        // mit Landmine (bisheriger Override 0606.gif war eine Hebelmaschine,
        // vom User per Gegenbeispiel bestaetigt falsch). "Barbell Bent-Over Row"
        // (Zeile 49, equipmentRequirement .item(.barbell), kein Landmine-
        // Zusatz) deckt dieselbe Bewegung+Equipment-Klasse fuer JEDEN Nutzer
        // ab, der T-Bar Rudern bisher erfuellen konnte (dessen Anforderung
        // ist eine echte Obermenge: Barbell UND Landmine) — keine Luecke in
        // der Plan-Abdeckung. Nicht als Alternative-Map-Ziel referenziert
        // (einzige Fundstelle ausserhalb dieser Spec-Zeile: der Kommentar in
        // PlanGenerator.swift).
        ExerciseTemplateSpec(name: "T-Bar Row",                        equipment: .barbell, primaryMuscle: .back, localizationKey: "exercise.name.tBarRow",
                             equipmentRequirement: .all([.item(.barbell), .item(.landmine)]),
                             movementPattern: .horizontalPull,
                             isDeactivated: true),

        // ── BARBELL · SHOULDERS ────────────────────────────────────────────
        // Overhead Press = moderater Compound mit axialer Komponente
        // (vertikale Kette), aber leichter als Squat/DL.
        ExerciseTemplateSpec(name: "Standing Overhead Press",         equipment: .barbell, primaryMuscle: .shoulders,  isSystemCompound: true,
                             systemicFatigueFactor: 0.60, localMuscleDamageFactor: 0.55, cnsDemandFactor: 0.55, axialLoadFactor: 0.55, technicalComplexityFactor: 0.55, recoveryClass: .high,
                             localizationKey: "exercise.name.overheadpress",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Behind-the-Neck Press",           equipment: .barbell, primaryMuscle: .shoulders,  difficultyLevel: .advanced, localizationKey: "exercise.name.behindNeckPress",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Shrug",              equipment: .barbell, primaryMuscle: .shoulders,  difficultyLevel: .beginner, localizationKey: "exercise.name.barbellShrug",
                             equipmentRequirement: .item(.barbell)),

        // ── BARBELL · LEGS ─────────────────────────────────────────────────
        // Back Squat = grosser Compound, fast so systemic wie Deadlift.
        ExerciseTemplateSpec(name: "Back Squat",                       equipment: .barbell, primaryMuscle: .quads,      isSystemCompound: true,
                             systemicFatigueFactor: 0.90, localMuscleDamageFactor: 0.80, cnsDemandFactor: 0.85, axialLoadFactor: 0.95, technicalComplexityFactor: 0.75, recoveryClass: .extreme,
                             localizationKey: "exercise.name.squat",
                             // Audit Worked Example "Barbell Squat": Langhantel
                             // ALLEIN reicht nicht — ohne Rack/Sicherheitsablage
                             // ist das Gewicht nicht sicher aufnehmbar/absetzbar.
                             equipmentRequirement: .all([.item(.barbell), .item(.rack)])),
        ExerciseTemplateSpec(name: "Front Squat",                      equipment: .barbell, primaryMuscle: .quads,      difficultyLevel: .advanced,
                             systemicFatigueFactor: 0.85, localMuscleDamageFactor: 0.80, cnsDemandFactor: 0.80, axialLoadFactor: 0.90, technicalComplexityFactor: 0.80, recoveryClass: .high,
                             localizationKey: "exercise.name.frontSquat",
                             equipmentRequirement: .all([.item(.barbell), .item(.rack)])),
        ExerciseTemplateSpec(name: "Zercher Squat",                    equipment: .barbell, primaryMuscle: .quads,      difficultyLevel: .advanced, localizationKey: "exercise.name.zercherSquat",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Romanian Deadlift",               equipment: .barbell, primaryMuscle: .hamstrings,
                             systemicFatigueFactor: 0.75, localMuscleDamageFactor: 0.80, cnsDemandFactor: 0.65, axialLoadFactor: 0.80, technicalComplexityFactor: 0.65, recoveryClass: .high,
                             localizationKey: "exercise.name.romanianDeadlift",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Lunges",                   equipment: .barbell, primaryMuscle: .quads, localizationKey: "exercise.name.barbellLunge",
                             equipmentRequirement: .all([.item(.barbell), .item(.rack)])),
        ExerciseTemplateSpec(name: "Good Morning",                     equipment: .barbell, primaryMuscle: .hamstrings, difficultyLevel: .advanced, localizationKey: "exercise.name.goodMorning",
                             equipmentRequirement: .all([.item(.barbell), .item(.rack)])),
        ExerciseTemplateSpec(name: "Barbell Standing Calf Raise",      equipment: .barbell, primaryMuscle: .calves, localizationKey: "exercise.name.barbellStandingCalfRaise",
                             equipmentRequirement: .all([.item(.barbell), .item(.rack)])),

        // ── BARBELL · ARMS ─────────────────────────────────────────────────
        // Curls = klassische Isolation. Sehr niedrige systemic-/CNS-
        // Last, kein axialer Belastung. Lokale Belastung etwas hoeher (Bizeps-
        // DOMS), aber im Vergleich zu Compounds ist alles trivial.
        ExerciseTemplateSpec(name: "Barbell Curl",                      equipment: .barbell, primaryMuscle: .biceps,
                             systemicFatigueFactor: 0.15, localMuscleDamageFactor: 0.35, cnsDemandFactor: 0.10, axialLoadFactor: 0.00, technicalComplexityFactor: 0.15, recoveryClass: .low,
                             localizationKey: "exercise.name.barbellCurl",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Reverse Curl",                     equipment: .barbell, primaryMuscle: .biceps, localizationKey: "exercise.name.reverseCurl",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Skull Crusher",                    equipment: .barbell, primaryMuscle: .triceps, localizationKey: "exercise.name.skullCrusher",
                             equipmentRequirement: .all([.item(.barbell), .any([.item(.flatBench), .item(.adjustableBench)])])),

        // ── DUMBBELL · CHEST ───────────────────────────────────────────────
        ExerciseTemplateSpec(name: "Dumbbell Bench Press",              equipment: .dumbbell, primaryMuscle: .chest, localizationKey: "exercise.name.dumbbellBenchPress",
                             equipmentRequirement: .all([.item(.dumbbell, minimumCount: 2), .any([.item(.flatBench), .item(.adjustableBench)])])),
        // Audit Worked Example "Incline DB Press": zwei passende Kurzhanteln
        // UND eine verstellbare Bank — eine Flachbank reicht fuer "aufwaerts"
        // nicht aus.
        ExerciseTemplateSpec(name: "Dumbbell Incline Bench Press", equipment: .dumbbell, primaryMuscle: .chest, localizationKey: "exercise.name.dumbbellInclineBenchPress",
                             equipmentRequirement: .all([.item(.dumbbell, minimumCount: 2), .item(.adjustableBench)])),
        ExerciseTemplateSpec(name: "Dumbbell Flat Fly",                equipment: .dumbbell, primaryMuscle: .chest,      difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellFlyFlat",
                             equipmentRequirement: .all([.item(.dumbbell, minimumCount: 2), .any([.item(.flatBench), .item(.adjustableBench)])])),
        ExerciseTemplateSpec(name: "Dumbbell Incline Fly",            equipment: .dumbbell, primaryMuscle: .chest,      difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellFlyIncline",
                             equipmentRequirement: .all([.item(.dumbbell, minimumCount: 2), .item(.adjustableBench)])),

        // ── DUMBBELL · BACK ────────────────────────────────────────────────
        ExerciseTemplateSpec(name: "Dumbbell One-Arm Row",               equipment: .dumbbell, primaryMuscle: .back, localizationKey: "exercise.name.dumbbellRowOneArm",
                             equipmentRequirement: .all([.item(.dumbbell), .any([.item(.flatBench), .item(.adjustableBench)])]),
                             movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Chest-Supported Dumbbell Row",     equipment: .dumbbell, primaryMuscle: .back, localizationKey: "exercise.name.chestSupportedRowDB",
                             equipmentRequirement: .all([.item(.dumbbell, minimumCount: 2), .item(.adjustableBench)]),
                             movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Dumbbell Bent-Over Row",             equipment: .dumbbell, primaryMuscle: .back, localizationKey: "exercise.name.dumbbellBentOverRow",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2),
                             movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Dumbbell Pullover",                  equipment: .dumbbell, primaryMuscle: .back, localizationKey: "exercise.name.dumbbellPullover",
                             equipmentRequirement: .all([.item(.dumbbell), .any([.item(.flatBench), .item(.adjustableBench)])])),

        // ── DUMBBELL · SHOULDERS ───────────────────────────────────────────
        ExerciseTemplateSpec(name: "Dumbbell Shoulder Press",           equipment: .dumbbell, primaryMuscle: .shoulders, localizationKey: "exercise.name.dumbbellShoulderPress",
                             equipmentRequirement: .item(.dumbbell)),
        // README 2.9 Phase 6: gedaempfte KH-Variante des barbell "Push Press"
        // fuer crossfitWeighted "EMOM Ganzkörper" - dieselbe Explosiv-aus-den-
        // Beinen-Mechanik, nur mit Kurzhanteln statt Langhantel.
        ExerciseTemplateSpec(name: "Dumbbell Push Press",              equipment: .dumbbell, primaryMuscle: .shoulders,  difficultyLevel: .advanced, localizationKey: "exercise.name.dumbbellPushPress",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Lateral Raise",                    equipment: .dumbbell, primaryMuscle: .shoulders,  difficultyLevel: .beginner, localizationKey: "exercise.name.lateralRaise",
                             equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Front Raise",                      equipment: .dumbbell, primaryMuscle: .shoulders,  difficultyLevel: .beginner, localizationKey: "exercise.name.frontRaise",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Dumbbell Reverse Fly",             equipment: .dumbbell, primaryMuscle: .shoulders,  difficultyLevel: .beginner, localizationKey: "exercise.name.reverseFlyDB",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Dumbbell Shrug",                     equipment: .dumbbell, primaryMuscle: .shoulders,  difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellShrug",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),

        // ── DUMBBELL · LEGS ────────────────────────────────────────────────
        // Audit Worked Example "Goblet Squat": Kettlebell ODER Kurzhantel
        // reicht jeweils allein — keine zusaetzliche Bank/Rack-Anforderung.
        ExerciseTemplateSpec(name: "Goblet Squat",                     equipment: .dumbbell, primaryMuscle: .quads,      difficultyLevel: .beginner, localizationKey: "exercise.name.gobletSquat",
                             equipmentRequirement: .any([.item(.kettlebell), .item(.dumbbell)])),
        ExerciseTemplateSpec(name: "Dumbbell Lunges",                    equipment: .dumbbell, primaryMuscle: .quads, localizationKey: "exercise.name.dumbbellLunge",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Dumbbell Bulgarian Split Squat",   equipment: .dumbbell, primaryMuscle: .quads, localizationKey: "exercise.name.bulgarianSplitSquatDB",
                             equipmentRequirement: .all([.item(.dumbbell), .any([.item(.flatBench), .item(.adjustableBench)])])),
        ExerciseTemplateSpec(name: "Dumbbell Romanian Deadlift",              equipment: .dumbbell, primaryMuscle: .hamstrings, localizationKey: "exercise.name.dumbbellRDL",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        // README 2.9 Phase 6: KH-Pendant zum barbell "Kreuzheben (konven-
        // tionell)" (primaryMuscle .back, gleiche Konvention) - fuer
        // crossfitWeighted "Grundlagen-AMRAP", zugaenglicher als die
        // Langhantel-Variante.
        ExerciseTemplateSpec(name: "Dumbbell Deadlift",                equipment: .dumbbell, primaryMuscle: .back,       difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellDeadlift",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2),
                             movementPattern: .hipHinge),
        ExerciseTemplateSpec(name: "Dumbbell Step-Up",                 equipment: .dumbbell, primaryMuscle: .quads,      difficultyLevel: .beginner, localizationKey: "exercise.name.stepUpDB",
                             equipmentRequirement: .all([.item(.dumbbell, minimumCount: 2), .any([.item(.flatBench), .item(.adjustableBench)])])),
        // README 2.9 Phase 6: Kniebeuge-in-Drueck-Kombolift (crossfitWeighted
        // "Auf Zeit: Thruster & Burpees") - genug systemic/CNS-Last fuer
        // explizite DEL-098-Faktoren wie andere grosse Compounds. KEIN
        // isSystemCompound trotzdem - das Flag ist laut
        // testSystemCompoundsAreBarbellLiftsOnly ausschliesslich fuer
        // Langhantel-Lifts reserviert (aendert die Progressions-
        // Schrittweite), ein Dumbbell-Thruster faellt nicht darunter.
        ExerciseTemplateSpec(name: "Dumbbell Thruster",                equipment: .dumbbell, primaryMuscle: .quads,      difficultyLevel: .intermediate,
                             systemicFatigueFactor: 0.70, localMuscleDamageFactor: 0.60, cnsDemandFactor: 0.65, axialLoadFactor: 0.45, technicalComplexityFactor: 0.55, recoveryClass: .high,
                             localizationKey: "exercise.name.dumbbellThruster",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),

        // ── DUMBBELL · ARMS ────────────────────────────────────────────────
        // Isolations-Curls = niedrige Recovery-Klasse.
        ExerciseTemplateSpec(name: "Dumbbell Curl",                             equipment: .dumbbell, primaryMuscle: .biceps,     difficultyLevel: .beginner,
                             systemicFatigueFactor: 0.15, localMuscleDamageFactor: 0.35, cnsDemandFactor: 0.10, axialLoadFactor: 0.00, technicalComplexityFactor: 0.15, recoveryClass: .low,
                             localizationKey: "exercise.name.bicepcurl",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Hammer Curl",                      equipment: .dumbbell, primaryMuscle: .biceps,     difficultyLevel: .beginner,
                             systemicFatigueFactor: 0.15, localMuscleDamageFactor: 0.35, cnsDemandFactor: 0.10, axialLoadFactor: 0.00, technicalComplexityFactor: 0.15, recoveryClass: .low,
                             localizationKey: "exercise.name.hammerCurl",
                             equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Incline Dumbbell Curl",                equipment: .dumbbell, primaryMuscle: .biceps, localizationKey: "exercise.name.inclineDumbbellCurl",
                             equipmentRequirement: .all([.item(.dumbbell), .item(.adjustableBench)])),
        ExerciseTemplateSpec(name: "Concentration Curl",                    equipment: .dumbbell, primaryMuscle: .biceps,     difficultyLevel: .beginner, localizationKey: "exercise.name.concentrationCurl",
                             equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Dumbbell Triceps Kickback",        equipment: .dumbbell, primaryMuscle: .triceps, localizationKey: "exercise.name.dumbbellTricepKickback",
                             equipmentRequirement: .item(.dumbbell)),

        // ── BODYWEIGHT · UPPER ─────────────────────────────────────────────
        // Pull-Ups = mittlerer Compound, kein axialer Loading-Stress
        // (Last haengt am Griff statt auf der Wirbelsaeule).
        // Audit Worked Example "Pull-ups": `equipment: .bodyweight` klassifiziert
        // die Uebung (keine Zusatzlast), sagt aber nichts ueber die benoetigte
        // Klimmzugstange aus — genau die Luecke, die `equipmentRequirement`
        // zusaetzlich zum groben `equipment`-Feld schliesst. Bewusst NUR die
        // Stange — keine erfundene "sichere Aufhaengung/Ringe"-Alternative
        // (Audit-Vorgabe).
        ExerciseTemplateSpec(name: "Wide-Grip Pull-Up",               equipment: .bodyweight, primaryMuscle: .back,
                             systemicFatigueFactor: 0.50, localMuscleDamageFactor: 0.65, cnsDemandFactor: 0.45, axialLoadFactor: 0.10, technicalComplexityFactor: 0.45, recoveryClass: .medium,
                             localizationKey: "exercise.name.widePullup",
                             equipmentRequirement: .item(.pullUpBar),
                             baselineMinBand: .low,
                             movementPattern: .verticalPull),
        ExerciseTemplateSpec(name: "Chin-Up",                         equipment: .bodyweight, primaryMuscle: .back,
                             systemicFatigueFactor: 0.50, localMuscleDamageFactor: 0.65, cnsDemandFactor: 0.45, axialLoadFactor: 0.10, technicalComplexityFactor: 0.45, recoveryClass: .medium,
                             localizationKey: "exercise.name.pullup",
                             equipmentRequirement: .item(.pullUpBar),
                             baselineMinBand: .low,
                             movementPattern: .verticalPull),
        ExerciseTemplateSpec(name: "Pull-Up",                          equipment: .bodyweight, primaryMuscle: .back,
                             systemicFatigueFactor: 0.50, localMuscleDamageFactor: 0.65, cnsDemandFactor: 0.45, axialLoadFactor: 0.10, technicalComplexityFactor: 0.45, recoveryClass: .medium,
                             localizationKey: "exercise.name.pullupStandard",
                             equipmentRequirement: .item(.pullUpBar),
                             baselineMinBand: .low,
                             movementPattern: .verticalPull),
        ExerciseTemplateSpec(name: "Australian Pull-Up",               equipment: .bodyweight, primaryMuscle: .back, localizationKey: "exercise.name.australianPullup",
                             equipmentRequirement: .item(.pullUpBar),
                             movementPattern: .horizontalPull),
        // shortcut: Türrahmen fehlt als EquipmentItem; .pullUpBar signalisiert "braucht Fixpunkt"
        ExerciseTemplateSpec(name: "Towel Row (Doorframe)",           equipment: .bodyweight, primaryMuscle: .back,      difficultyLevel: .beginner, localizationKey: "exercise.name.towelRowDoorframe",
                             equipmentRequirement: .item(.pullUpBar),
                             movementPattern: .horizontalPull,
                             isImprovised: true),
        ExerciseTemplateSpec(name: "Push-Up",                         equipment: .bodyweight, primaryMuscle: .chest,     difficultyLevel: .beginner, localizationKey: "exercise.name.pushup",
                             equipmentRequirement: .all([]),
                             baselineMinBand: .low),
        ExerciseTemplateSpec(name: "Knee Push-Up",                    equipment: .bodyweight, primaryMuscle: .chest,     difficultyLevel: .beginner, localizationKey: "exercise.name.kneePushup",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Diamond Push-Up",                 equipment: .bodyweight, primaryMuscle: .triceps, localizationKey: "exercise.name.diamondPushup",
                             equipmentRequirement: .all([]),
                             baselineMinBand: .moderate),
        ExerciseTemplateSpec(name: "Wide Push-Up",                    equipment: .bodyweight, primaryMuscle: .chest, localizationKey: "exercise.name.widePushup",
                             equipmentRequirement: .all([]),
                             baselineMinBand: .low),
        // shortcut: Dip-Stangen fehlen als EquipmentItem; .pullUpBar signalisiert "braucht Haltevorrichtung"
        ExerciseTemplateSpec(name: "Chest Dips",                       equipment: .bodyweight, primaryMuscle: .chest, localizationKey: "exercise.name.chestDip",
                             equipmentRequirement: .item(.pullUpBar)),
        ExerciseTemplateSpec(name: "Triceps Dips",                     equipment: .bodyweight, primaryMuscle: .triceps, localizationKey: "exercise.name.tricepDip",
                             equipmentRequirement: .item(.pullUpBar)),
        ExerciseTemplateSpec(name: "Handstand Push-Up",               equipment: .bodyweight, primaryMuscle: .shoulders, difficultyLevel: .advanced, localizationKey: "exercise.name.handstandPushup",
                             equipmentRequirement: .all([])),


        // ── BODYWEIGHT · LOWER ─────────────────────────────────────────────
        ExerciseTemplateSpec(name: "Jump Squat",                       equipment: .bodyweight, primaryMuscle: .quads, localizationKey: "exercise.name.jumpSquat",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Bodyweight Lunges",                equipment: .bodyweight, primaryMuscle: .quads,     difficultyLevel: .beginner, localizationKey: "exercise.name.bodyweightLunge",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Jumping Lunges",                   equipment: .bodyweight, primaryMuscle: .quads, localizationKey: "exercise.name.jumpingLunges",
                             equipmentRequirement: .all([])),

        // Wall Sit = isometrische Quad-Belastung. Lokales DOMS hoch,
        // CNS / systemic eher niedrig (kein Bewegungsablauf, keine schweren
        // Lasten).
        // Beste BW-Quad-Isolation — als Substitute fuer Beinstrecker (Maschine).
        ExerciseTemplateSpec(name: "Sissy Squat",                      equipment: .bodyweight, primaryMuscle: .quads,     difficultyLevel: .advanced, localizationKey: "exercise.name.sissySquat",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Glute Bridge",                     equipment: .bodyweight, primaryMuscle: .glutes,    difficultyLevel: .beginner, localizationKey: "exercise.name.gluteBridge",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Bodyweight Calf Raise",            equipment: .bodyweight, primaryMuscle: .calves,    difficultyLevel: .beginner, localizationKey: "exercise.name.bodyweightCalfRaise",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Bodyweight Squat",                 equipment: .bodyweight, primaryMuscle: .quads,     difficultyLevel: .beginner, localizationKey: "exercise.name.bodyweightSquat",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Pike Push-up",                     equipment: .bodyweight, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.pikePushup",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Bodyweight Hip Thrust",            equipment: .bodyweight, primaryMuscle: .glutes,    difficultyLevel: .beginner, localizationKey: "exercise.name.bodyweightHipThrust",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Lying Leg Raise",                  equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner, localizationKey: "exercise.name.lyingLegRaise",
                             equipmentRequirement: .all([])),
        // Issue #314 (PR-#316-Review, Nachbesserung): Reaktiviert -- "Glute-Ham Raise (Bodyweight)"
        // verlangt die Spezialitaet `.gluteHamRaiseMachine` (nicht equipment-kompatibel zur
        // Originaluebung) UND hat noch kein GIF (pending_license). Beide Bedingungen fuer eine
        // Deaktivierung (vollstaendig verfuegbarer UND equipment-kompatibler Ersatz) sind nicht
        // erfuellt -- Nutzer behalten "Nordic Curls" bis der Ersatz tatsaechlich bereitsteht.
        ExerciseTemplateSpec(name: "Nordic Curls",                     equipment: .bodyweight, primaryMuscle: .hamstrings, difficultyLevel: .advanced, localizationKey: "exercise.name.nordicCurls",
                             // shortcut: .pullUpBar als Proxy für "Fußfixierung" — kein passenderes EquipmentItem vorhanden
                             equipmentRequirement: .item(.pullUpBar)),
        // Ersatz fuer Nordic Curls -- Datensatz-ID 3193 "glute-ham raise" (Bodyweight,
        // Hamstrings), in Kraft-/Reha-Literatur die anerkannte Alternative ohne Nordic-Curl-
        // spezifisches Geraet. Eigene Identitaet (keine GIF-Zuordnung der alten Uebung).
        // Eigenes `.gluteHamRaiseMachine` statt des vorherigen
        // `.machineStation`-Proxys -- eine beliebige Maschine (Beinpresse/Kabelzug) deckt
        // die noetige Fussfixierung einer echten GHD-Bank nicht ab.
        // Bodyweight (kein axialer/systemic Load wie ein Hip-Hinge-Lift), aber
        // berüchtigt fuer extreme exzentrische Hamstring-Belastung (hoher localMuscleDamage,
        // .advanced wegen Technik/Balance ueber die volle exzentrische Phase) -- kalibriert
        // zwischen Klimmzuege (0.65 local/.medium) und Front Squat (0.80 local/.high).
        // Als vorbereitet markiert (isDeactivated), bis das
        // GIF tatsaechlich lizenziert ist -- "Nordic Curls" bleibt bis dahin die aktive Uebung.
        ExerciseTemplateSpec(name: "Glute-Ham Raise (Bodyweight)",     equipment: .bodyweight, primaryMuscle: .hamstrings, difficultyLevel: .advanced,
                             systemicFatigueFactor: 0.30, localMuscleDamageFactor: 0.70, cnsDemandFactor: 0.40, axialLoadFactor: 0.10, technicalComplexityFactor: 0.55, recoveryClass: .high,
                             localizationKey: "exercise.name.gluteHamRaiseBodyweight",
                             equipmentRequirement: .item(.gluteHamRaiseMachine),
                             isDeactivated: true),

        // ── BODYWEIGHT · CORE ──────────────────────────────────────────────
        // Iso-Core wie Plank / Seitstuetz = analog zu Wall Sit. Burpees
        // sind eine Outlier — hohe systemic Cost wegen voller Bewegungskette.
        ExerciseTemplateSpec(name: "Plank",                            equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner, isTimeBased: true,
                             systemicFatigueFactor: 0.25, localMuscleDamageFactor: 0.55, cnsDemandFactor: 0.15, axialLoadFactor: 0.10, technicalComplexityFactor: 0.10, recoveryClass: .low,
                             localizationKey: "exercise.name.plank",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Side Plank",                      equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner, isTimeBased: true,
                             systemicFatigueFactor: 0.25, localMuscleDamageFactor: 0.55, cnsDemandFactor: 0.15, axialLoadFactor: 0.10, technicalComplexityFactor: 0.15, recoveryClass: .low,
                             localizationKey: "exercise.name.sidePlank",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Mountain Climbers",                equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner, isTimeBased: true,
                             systemicFatigueFactor: 0.50, localMuscleDamageFactor: 0.40, cnsDemandFactor: 0.30, axialLoadFactor: 0.10, technicalComplexityFactor: 0.20, recoveryClass: .medium,
                             localizationKey: "exercise.name.mountainClimber",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Burpees",                          equipment: .bodyweight, primaryMuscle: .core,      isTimeBased: true,
                             systemicFatigueFactor: 0.75, localMuscleDamageFactor: 0.55, cnsDemandFactor: 0.50, axialLoadFactor: 0.20, technicalComplexityFactor: 0.40, recoveryClass: .high,
                             localizationKey: "exercise.name.burpee",
                             equipmentRequirement: .all([])),
        // Standard-Substitutes fuer Kabel-Crunches und haengendes Beinheben.
        ExerciseTemplateSpec(name: "Crunches",                         equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner, localizationKey: "exercise.name.crunch",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Sit-Up",                           equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner, localizationKey: "exercise.name.situp",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Lying Leg Extension",              equipment: .machine, primaryMuscle: .quads, localizationKey: "exercise.name.lyingLegExtension",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Russian Twist",                    equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner, localizationKey: "exercise.name.russianTwist",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Hanging Leg Raise",                equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.hangingLegRaise",
                             equipmentRequirement: .item(.pullUpBar)),

        // ── MACHINE / CABLE · CHEST ────────────────────────────────────────
        ExerciseTemplateSpec(name: "Cable Crossover",                  equipment: .cable,    primaryMuscle: .chest, localizationKey: "exercise.name.cableCrossover",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Pec Deck",                         equipment: .machine,  primaryMuscle: .chest,       difficultyLevel: .beginner, localizationKey: "exercise.name.pecDeck",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Machine Chest Press",                 equipment: .machine,  primaryMuscle: .chest,       difficultyLevel: .beginner, localizationKey: "exercise.name.chestPressMachine",
                             equipmentRequirement: .item(.machineStation)),

        // ── MACHINE / CABLE · BACK ─────────────────────────────────────────
        ExerciseTemplateSpec(name: "Reverse Grip Machine Lat Pulldown", equipment: .machine,  primaryMuscle: .back,        difficultyLevel: .beginner, localizationKey: "exercise.name.latPulldownClose",
                             equipmentRequirement: .item(.machineStation),
                             movementPattern: .verticalPull),
        ExerciseTemplateSpec(name: "Cable Seated Row",                 equipment: .cable,    primaryMuscle: .back,        difficultyLevel: .beginner, localizationKey: "exercise.name.seatedCableRow",
                             equipmentRequirement: .item(.cableStation),
                             movementPattern: .horizontalPull),
        // Plattenbeladener Hebel mit vorgebeugter Haltung: wie Hack Squat/Latzug-Hebel .intermediate.
        ExerciseTemplateSpec(name: "Lever T-Bar Row",                  equipment: .machine,  primaryMuscle: .back, localizationKey: "exercise.name.tBarRowMachine",
                             equipmentRequirement: .item(.machineStation),
                             movementPattern: .horizontalPull),

        // ── MACHINE / CABLE · SHOULDERS ────────────────────────────────────
        ExerciseTemplateSpec(name: "Cable Lateral Raise",              equipment: .cable,    primaryMuscle: .shoulders,   difficultyLevel: .beginner, localizationKey: "exercise.name.cableLateralRaise",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Machine Shoulder Press",              equipment: .machine,  primaryMuscle: .shoulders,   difficultyLevel: .beginner, localizationKey: "exercise.name.shoulderPressMachine",
                             equipmentRequirement: .item(.machineStation)),

        // ── MACHINE / CABLE · ARMS ─────────────────────────────────────────
        ExerciseTemplateSpec(name: "Cable Triceps Pushdown",          equipment: .cable,    primaryMuscle: .triceps, localizationKey: "exercise.name.tricepPushdown",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Overhead Triceps Extension", equipment: .cable,   primaryMuscle: .triceps, localizationKey: "exercise.name.cableOverheadTricepExtension",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Machine Preacher Curl",            equipment: .machine,  primaryMuscle: .biceps,      difficultyLevel: .beginner, localizationKey: "exercise.name.preacherCurl",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Cable Curl",                       equipment: .cable,    primaryMuscle: .biceps,      difficultyLevel: .beginner, localizationKey: "exercise.name.cableCurl",
                             equipmentRequirement: .item(.cableStation)),

        // ── MACHINE / CABLE · LEGS ─────────────────────────────────────────
        // Issue #314 (PR-#316-Review): kein generischer beidbeiniger Leg-Press-GIF im Rohdatensatz
        // (alle Eintraege Smith/Sled/Hack/alternierend/einbeinig).
        // Reaktiviert -- "Smith Machine Leg Press" verlangt
        // `.smithMachine` (Spezialitaet, seit diesem Review aus gymFull ausgeschlossen) statt des
        // hier genuegenden `.machineStation` (Standard) UND hat noch kein GIF (pending_license).
        // Eine normale Beinpresse darf nicht zwingend eine Smith Machine voraussetzen -- "Leg Press"
        // bleibt die aktive, equipment-kompatible Uebung.
        ExerciseTemplateSpec(name: "Leg Press",                        equipment: .machine,  primaryMuscle: .quads,       difficultyLevel: .beginner,
                             localizationKey: "exercise.name.legpress",
                             equipmentRequirement: .item(.machineStation)),
        // Ersatz fuer Beinpresse -- Datensatz-ID 0760 "smith leg press", echte
        // beidbeinige Beinpresse-Bewegung, nur anderes Geraet (bewusst NICHT 2287 "lever alternate
        // leg press", das wegen Einbeinigkeit/Alternierung fachlich eine andere Uebung ist).
        // Eigenes `.smithMachine` statt des vorherigen `.machineStation`
        // -- braucht namensgemaess eine echte Smith Machine, keine beliebige Maschine.
        // Als vorbereitet markiert (isDeactivated), bis das
        // GIF tatsaechlich lizenziert ist -- "Leg Press" bleibt bis dahin die aktive Uebung.
        ExerciseTemplateSpec(name: "Smith Machine Leg Press",          equipment: .machine,  primaryMuscle: .quads,       difficultyLevel: .beginner,
                             localizationKey: "exercise.name.smithMachineLegPress",
                             equipmentRequirement: .item(.smithMachine),
                             isDeactivated: true),
        ExerciseTemplateSpec(name: "Leg Extension",                    equipment: .machine,  primaryMuscle: .quads,       difficultyLevel: .beginner, localizationKey: "exercise.name.legExtension",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Lying Leg Curl",                   equipment: .machine,  primaryMuscle: .hamstrings,  difficultyLevel: .beginner, localizationKey: "exercise.name.lyingLegCurl",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Hack Squat",                       equipment: .machine,  primaryMuscle: .quads, localizationKey: "exercise.name.hackSquat",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Smith Machine Squat",              equipment: .machine,  primaryMuscle: .quads, localizationKey: "exercise.name.smithMachineSquat",
                             equipmentRequirement: .item(.smithMachine)),
        ExerciseTemplateSpec(name: "Seated Calf Press",                equipment: .machine,  primaryMuscle: .calves,      difficultyLevel: .beginner, localizationKey: "exercise.name.seatedCalfRaise",
                             equipmentRequirement: .item(.machineStation)),

        ExerciseTemplateSpec(name: "Counterbalanced Cable Squat",      equipment: .cable,    primaryMuscle: .quads,       difficultyLevel: .beginner, localizationKey: "exercise.name.cableCounterbalancedSquat",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Reverse Lunge",              equipment: .cable,    primaryMuscle: .quads,       localizationKey: "exercise.name.cableReverseLunge",
                             equipmentRequirement: .item(.cableStation)),
        // Unabhaengiges Review PR #309: Anleitung verlangt
        // ausdruecklich eine Fussschlaufe am unteren Kabelzug — eine
        // Kabelstation bringt dieses Zubehoer nicht automatisch mit.
        ExerciseTemplateSpec(name: "Standing Cable Leg Curl",          equipment: .cable,    primaryMuscle: .hamstrings,  difficultyLevel: .beginner, localizationKey: "exercise.name.cableStandingLegCurl",
                             equipmentRequirement: .all([.item(.cableStation), .item(.ankleStrap)])),
        ExerciseTemplateSpec(name: "Cable Romanian Deadlift",          equipment: .cable,    primaryMuscle: .hamstrings,  localizationKey: "exercise.name.cableRomanianDeadlift",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Standing Cable Calf Raise",        equipment: .cable,    primaryMuscle: .calves,      difficultyLevel: .beginner, localizationKey: "exercise.name.cableStandingCalfRaise",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Single-Leg Cable Calf Raise",      equipment: .cable,    primaryMuscle: .calves,      localizationKey: "exercise.name.cableSingleLegCalfRaise",
                             equipmentRequirement: .item(.cableStation)),

        // ── MACHINE / CABLE · CORE ─────────────────────────────────────────
        ExerciseTemplateSpec(name: "Cable Crunch",                     equipment: .cable,    primaryMuscle: .core,        difficultyLevel: .beginner, localizationKey: "exercise.name.cableCrunch",
                             equipmentRequirement: .item(.cableStation)),

        // ── RESISTANCE BAND ────────────────────────────────────────────────
        ExerciseTemplateSpec(name: "Banded Squats",                    equipment: .band,     primaryMuscle: .quads,       difficultyLevel: .beginner, localizationKey: "exercise.name.bandedSquat",
                             equipmentRequirement: .item(.resistanceBand)),
        ExerciseTemplateSpec(name: "Band Curls",                       equipment: .band,     primaryMuscle: .biceps,      difficultyLevel: .beginner, localizationKey: "exercise.name.bandCurl",
                             equipmentRequirement: .item(.resistanceBand)),

        ExerciseTemplateSpec(name: "Banded Push-Up",                   equipment: .band,     primaryMuscle: .chest,       difficultyLevel: .beginner, localizationKey: "exercise.name.bandPushUp",
                             equipmentRequirement: .item(.resistanceBand)),
        // Unabhaengiges Review PR #309: "Anchor the band behind
        // you at chest height" — braucht einen festen Befestigungspunkt,
        // nicht jedes Band hat einen passenden in Reichweite.
        // Reaktiviert -- "Band One-Arm Chest Press" hat noch
        // kein GIF (pending_license), bleibt also kein vollstaendig verfuegbarer Ersatz. "Band
        // Chest Press stehend" bleibt die aktive Uebung, bis das GIF tatsaechlich bereitsteht.
        ExerciseTemplateSpec(name: "Standing Band Chest Press",        equipment: .band,     primaryMuscle: .chest,       difficultyLevel: .beginner, localizationKey: "exercise.name.bandStandingChestPress",
                             equipmentRequirement: .all([.item(.resistanceBand), .item(.anchorPoint)])),
        // Ersatz fuer Band Chest Press stehend -- Datensatz-ID 0989 "band one arm
        // twisting chest press", echte stehende Band-Druckbewegung fuer die Brust, einarmig mit
        // Rotationskomponente (daher .intermediate statt .beginner -- zusaetzliche Anti-Rotations-
        // Stabilitaetsanforderung).
        // Als vorbereitet markiert (isDeactivated), bis das
        // GIF tatsaechlich lizenziert ist -- "Standing Band Chest Press" bleibt bis dahin aktiv.
        ExerciseTemplateSpec(name: "Band One-Arm Chest Press",         equipment: .band,     primaryMuscle: .chest,       localizationKey: "exercise.name.bandOneArmChestPress",
                             equipmentRequirement: .all([.item(.resistanceBand), .item(.anchorPoint)]),
                             isDeactivated: true),
        ExerciseTemplateSpec(name: "Band Lateral Raise",               equipment: .band,     primaryMuscle: .shoulders,   difficultyLevel: .beginner, localizationKey: "exercise.name.bandLateralRaise",
                             equipmentRequirement: .item(.resistanceBand)),
        ExerciseTemplateSpec(name: "Band Overhead Press",              equipment: .band,     primaryMuscle: .shoulders,   difficultyLevel: .beginner, localizationKey: "exercise.name.bandOverheadPress",
                             equipmentRequirement: .item(.resistanceBand)),
        // Unabhaengiges Review PR #309: "Anchor the band above
        // head height" — Befestigungspunkt noetig, siehe Band Chest Press.
        // Reaktiviert -- "Band Side Triceps Extension" hat noch
        // kein GIF (pending_license), bleibt also kein vollstaendig verfuegbarer Ersatz. "Band
        // Trizepsdruecken" bleibt die aktive Uebung, bis das GIF tatsaechlich bereitsteht.
        ExerciseTemplateSpec(name: "Band Triceps Pushdown",            equipment: .band,     primaryMuscle: .triceps,     difficultyLevel: .beginner, localizationKey: "exercise.name.bandTricepsPushdown",
                             equipmentRequirement: .all([.item(.resistanceBand), .item(.anchorPoint)])),
        // Ersatz fuer Band Trizepsdrücken -- Datensatz-ID 0998 "band side triceps
        // extension", reine Band-Trizeps-Isolation ohne Brust-Beteiligung (secondary_muscles nur
        // shoulders). Kein Befestigungspunkt noetig: laut Originalanleitung haelt die Person das Band
        // mit beiden Haenden und erzeugt die Spannung selbst (anders als z.B. "Band Chest Press
        // einarmig", das explizit "attach the band to a sturdy anchor point" verlangt).
        // Als vorbereitet markiert (isDeactivated), bis das
        // GIF tatsaechlich lizenziert ist -- "Band Trizepsdruecken" bleibt bis dahin aktiv.
        ExerciseTemplateSpec(name: "Band Side Triceps Extension",      equipment: .band,     primaryMuscle: .triceps,     difficultyLevel: .beginner, localizationKey: "exercise.name.bandSideTricepsExtension",
                             equipmentRequirement: .item(.resistanceBand),
                             isDeactivated: true),
        // "Anchor the band low in front of you" — ebenfalls Befestigungspunkt.
        ExerciseTemplateSpec(name: "Band Triceps Kickback",            equipment: .band,     primaryMuscle: .triceps,     difficultyLevel: .beginner, localizationKey: "exercise.name.bandTricepsKickback",
                             equipmentRequirement: .all([.item(.resistanceBand), .item(.anchorPoint)])),
        // "Anchor the band low... loop the other end around one ankle" — nur
        // der Befestigungspunkt ist zusaetzliches Equipment; das Band selbst
        // wird direkt um den Knoechel geschlungen (keine separate Schlaufe
        // noetig, anders als beim Kabelzug oben).
        ExerciseTemplateSpec(name: "Lying Band Leg Curl",              equipment: .band,     primaryMuscle: .hamstrings,  difficultyLevel: .beginner, localizationKey: "exercise.name.bandLyingLegCurl",
                             equipmentRequirement: .all([.item(.resistanceBand), .item(.anchorPoint)])),
        ExerciseTemplateSpec(name: "Band Romanian Deadlift",           equipment: .band,     primaryMuscle: .hamstrings,  localizationKey: "exercise.name.bandRomanianDeadlift",
                             equipmentRequirement: .item(.resistanceBand)),
        ExerciseTemplateSpec(name: "Band Calf Raise",                  equipment: .band,     primaryMuscle: .calves,      difficultyLevel: .beginner, localizationKey: "exercise.name.bandCalfRaise",
                             equipmentRequirement: .item(.resistanceBand)),
        ExerciseTemplateSpec(name: "Single-Leg Band Calf Raise",       equipment: .band,     primaryMuscle: .calves,      localizationKey: "exercise.name.bandSingleLegCalfRaise",
                             equipmentRequirement: .item(.resistanceBand)),

        // ── KETTLEBELL ─────────────────────────────────────────────────────
        ExerciseTemplateSpec(name: "Kettlebell Swing",                 equipment: .kettlebell, primaryMuscle: .glutes, localizationKey: "exercise.name.kettlebellSwing",
                             equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Kettlebell Goblet Squat",          equipment: .kettlebell, primaryMuscle: .quads,     difficultyLevel: .beginner, localizationKey: "exercise.name.kettlebellGobletSquat",
                             equipmentRequirement: .any([.item(.kettlebell), .item(.dumbbell)])),
        ExerciseTemplateSpec(name: "Kettlebell Snatch",                equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .advanced, localizationKey: "exercise.name.kettlebellSnatch",
                             equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Kettlebell Clean & Press",         equipment: .kettlebell, primaryMuscle: .shoulders, localizationKey: "exercise.name.kettlebellCleanAndPress",
                             equipmentRequirement: .item(.kettlebell)),

        // Audit Worked Example "Floor Press": nur die Kettlebell -- bewusst
        // KEINE Bank-Anforderung (das ist der ganze Punkt der Uebung).
        ExerciseTemplateSpec(name: "Kettlebell One Arm Floor Press",   equipment: .kettlebell, primaryMuscle: .chest,     difficultyLevel: .intermediate, localizationKey: "exercise.name.kettlebellFloorPress",
                             equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Kettlebell Single-Arm Row",        equipment: .kettlebell, primaryMuscle: .back,      difficultyLevel: .intermediate, localizationKey: "exercise.name.kettlebellRowSingleArm",
                             equipmentRequirement: .item(.kettlebell),
                             movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Kettlebell Front Squat",           equipment: .kettlebell, primaryMuscle: .quads,     difficultyLevel: .advanced, localizationKey: "exercise.name.kettlebellFrontSquat",
                             equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        // Unilaterale Snatch-Variante fuer EMOM-Wechsel Links/Rechts pro
        // Minute (kettlebellAdvanced Tag 1) — dieselbe Bewegung wie das
        // bestehende "Kettlebell Snatch", nur seitengetrennt als eigene
        // Uebung, weil ein Tag im Datenmodell keine Seiten-Alternation kennt.

        // Anders als "Dumbbell Pullover" oben (Kurzhantel, beidhaendig): mit
        // EINER Kettlebell, ansonsten dieselbe Bewegung.
        // Einarmige KB-Variante von "Dumbbell Thruster" oben (Zweihand-Kurzhantel)
        // - gleiche Faktoren wie dort, ein Komplex mit Kniebeuge+Drueck ist
        // aehnlich fordernd, unabhaengig vom Geraet.
        // Anders als "Sit-Up" oben (Bodyweight): der Overhead-Hold macht es
        // zu einer eigenstaendigen Core-Stabilitaets-Uebung, kein reiner
        // Bodyweight-Bauchmuskel-Move mehr.
        // Anders als "Diamond Push-Up" oben (Boden): Haende auf dem
        // Kettlebell-Griff, instabiler als eine feste Bodenflaeche.

        // ── CARDIO (DEL-080 — Ad-Hoc-Optionen fuer Hybrid-/freie Trainings) ─
        // Alle `isCardio: true` damit der DayEditor beim Picker-Pick die
        // Uebung automatisch korrekt klassifiziert. `primaryMuscle: .core`
        // ist ein Notbehelf — Cardio bedient den gesamten Koerper, aber
        // das MuscleGroup-Enum hat keinen "Ganzkoerper"-Eintrag.
        // Cardio = moderater systemic Cost (Kreislauf-Belastung),
        // niedriger CNS-Hit (kein neuronaler Stress wie schwere Compounds).
        // Rudermaschine bekommt etwas hoeheren local-Damage (Lat-/Beine-Mix).
        ExerciseTemplateSpec(name: "Outdoor Run",                      equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner, isCardio: true, enduranceSportKind: .running,
                             systemicFatigueFactor: 0.55, localMuscleDamageFactor: 0.45, cnsDemandFactor: 0.30, axialLoadFactor: 0.20, technicalComplexityFactor: 0.10, recoveryClass: .medium,
                             localizationKey: "exercise.name.run",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Treadmill",                        equipment: .machine,    primaryMuscle: .core,      difficultyLevel: .beginner, isCardio: true, enduranceSportKind: .running,
                             systemicFatigueFactor: 0.55, localMuscleDamageFactor: 0.45, cnsDemandFactor: 0.30, axialLoadFactor: 0.20, technicalComplexityFactor: 0.10, recoveryClass: .medium,
                             localizationKey: "exercise.name.treadmill",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Outdoor Cycling",                  equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner, isCardio: true, enduranceSportKind: .cycling,
                             systemicFatigueFactor: 0.55, localMuscleDamageFactor: 0.35, cnsDemandFactor: 0.25, axialLoadFactor: 0.10, technicalComplexityFactor: 0.10, recoveryClass: .medium,
                             localizationKey: "exercise.name.cycling",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Exercise Bike",                    equipment: .machine,    primaryMuscle: .core,      difficultyLevel: .beginner, isCardio: true, enduranceSportKind: .cycling,
                             systemicFatigueFactor: 0.50, localMuscleDamageFactor: 0.30, cnsDemandFactor: 0.20, axialLoadFactor: 0.05, technicalComplexityFactor: 0.05, recoveryClass: .medium,
                             localizationKey: "exercise.name.stationaryBike",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Elliptical",                       equipment: .machine,    primaryMuscle: .core,      difficultyLevel: .beginner, isCardio: true,
                             systemicFatigueFactor: 0.45, localMuscleDamageFactor: 0.30, cnsDemandFactor: 0.20, axialLoadFactor: 0.05, technicalComplexityFactor: 0.05, recoveryClass: .medium,
                             localizationKey: "exercise.name.elliptical",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Stair Stepper",                    equipment: .machine,    primaryMuscle: .core,      difficultyLevel: .beginner, isCardio: true,
                             systemicFatigueFactor: 0.50, localMuscleDamageFactor: 0.40, cnsDemandFactor: 0.20, axialLoadFactor: 0.10, technicalComplexityFactor: 0.05, recoveryClass: .medium,
                             localizationKey: "exercise.name.stairStepper",
                             equipmentRequirement: .item(.machineStation)),
        // ── CARDIO · HYBRID-PLAN-LIFTS ───────────────────────────
        ExerciseTemplateSpec(name: "Easy Run",                         equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner, isCardio: true, enduranceSportKind: .running,
                             systemicFatigueFactor: 0.50, localMuscleDamageFactor: 0.40, cnsDemandFactor: 0.25, axialLoadFactor: 0.20, technicalComplexityFactor: 0.10, recoveryClass: .medium,
                             localizationKey: "exercise.name.easyRun",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Long Run",                         equipment: .bodyweight, primaryMuscle: .core,      isCardio: true, enduranceSportKind: .running,
                             systemicFatigueFactor: 0.70, localMuscleDamageFactor: 0.55, cnsDemandFactor: 0.35, axialLoadFactor: 0.25, technicalComplexityFactor: 0.10, recoveryClass: .high,
                             localizationKey: "exercise.name.longRun",
                             equipmentRequirement: .all([])),
        // DEL-PhaseA: eigene Uebung fuer die Tempo-Zone des Laufcoachings —
        // "Long Run" bleibt fuer Hybrid-Plan-Langlaeufe; neue Plaene nutzen
        // "Tempo Run" (→ "Tempolauf" DE) damit Name und Tages-Titel uebereinstimmen.
        ExerciseTemplateSpec(name: "Tempo Run",                        equipment: .bodyweight, primaryMuscle: .core,      isCardio: true, enduranceSportKind: .running,
                             systemicFatigueFactor: 0.70, localMuscleDamageFactor: 0.55, cnsDemandFactor: 0.40, axialLoadFactor: 0.25, technicalComplexityFactor: 0.15, recoveryClass: .high,
                             localizationKey: "exercise.name.tempoRun",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Intervals",                        equipment: .bodyweight, primaryMuscle: .core,      isCardio: true, enduranceSportKind: .running,
                             systemicFatigueFactor: 0.75, localMuscleDamageFactor: 0.50, cnsDemandFactor: 0.55, axialLoadFactor: 0.20, technicalComplexityFactor: 0.20, recoveryClass: .high,
                             localizationKey: "exercise.name.intervals",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Warm-Up Walk",                     equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner, isCardio: true, enduranceSportKind: .running,
                             systemicFatigueFactor: 0.15, localMuscleDamageFactor: 0.10, cnsDemandFactor: 0.05, axialLoadFactor: 0.05, technicalComplexityFactor: 0.05, recoveryClass: .low,
                             localizationKey: "exercise.name.warmupWalk",
                             equipmentRequirement: .all([])),
        // README 2.35 (43a/43b): eigene `isTimeBased`-Cardio-Eintraege fuer
        // die einzelne, wiederholte Cardio-Uebung, die ein Lauf-/Rad-Tag mit
        // Zeitformat (AMRAP/EMOM/Auf Zeit) braucht - `repsMin`/`repsMax`
        // tragen dann Sekunden statt Wiederholungen (siehe Doc-Kommentar
        // `isTimeBased` oben), genau der Mechanismus, den `TimedWorkoutPlayerView`
        // schon fuer Bodyweight-Holds (z.B. Plank im EMOM) benutzt - hier nur
        // mit einer Lauf-/Rad-Bewegung statt einer Kraft-Uebung. Faktoren an
        // "Intervals"/"Outdoor Cycling" angelehnt, leicht haerter (Intervall-
        // Charakter).
        ExerciseTemplateSpec(name: "Run Interval",                     equipment: .bodyweight, primaryMuscle: .core,      isTimeBased: true, isCardio: true, enduranceSportKind: .running,
                             systemicFatigueFactor: 0.75, localMuscleDamageFactor: 0.50, cnsDemandFactor: 0.55, axialLoadFactor: 0.20, technicalComplexityFactor: 0.20, recoveryClass: .high,
                             localizationKey: "exercise.name.runInterval",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Cycling Interval",                 equipment: .bodyweight, primaryMuscle: .core,      isTimeBased: true, isCardio: true, enduranceSportKind: .cycling,
                             systemicFatigueFactor: 0.65, localMuscleDamageFactor: 0.40, cnsDemandFactor: 0.35, axialLoadFactor: 0.10, technicalComplexityFactor: 0.15, recoveryClass: .high,
                             localizationKey: "exercise.name.cyclingInterval",
                             equipmentRequirement: .all([])),

        // ── DEL-162: Bibliotheks-Erweiterung (verbreitete Standardübungen) ──
        // Heavy-Compounds (DL-/Squat-Varianten + Olympic-Lifts) tragen explizite
        // DEL-098-Faktoren + isSystemCompound, damit DayAnalysis sie korrekt als
        // systemisch schwer einstuft. Accessory-/Iso-/Hold-Übungen nutzen die
        // moderaten Defaults (kein nil → keine PR-/Day-Analysis-Regression).

        // Barbell Compounds
        ExerciseTemplateSpec(name: "Trap Bar Deadlift", equipment: .barbell, primaryMuscle: .back, difficultyLevel: .intermediate, isSystemCompound: true,
                             systemicFatigueFactor: 0.88, localMuscleDamageFactor: 0.72, cnsDemandFactor: 0.85, axialLoadFactor: 0.90, technicalComplexityFactor: 0.55, recoveryClass: .extreme,
                             localizationKey: "exercise.name.trapBarDeadlift",
                             equipmentRequirement: .item(.trapBar),
                             movementPattern: .hipHinge),

        // Barbell / Dumbbell Press-Varianten
        ExerciseTemplateSpec(name: "Tate Press", equipment: .dumbbell, primaryMuscle: .triceps, difficultyLevel: .intermediate, localizationKey: "exercise.name.tatePress",
                             equipmentRequirement: .all([.item(.dumbbell, minimumCount: 2), .any([.item(.flatBench), .item(.adjustableBench)])])),

        // Rows
        // Unabhaengiges Review PR #309: braucht eine NIEDRIGE,
        // verstellbare Stange (z.B. Rack-Saeule tief eingehaengt) — eine
        // gewoehnliche, hoch montierte Klimmzugstange ist dafuer KEIN
        // geeigneter Ersatz, deshalb `.rack` statt `.pullUpBar`.
        ExerciseTemplateSpec(name: "Inverted Row", equipment: .bodyweight, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.invertedRow",
                             equipmentRequirement: .item(.rack), movementPattern: .horizontalPull),

        // Cable
        ExerciseTemplateSpec(name: "Cable Pull-Through", equipment: .cable, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.cablePullThrough",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Woodchopper", equipment: .cable, primaryMuscle: .core, difficultyLevel: .intermediate, localizationKey: "exercise.name.cableWoodchopper",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Reverse Cable Fly", equipment: .cable, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.reverseCableFly",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Lat Pulldown Neutral Grip", equipment: .cable, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.neutralGripLatPulldown",
                             equipmentRequirement: .item(.cableStation),
                             movementPattern: .verticalPull),

        // Machine
        ExerciseTemplateSpec(name: "Seated Leg Curl", equipment: .machine, primaryMuscle: .hamstrings, difficultyLevel: .beginner, localizationKey: "exercise.name.seatedLegCurl",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Standing Leg Curl", equipment: .machine, primaryMuscle: .hamstrings, difficultyLevel: .beginner, localizationKey: "exercise.name.standingLegCurl",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Leg Press Calf Raise", equipment: .machine, primaryMuscle: .calves, difficultyLevel: .beginner, localizationKey: "exercise.name.calfPressLegPress",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Assisted Pull-Up", equipment: .machine, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.assistedPullUp",
                             equipmentRequirement: .item(.machineStation),
                             movementPattern: .verticalPull),
        ExerciseTemplateSpec(name: "Assisted Dip", equipment: .machine, primaryMuscle: .triceps, difficultyLevel: .beginner, localizationKey: "exercise.name.assistedDip",
                             equipmentRequirement: .item(.machineStation)),

        // Bodyweight / Calisthenics
        ExerciseTemplateSpec(name: "Pistol Squat", equipment: .bodyweight, primaryMuscle: .quads, difficultyLevel: .advanced, localizationKey: "exercise.name.pistolSquat",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Muscle-Up", equipment: .bodyweight, primaryMuscle: .back, difficultyLevel: .advanced, localizationKey: "exercise.name.muscleUp",
                             equipmentRequirement: .item(.pullUpBar),
                             movementPattern: .verticalPull),
        ExerciseTemplateSpec(name: "Medicine Ball Slam", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .intermediate, localizationKey: "exercise.name.medicineBallSlam",
                             equipmentRequirement: .item(.medicineBall)),

        // Forearm / Neck Isolation
        // Unterarm-Uebungen (alle "Handgelenk-*") sind mangels `.forearms` als Bizeps katalogisiert: niedrige Faktoren,
        // damit der Generator echte Bizeps-Uebungen vorzieht; der Roller braucht ein Gewicht.
        ExerciseTemplateSpec(name: "Wrist Curl", equipment: .dumbbell, primaryMuscle: .biceps, difficultyLevel: .beginner,
                             systemicFatigueFactor: 0.05, localMuscleDamageFactor: 0.15, cnsDemandFactor: 0.05, axialLoadFactor: 0.00, technicalComplexityFactor: 0.15, recoveryClass: .low,
                             localizationKey: "exercise.name.wristCurl",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Reverse Wrist Curl", equipment: .dumbbell, primaryMuscle: .biceps, difficultyLevel: .beginner,
                             systemicFatigueFactor: 0.05, localMuscleDamageFactor: 0.15, cnsDemandFactor: 0.05, axialLoadFactor: 0.00, technicalComplexityFactor: 0.15, recoveryClass: .low,
                             localizationKey: "exercise.name.reverseWristCurl",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),

        // Time-Based Holds
        ExerciseTemplateSpec(name: "L-Sit", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .advanced, isTimeBased: true, localizationKey: "exercise.name.lSit",
                             equipmentRequirement: .all([])),

        // Loaded Carries / Conditioning (zeitbasiert)
        ExerciseTemplateSpec(name: "Farmer's Walk", equipment: .dumbbell, primaryMuscle: .back, difficultyLevel: .intermediate, isTimeBased: true, localizationKey: "exercise.name.farmersWalk",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2),
                             movementPattern: .carry),
        ExerciseTemplateSpec(name: "Battle Ropes", equipment: .bodyweight, primaryMuscle: .shoulders, difficultyLevel: .intermediate, isTimeBased: true, localizationKey: "exercise.name.battleRopes",
                             equipmentRequirement: .item(.battleRopes)),

        ExerciseTemplateSpec(name: "Dumbbell Arnold Press", equipment: .dumbbell, primaryMuscle: .shoulders, localizationKey: "exercise.name.dumbbellArnoldPress",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Kettlebell Arnold Press", equipment: .kettlebell, primaryMuscle: .shoulders, localizationKey: "exercise.name.kettlebellArnoldPress",
                             equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Dumbbell Rear Lunge", equipment: .dumbbell, primaryMuscle: .quads, localizationKey: "exercise.name.dumbbellReverseLunge",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Barbell Rear Lunge", equipment: .barbell, primaryMuscle: .quads, localizationKey: "exercise.name.barbellReverseLunge",
                             equipmentRequirement: .all([.item(.barbell), .item(.rack)])),
        ExerciseTemplateSpec(name: "Barbell Lateral Lunge", equipment: .barbell, primaryMuscle: .quads, localizationKey: "exercise.name.barbellLateralLunge",
                             equipmentRequirement: .all([.item(.barbell), .item(.rack)])),
        ExerciseTemplateSpec(name: "Kettlebell Windmill", equipment: .kettlebell, primaryMuscle: .core, difficultyLevel: .advanced, localizationKey: "exercise.name.kettlebellWindmill",
                             equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Kettlebell Pistol Squat", equipment: .kettlebell, primaryMuscle: .quads, difficultyLevel: .advanced, localizationKey: "exercise.name.kettlebellPistolSquat",
                             equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Kettlebell Bent Press", equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .advanced, localizationKey: "exercise.name.kettlebellBentPress",
                             equipmentRequirement: .item(.kettlebell)),
        // Power Clean = Zug-Teil des Clean & Jerk ohne Stoßen —
        // Faktoren analog "Umsetzen & Stoßen", leicht reduziert (kein Jerk).
        ExerciseTemplateSpec(name: "Power Clean", equipment: .barbell, primaryMuscle: .shoulders, difficultyLevel: .advanced, isSystemCompound: true,
                             systemicFatigueFactor: 0.85, localMuscleDamageFactor: 0.65, cnsDemandFactor: 0.92, axialLoadFactor: 0.85, technicalComplexityFactor: 0.90, recoveryClass: .extreme,
                             localizationKey: "exercise.name.powerClean",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Low Bar Squat", equipment: .barbell, primaryMuscle: .quads, difficultyLevel: .advanced,
                             systemicFatigueFactor: 0.88, localMuscleDamageFactor: 0.78, cnsDemandFactor: 0.80, axialLoadFactor: 0.95, technicalComplexityFactor: 0.75, recoveryClass: .high,
                             localizationKey: "exercise.name.lowBarBackSquat",
                             equipmentRequirement: .all([.item(.barbell), .item(.rack)])),
        ExerciseTemplateSpec(name: "Barbell Hack Squat", equipment: .barbell, primaryMuscle: .quads, localizationKey: "exercise.name.barbellHackSquat",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Smith Hack Squat", equipment: .machine, primaryMuscle: .quads, localizationKey: "exercise.name.smithHackSquat",
                             equipmentRequirement: .item(.smithMachine)),
        ExerciseTemplateSpec(name: "Reverse Crunch", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.reverseCrunch",
                             equipmentRequirement: .all([])),
        // Unabhaengiges Review PR #309: DE-Anleitung verlangt
        // "Befestige die Kabelmanschette an den Fussknoecheln" — Fussschlaufe
        // noetig, analog zu Kabel Beinbeuge stehend.
        ExerciseTemplateSpec(name: "Cable Reverse Crunch", equipment: .cable, primaryMuscle: .core, localizationKey: "exercise.name.cableReverseCrunch",
                             equipmentRequirement: .all([.item(.cableStation), .item(.ankleStrap)])),
        ExerciseTemplateSpec(name: "Barbell Wrist Curl", equipment: .barbell, primaryMuscle: .biceps, difficultyLevel: .beginner,
                             systemicFatigueFactor: 0.05, localMuscleDamageFactor: 0.15, cnsDemandFactor: 0.05, axialLoadFactor: 0.00, technicalComplexityFactor: 0.15, recoveryClass: .low,
                             localizationKey: "exercise.name.barbellWristCurl",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Cable Wrist Curl", equipment: .cable, primaryMuscle: .biceps, difficultyLevel: .beginner,
                             systemicFatigueFactor: 0.05, localMuscleDamageFactor: 0.15, cnsDemandFactor: 0.05, axialLoadFactor: 0.00, technicalComplexityFactor: 0.15, recoveryClass: .low,
                             localizationKey: "exercise.name.cableWristCurl",
                             equipmentRequirement: .item(.cableStation)),
        // Unabhaengiges Review PR #309: "Attach a resistance
        // band to a sturdy anchor point at ground level" — Befestigungspunkt
        // noetig, analog zu Band Chest Press stehend.
        ExerciseTemplateSpec(name: "Band Pull-Through", equipment: .band, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.bandPullThrough",
                             equipmentRequirement: .all([.item(.resistanceBand), .item(.anchorPoint)])),
        ExerciseTemplateSpec(name: "Dumbbell Burpee", equipment: .dumbbell, primaryMuscle: .core, isTimeBased: true, localizationKey: "exercise.name.dumbbellBurpee",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),

        // `isSystemCompound` ist exklusiv fuer die kanonischen 5
        // Langhantel-Lifts reserviert (steuert die Compound-Progressions-
        // Schrittweite) — das JSON-Feld "compound" (jede Mehrgelenk-
        // Uebung) ist ein anderes Konzept und wird hier bewusst NICHT
        // auf dieses Flag uebertragen, siehe testSystemCompoundsAreBarbellLiftsOnly.
        ExerciseTemplateSpec(name: "Lying Leg-Hip Raise", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.lyingLegHipRaise",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Machine Inner Chest Press", equipment: .machine, primaryMuscle: .chest, difficultyLevel: .beginner, localizationKey: "exercise.name.machineInnerChestPress",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Cable Seated Crunch", equipment: .cable, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.cableSeatedCrunch",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Cross-Over Variation", equipment: .cable, primaryMuscle: .chest, localizationKey: "exercise.name.cableCrossOverVariation",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Kettlebell Seated Press", equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.kettlebellSeatedPress",
                             equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Kettlebell Double Push Press", equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .advanced, localizationKey: "exercise.name.kettlebellDoublePushPress",
                             equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Kettlebell Thruster", equipment: .kettlebell, primaryMuscle: .quads, difficultyLevel: .intermediate, localizationKey: "exercise.name.kettlebellThruster",
                             equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Cable Bar Lateral Pulldown", equipment: .cable, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.cableBarLateralPulldown",
                             equipmentRequirement: .item(.cableStation),
                             movementPattern: .verticalPull),
        ExerciseTemplateSpec(name: "Kettlebell Plyo Push-Up", equipment: .kettlebell, primaryMuscle: .chest, difficultyLevel: .advanced, localizationKey: "exercise.name.kettlebellPlyoPushUp",
                             equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Cable Supine Reverse Fly", equipment: .cable, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.cableSupineReverseFly",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Smith Shoulder Press", equipment: .machine, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.smithShoulderPress",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Dumbbell Seated Triceps Extension", equipment: .dumbbell, primaryMuscle: .triceps, localizationKey: "exercise.name.dumbbellSeatedTricepsExtension",
                             equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Kettlebell Turkish Get-Up (Squat Style)", equipment: .kettlebell, primaryMuscle: .core, difficultyLevel: .advanced, localizationKey: "exercise.name.kettlebellTurkishGetUpSquatStyle",
                             equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Dumbbell Seated Calf Raise", equipment: .dumbbell, primaryMuscle: .calves, difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellSeatedCalfRaise",
                             equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Kettlebell Alternating Renegade Row", equipment: .kettlebell, primaryMuscle: .back, difficultyLevel: .advanced, localizationKey: "exercise.name.kettlebellRenegadeRow",
                             equipmentRequirement: .item(.kettlebell, minimumCount: 2),
                             movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Band Close-Grip Pulldown", equipment: .band, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.bandCloseGripPulldown",
                             equipmentRequirement: .item(.resistanceBand),
                             movementPattern: .verticalPull),

        ExerciseTemplateSpec(name: "Lying Leg Raise Flat Bench", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.lyingLegRaiseFlatBench",
                             equipmentRequirement: .any([.item(.flatBench), .item(.adjustableBench)])),
        ExerciseTemplateSpec(name: "March Sit (Wall)", equipment: .bodyweight, primaryMuscle: .quads, difficultyLevel: .beginner, isTimeBased: true, localizationKey: "exercise.name.marchSitWall",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Walking on Incline Treadmill", equipment: .machine, primaryMuscle: .core, difficultyLevel: .beginner, isCardio: true, enduranceSportKind: .running, localizationKey: "exercise.name.walkingInclineTreadmill",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Barbell Standing Close Grip Military Press", equipment: .barbell, primaryMuscle: .shoulders, localizationKey: "exercise.name.barbellStandingCloseGripMilitaryPress",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Kettlebell One Arm Push Press", equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .advanced, localizationKey: "exercise.name.kettlebellOneArmPushPress",
                             equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Kettlebell Two Arm Military Press", equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.kettlebellTwoArmMilitaryPress",
                             equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Barbell One Arm Floor Press", equipment: .barbell, primaryMuscle: .triceps, difficultyLevel: .advanced, localizationKey: "exercise.name.barbellOneArmFloorPress",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Kettlebell One Arm Clean and Jerk", equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .advanced, localizationKey: "exercise.name.kettlebellOneArmCleanAndJerk",
                             equipmentRequirement: .item(.kettlebell)),

        // Kettlebell
        ExerciseTemplateSpec(name: "Kettlebell Advanced Windmill",              equipment: .kettlebell, primaryMuscle: .core,      difficultyLevel: .advanced,     localizationKey: "exercise.name.kettlebellAdvancedWindmill",         equipmentRequirement: .item(.kettlebell)),
        // Unabhaengiges Review PR #309: Anleitung verlangt
        // ausdruecklich "a kettlebell in each hand" / "zwei Kettlebells" —
        // beide Haende sind durchgehend belegt, auch wenn je Wiederholung
        // nur eine Seite bewegt wird. `minimumCount: 2` statt 1.
        ExerciseTemplateSpec(name: "Kettlebell Alternating Hang Clean",         equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .advanced,     localizationKey: "exercise.name.kettlebellAlternatingHangClean",     equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Kettlebell Alternating Press",              equipment: .kettlebell, primaryMuscle: .shoulders,                                  localizationKey: "exercise.name.kettlebellAlternatingPress",         equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Kettlebell Alternating Press (Lying)",      equipment: .kettlebell, primaryMuscle: .chest,                                     localizationKey: "exercise.name.kettlebellAlternatingPressLying",    equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Kettlebell Alternating Row",                equipment: .kettlebell, primaryMuscle: .back,                                      localizationKey: "exercise.name.kettlebellAlternatingRow",           equipmentRequirement: .item(.kettlebell, minimumCount: 2), movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Kettlebell Bottoms-Up Clean",               equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .advanced,     localizationKey: "exercise.name.kettlebellBottomsUpClean",           equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Kettlebell Double Hang Clean",              equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .advanced,     localizationKey: "exercise.name.kettlebellDoubleHangClean",   equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Kettlebell Double Jerk",                    equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .advanced,     localizationKey: "exercise.name.kettlebellDoubleJerk",        equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Kettlebell Double Snatch",                  equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .advanced,     localizationKey: "exercise.name.kettlebellDoubleSnatch",      equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Kettlebell Double Windmill",                equipment: .kettlebell, primaryMuscle: .core,      difficultyLevel: .advanced,     localizationKey: "exercise.name.kettlebellDoubleWindmill",    equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Kettlebell Figure 8",                       equipment: .kettlebell, primaryMuscle: .core,      difficultyLevel: .intermediate, localizationKey: "exercise.name.kettlebellFigure8",                   equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Kettlebell Hang Clean",                     equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .intermediate, localizationKey: "exercise.name.kettlebellHangClean",                 equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Kettlebell Lunge with Pass-Through",        equipment: .kettlebell, primaryMuscle: .quads,     difficultyLevel: .intermediate, localizationKey: "exercise.name.kettlebellLungePassing",              equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Kettlebell Seesaw Press",                   equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .intermediate, localizationKey: "exercise.name.kettlebellSeesawPress",       equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Kettlebell Two Arm Clean",                  equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .intermediate, localizationKey: "exercise.name.kettlebellTwoArmClean",       equipmentRequirement: .item(.kettlebell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Kettlebell Row (Both Arms)",                equipment: .kettlebell, primaryMuscle: .back,                                      localizationKey: "exercise.name.kettlebellRowBothArms",       equipmentRequirement: .item(.kettlebell, minimumCount: 2),
                             movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Kettlebell Seated Press (Double Arm)", equipment: .kettlebell, primaryMuscle: .shoulders,                           localizationKey: "exercise.name.kettlebellSeatedPressDoubleArm", equipmentRequirement: .item(.kettlebell, minimumCount: 2)),

        // Barbell
        ExerciseTemplateSpec(name: "Barbell Seated Shoulder Press",            equipment: .barbell,    primaryMuscle: .shoulders, localizationKey: "exercise.name.barbellSeatedShoulderPress",  equipmentRequirement: .all([.item(.barbell), .item(.adjustableBench)])),
        ExerciseTemplateSpec(name: "Barbell Upright Row",                       equipment: .barbell,    primaryMuscle: .shoulders, localizationKey: "exercise.name.barbellUprightRow",            equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Pullover",                          equipment: .barbell,    primaryMuscle: .back,      localizationKey: "exercise.name.barbellPullover",              equipmentRequirement: .all([.item(.barbell), .item(.flatBench)])),

        // Dumbbell

        // Cable
        ExerciseTemplateSpec(name: "Cable Rope Hammer Curl",                    equipment: .cable,      primaryMuscle: .biceps,    localizationKey: "exercise.name.cableRopeHammerCurl",                equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Low Seated Row",                      equipment: .cable,      primaryMuscle: .back,      localizationKey: "exercise.name.cableLowRow",
                             equipmentRequirement: .item(.cableStation), movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Cable Shoulder Press",                      equipment: .cable,      primaryMuscle: .shoulders, localizationKey: "exercise.name.cableShoulderPress",                 equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Standing Row",                        equipment: .cable,      primaryMuscle: .back,      localizationKey: "exercise.name.cableStandingRow",
                             equipmentRequirement: .item(.cableStation), movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Cable Front Raise",                         equipment: .cable,      primaryMuscle: .shoulders, localizationKey: "exercise.name.cableFrontRaise",                    equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Straight-Arm Pulldown",                         equipment: .cable,      primaryMuscle: .back,      localizationKey: "exercise.name.cableLatStretch",                    equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Seated Wide-Grip Row",                equipment: .cable,      primaryMuscle: .back,      localizationKey: "exercise.name.cableEZRow",
                             equipmentRequirement: .item(.cableStation), movementPattern: .horizontalPull),

        // Bodyweight / Plyometrics
        ExerciseTemplateSpec(name: "3/4 Sit-Up",                                 equipment: .bodyweight, primaryMuscle: .core,      difficultyLevel: .beginner,    localizationKey: "exercise.name.threeQuarterSitUp",                  equipmentRequirement: .all([])),

        ExerciseTemplateSpec(name: "Cable Low Fly", equipment: .cable, primaryMuscle: .chest, localizationKey: "exercise.name.cableLowFly", equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Standing Fly", equipment: .cable, primaryMuscle: .chest, localizationKey: "exercise.name.cableStandingFly", equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Decline Push-Up", equipment: .bodyweight, primaryMuscle: .chest, localizationKey: "exercise.name.declinePushUp", equipmentRequirement: .all([]),
                             baselineMinBand: .low),
        ExerciseTemplateSpec(name: "Incline Push-Up", equipment: .bodyweight, primaryMuscle: .chest, localizationKey: "exercise.name.inclinePushUp", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Chest Dip (Bar)", equipment: .bodyweight, primaryMuscle: .chest, localizationKey: "exercise.name.chestDipBar", equipmentRequirement: .item(.pullUpBar)),
        ExerciseTemplateSpec(name: "Wide-Grip Chest Dip", equipment: .bodyweight, primaryMuscle: .chest, localizationKey: "exercise.name.wideGripChestDip", equipmentRequirement: .item(.pullUpBar)),
        ExerciseTemplateSpec(name: "Barbell One-Arm Bent-Over Row", equipment: .barbell, primaryMuscle: .back, localizationKey: "exercise.name.barbellOneArmBentOverRow", equipmentRequirement: .item(.barbell),
                             movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Cable Lat Pulldown (Full ROM)", equipment: .cable, primaryMuscle: .back, localizationKey: "exercise.name.cableLatPulldownFull", equipmentRequirement: .item(.cableStation),
                             movementPattern: .verticalPull),
        ExerciseTemplateSpec(name: "Cable Pulldown", equipment: .cable, primaryMuscle: .back, localizationKey: "exercise.name.cablePulldown", equipmentRequirement: .item(.cableStation),
                             movementPattern: .verticalPull),
        ExerciseTemplateSpec(name: "Reverse-Grip Pull-Up", equipment: .bodyweight, primaryMuscle: .back, localizationKey: "exercise.name.reverseGripPullUp", equipmentRequirement: .item(.pullUpBar),
                             baselineMinBand: .low,
                             movementPattern: .verticalPull),
        ExerciseTemplateSpec(name: "Suspended Row (TRX)", equipment: .bodyweight, primaryMuscle: .back, localizationKey: "exercise.name.suspendedRow", equipmentRequirement: .item(.pullUpBar),
                             movementPattern: .horizontalPull),
        ExerciseTemplateSpec(name: "Machine Front Pulldown", equipment: .machine, primaryMuscle: .back, localizationKey: "exercise.name.leverFrontPulldown", equipmentRequirement: .item(.machineStation),
                             movementPattern: .verticalPull),
        ExerciseTemplateSpec(name: "Hyperextension", equipment: .bodyweight, primaryMuscle: .back, localizationKey: "exercise.name.hyperextension", equipmentRequirement: .all([]),
                             movementPattern: .spinalExtension),
        ExerciseTemplateSpec(name: "Floor Back Extension", equipment: .bodyweight, primaryMuscle: .back,
                             difficultyLevel: .beginner,
                             localizationKey: "exercise.name.floorBackExtension",
                             equipmentRequirement: .all([]),
                             movementPattern: .spinalExtension),
        ExerciseTemplateSpec(name: "Smith Machine Standing Press", equipment: .machine, primaryMuscle: .shoulders, localizationKey: "exercise.name.smithStandingMilitaryPress", equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Dumbbell One-Arm Lateral Raise", equipment: .dumbbell, primaryMuscle: .shoulders, localizationKey: "exercise.name.dumbbellOneArmLateralRaise", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Dumbbell Rear Delt Fly", equipment: .dumbbell, primaryMuscle: .shoulders, localizationKey: "exercise.name.dumbbellRearFly", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Dumbbell Incline Rear Lateral Raise", equipment: .dumbbell, primaryMuscle: .shoulders, localizationKey: "exercise.name.dumbbellInclineRearLateralRaise", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Dumbbell Single-Arm Overhead Carry", equipment: .dumbbell, primaryMuscle: .shoulders, localizationKey: "exercise.name.dumbbellSingleArmOverheadCarry", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Machine Reverse Fly", equipment: .machine, primaryMuscle: .shoulders, localizationKey: "exercise.name.leverSeatedReverseFly", equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Barbell Alternating Curl", equipment: .barbell, primaryMuscle: .biceps, localizationKey: "exercise.name.barbellAlternateBicepsCurl", equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Prone Incline Curl", equipment: .barbell, primaryMuscle: .biceps, localizationKey: "exercise.name.barbellProneInclineCurl", equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Dumbbell Alternating Curl", equipment: .dumbbell, primaryMuscle: .biceps, localizationKey: "exercise.name.dumbbellAlternateBicepsCurl", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Dumbbell Seated Curl", equipment: .dumbbell, primaryMuscle: .biceps, localizationKey: "exercise.name.dumbbellSeatedBicepCurl", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Dumbbell Cross-Body Hammer Curl", equipment: .dumbbell, primaryMuscle: .biceps, localizationKey: "exercise.name.dumbbellCrossBodyHammerCurl", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Barbell Close-Grip Skull Crusher", equipment: .barbell, primaryMuscle: .triceps, localizationKey: "exercise.name.barbellSkullCrusherCloseGrip", equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Seated Overhead Triceps Extension", equipment: .barbell, primaryMuscle: .triceps, localizationKey: "exercise.name.barbellSeatedTricepsExtension", equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Standing Overhead Triceps Extension", equipment: .barbell, primaryMuscle: .triceps, localizationKey: "exercise.name.barbellStandingTricepsExtension", equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Cable Pushdown (Bar)", equipment: .cable, primaryMuscle: .triceps, localizationKey: "exercise.name.cablePushdownBar", equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Pushdown (Rope)", equipment: .cable, primaryMuscle: .triceps, localizationKey: "exercise.name.cablePushdownRope", equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Overhead Triceps Ext. (Rope)", equipment: .cable, primaryMuscle: .triceps, localizationKey: "exercise.name.cableOverheadTricepsExtRope", equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Dumbbell Standing Triceps Extension", equipment: .dumbbell, primaryMuscle: .triceps, localizationKey: "exercise.name.dumbbellStandingTricepsExt", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Dumbbell Lying Triceps Extension", equipment: .dumbbell, primaryMuscle: .triceps, localizationKey: "exercise.name.dumbbellLyingTricepsExt", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Dumbbell One-Arm Wrist Curl", equipment: .dumbbell, primaryMuscle: .biceps,
                             systemicFatigueFactor: 0.05, localMuscleDamageFactor: 0.15, cnsDemandFactor: 0.05, axialLoadFactor: 0.00, technicalComplexityFactor: 0.15, recoveryClass: .low,
                             localizationKey: "exercise.name.dumbbellOneArmWristCurl", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Wrist Roller", equipment: .bodyweight, primaryMuscle: .biceps,
                             systemicFatigueFactor: 0.05, localMuscleDamageFactor: 0.15, cnsDemandFactor: 0.05, axialLoadFactor: 0.00, technicalComplexityFactor: 0.15, recoveryClass: .low,
                             localizationKey: "exercise.name.wristRoller", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Barbell Full Squat", equipment: .barbell, primaryMuscle: .quads, localizationKey: "exercise.name.barbellFullSquat", equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Clean-Grip Front Squat", equipment: .barbell, primaryMuscle: .quads, localizationKey: "exercise.name.barbellCleanGripFrontSquat", equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Walking Lunge", equipment: .bodyweight, primaryMuscle: .quads, localizationKey: "exercise.name.walkingLunge", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Split Squat", equipment: .bodyweight, primaryMuscle: .quads, localizationKey: "exercise.name.splitSquat", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "45° Leg Press", equipment: .machine, primaryMuscle: .quads, localizationKey: "exercise.name.sled45LegPress", equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "45° Wide-Stance Leg Press", equipment: .machine, primaryMuscle: .quads, localizationKey: "exercise.name.sled45LegWidePress", equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Glute Bridge (on Bench)", equipment: .bodyweight, primaryMuscle: .glutes, localizationKey: "exercise.name.gluteBridgeBench", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Dumbbell Single-Leg Deadlift", equipment: .dumbbell, primaryMuscle: .hamstrings, localizationKey: "exercise.name.dumbbellSingleLegDeadlift", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Barbell Straight-Leg Deadlift", equipment: .barbell, primaryMuscle: .hamstrings, localizationKey: "exercise.name.barbellStraightLegDeadlift", equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Overhead Squat", equipment: .barbell, primaryMuscle: .quads, localizationKey: "exercise.name.barbellOverheadSquat", equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Dumbbell Stiff-Leg Deadlift", equipment: .dumbbell, primaryMuscle: .hamstrings, localizationKey: "exercise.name.dumbbellStiffLegDeadlift", equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Suspended Split Squat", equipment: .bodyweight, primaryMuscle: .quads, localizationKey: "exercise.name.suspendedSplitSquat", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Calf Raise (Staircase)", equipment: .bodyweight, primaryMuscle: .calves, localizationKey: "exercise.name.stairCaseCalfRaise", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "45° Calf Press", equipment: .machine, primaryMuscle: .calves, localizationKey: "exercise.name.sled45CalfPress", equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Sled Leg Press Calf Raise", equipment: .machine, primaryMuscle: .calves, localizationKey: "exercise.name.sledCalfPressLegPress", equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Donkey Calf Raise", equipment: .bodyweight, primaryMuscle: .calves, localizationKey: "exercise.name.donkeyCalfRaise", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Dead Bug", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.deadBug", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Weighted Russian Twist", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.weightedRussianTwist", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Hanging Straight Leg Raise", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.hangingStraightLegRaise", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Vertical Leg Raise", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.verticalLegRaise", equipmentRequirement: .item(.pullUpBar)),
        ExerciseTemplateSpec(name: "Captain's Chair Straight Leg Raise", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.captainsChairStraightLegRaise", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Plank with Twist", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.frontPlankWithTwist", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Incline Side Plank", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.inclineSidePlank", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Weighted Plank", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.weightedFrontPlank", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Cross-Body Crunch", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.crossBodyCrunch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Band Bicycle Crunch", equipment: .band, primaryMuscle: .core, localizationKey: "exercise.name.bandBicycleCrunch", equipmentRequirement: .item(.resistanceBand)),
        ExerciseTemplateSpec(name: "Jackknife Sit-Up", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.jackknifeSitUp", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Standing Wheel Rollout", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.standingWheelRollout", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Barbell Rollout", equipment: .barbell, primaryMuscle: .core, localizationKey: "exercise.name.barbellRollout", equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Roller Body Saw", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.rollerBodySaw", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Butt-Ups", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.buttUps", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Seated Leg Raise", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.seatedLegRaise", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Hanging Pike", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.hangingPike", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Suspended Abdominal Fallout", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.suspendedAbdominalFallout", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Jump Rope", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.jumpRope", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Cross Trainer (Cycling)", equipment: .machine, primaryMuscle: .core, localizationKey: "exercise.name.cycleCrossTrainer", equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Stationary Bike (Easy)", equipment: .machine, primaryMuscle: .core, localizationKey: "exercise.name.stationaryBikeWalk", equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Bear Crawl", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.bearCrawl", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Skater Hops", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.skaterHops", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Star Jump", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.starJump", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "High Knee Against Wall", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.highKneeAgainstWall", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Hamstring Stretch", equipment: .bodyweight, primaryMuscle: .hamstrings, localizationKey: "exercise.name.hamstringStretch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Calf Stretch (Wall)", equipment: .bodyweight, primaryMuscle: .calves, localizationKey: "exercise.name.calfStretchWall", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Calf Push Stretch (Wall)", equipment: .bodyweight, primaryMuscle: .calves, localizationKey: "exercise.name.calfPushStretchWall", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Hip Flexor Stretch (Ball)", equipment: .bodyweight, primaryMuscle: .quads, localizationKey: "exercise.name.hipFlexorStretchBall", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Kneeling Lat Stretch", equipment: .bodyweight, primaryMuscle: .back, localizationKey: "exercise.name.kneelingLatStretch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Chest Stretch (Ball)", equipment: .bodyweight, primaryMuscle: .chest, localizationKey: "exercise.name.chestStretchBall", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Overhead Triceps Stretch", equipment: .bodyweight, primaryMuscle: .triceps, localizationKey: "exercise.name.overheadTricepsStretch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Neck Side Stretch", equipment: .bodyweight, primaryMuscle: .back, localizationKey: "exercise.name.neckSideStretch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Seated Piriformis Stretch", equipment: .bodyweight, primaryMuscle: .glutes, localizationKey: "exercise.name.seatedPiriformisStretch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Runner's Stretch", equipment: .bodyweight, primaryMuscle: .hamstrings, localizationKey: "exercise.name.runnersStretch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Spine Stretch", equipment: .bodyweight, primaryMuscle: .core, localizationKey: "exercise.name.spineStretch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Back & Pec Stretch", equipment: .bodyweight, primaryMuscle: .chest, localizationKey: "exercise.name.backPecStretch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Behind-Head Chest Stretch", equipment: .bodyweight, primaryMuscle: .chest, localizationKey: "exercise.name.behindHeadChestStretch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Seated Lower Back Stretch", equipment: .bodyweight, primaryMuscle: .back, localizationKey: "exercise.name.seatedLowerBackStretch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Peroneals Stretch", equipment: .bodyweight, primaryMuscle: .calves, localizationKey: "exercise.name.peronealsStretch", equipmentRequirement: .all([])),

        // ── ISSUE #349: 106 neue Standardübungen ──────────────────────────────────
        // ── Runde 1: Lücken im Katalog ────────────────────────────────────────────

        // Adduktoren / Abduktoren → .glutes (kein neues MuscleGroup-Case)
        ExerciseTemplateSpec(name: "Lever Seated Hip Abduction", equipment: .machine, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.leverSeatedHipAbduction",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Lever Seated Hip Adduction", equipment: .machine, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.leverSeatedHipAdduction",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Cable Hip Adduction", equipment: .cable, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.cableHipAdduction",
                             equipmentRequirement: .all([.item(.cableStation), .item(.ankleStrap)])),
        ExerciseTemplateSpec(name: "Band Seated Hip Abduction", equipment: .band, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.bandSeatedHipAbduction",
                             equipmentRequirement: .item(.resistanceBand)),
        ExerciseTemplateSpec(name: "Side Hip Abduction", equipment: .bodyweight, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.sideHipAbduction", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Side-Lying Hip Adduction", equipment: .bodyweight, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.sideLyingHipAdduction", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Side Plank Hip Adduction", equipment: .bodyweight, primaryMuscle: .glutes, difficultyLevel: .intermediate, localizationKey: "exercise.name.sidePlankHipAdduction", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Side Bridge Hip Abduction", equipment: .bodyweight, primaryMuscle: .glutes, difficultyLevel: .intermediate, localizationKey: "exercise.name.sideBridgeHipAbduction", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Straight Leg Outer Hip Abductor", equipment: .bodyweight, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.straightLegOuterHipAbductor", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Monster Walk", equipment: .band, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.monsterWalk",
                             equipmentRequirement: .item(.resistanceBand)),

        // Gesäß
        ExerciseTemplateSpec(name: "Barbell Hip Thrust on Bench", equipment: .barbell, primaryMuscle: .glutes,
                             systemicFatigueFactor: 0.45, localMuscleDamageFactor: 0.50, cnsDemandFactor: 0.40, axialLoadFactor: 0.15, technicalComplexityFactor: 0.35, recoveryClass: .medium,
                             localizationKey: "exercise.name.barbellHipThrustOnBench",
                             equipmentRequirement: .all([.item(.barbell), .any([.item(.flatBench), .item(.adjustableBench)])])),
        ExerciseTemplateSpec(name: "Barbell Glute Bridge", equipment: .barbell, primaryMuscle: .glutes,
                             systemicFatigueFactor: 0.40, localMuscleDamageFactor: 0.45, cnsDemandFactor: 0.35, axialLoadFactor: 0.10, technicalComplexityFactor: 0.30, recoveryClass: .medium,
                             localizationKey: "exercise.name.barbellGluteBridge",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Cable Standing Hip Extension", equipment: .cable, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.cableStandingHipExtension",
                             equipmentRequirement: .all([.item(.cableStation), .item(.ankleStrap)])),
        ExerciseTemplateSpec(name: "Band Bent-Over Hip Extension", equipment: .band, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.bandBentOverHipExtension",
                             equipmentRequirement: .item(.resistanceBand)),
        ExerciseTemplateSpec(name: "Lever Hip Extension", equipment: .machine, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.leverHipExtension",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Lever Reverse Hyperextension", equipment: .machine, primaryMuscle: .glutes, difficultyLevel: .intermediate, localizationKey: "exercise.name.leverReverseHyperextension",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Band Hip Thrust (Kneeling)", equipment: .band, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.bandHipThrustKneeling",
                             equipmentRequirement: .item(.resistanceBand)),
        ExerciseTemplateSpec(name: "Glute Bridge March", equipment: .bodyweight, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.gluteBridgeMarch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Curtsy Squat", equipment: .bodyweight, primaryMuscle: .glutes, difficultyLevel: .intermediate, localizationKey: "exercise.name.curtsySquat", equipmentRequirement: .all([])),

        // Beinbeuger / Waden
        ExerciseTemplateSpec(name: "Lever Kneeling Leg Curl", equipment: .machine, primaryMuscle: .hamstrings, difficultyLevel: .beginner, localizationKey: "exercise.name.leverKneelingLegCurl",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Lever Seated Calf Raise", equipment: .machine, primaryMuscle: .calves, difficultyLevel: .beginner, localizationKey: "exercise.name.leverSeatedCalfRaise",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Lever Standing Calf Raise", equipment: .machine, primaryMuscle: .calves, difficultyLevel: .beginner, localizationKey: "exercise.name.leverStandingCalfRaise",
                             equipmentRequirement: .item(.machineStation)),

        // Smith Machine
        ExerciseTemplateSpec(name: "Smith Machine Bench Press", equipment: .machine, primaryMuscle: .chest,
                             systemicFatigueFactor: 0.50, localMuscleDamageFactor: 0.55, cnsDemandFactor: 0.45, axialLoadFactor: 0.15, technicalComplexityFactor: 0.30, recoveryClass: .medium,
                             localizationKey: "exercise.name.smithMachineBenchPress",
                             equipmentRequirement: .item(.smithMachine)),
        ExerciseTemplateSpec(name: "Smith Machine Incline Bench Press", equipment: .machine, primaryMuscle: .chest,
                             systemicFatigueFactor: 0.45, localMuscleDamageFactor: 0.50, cnsDemandFactor: 0.40, axialLoadFactor: 0.15, technicalComplexityFactor: 0.30, recoveryClass: .medium,
                             localizationKey: "exercise.name.smithMachineInclineBenchPress",
                             equipmentRequirement: .item(.smithMachine)),
        ExerciseTemplateSpec(name: "Smith Machine Deadlift", equipment: .machine, primaryMuscle: .back,
                             systemicFatigueFactor: 0.55, localMuscleDamageFactor: 0.55, cnsDemandFactor: 0.45, axialLoadFactor: 0.35, technicalComplexityFactor: 0.35, recoveryClass: .high,
                             localizationKey: "exercise.name.smithMachineDeadlift",
                             equipmentRequirement: .item(.smithMachine)),
        ExerciseTemplateSpec(name: "Smith Machine Shrug", equipment: .machine, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.smithMachineShrug",
                             equipmentRequirement: .item(.smithMachine)),
        ExerciseTemplateSpec(name: "Smith Machine Bent-Over Row", equipment: .machine, primaryMuscle: .back,
                             systemicFatigueFactor: 0.45, localMuscleDamageFactor: 0.50, cnsDemandFactor: 0.40, axialLoadFactor: 0.25, technicalComplexityFactor: 0.35, recoveryClass: .medium,
                             localizationKey: "exercise.name.smithMachineBentOverRow",
                             equipmentRequirement: .item(.smithMachine)),

        // Schulter / Nacken
        ExerciseTemplateSpec(name: "Cable Shrug", equipment: .cable, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.cableShrug",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Lever Shrug", equipment: .machine, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.leverShrug",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Cable Rear Delt Row (Rope)", equipment: .cable, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.cableRearDeltRow",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Dumbbell Upright Row", equipment: .dumbbell, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellUprightRow",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Cable Upright Row", equipment: .cable, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.cableUprightRow",
                             equipmentRequirement: .item(.cableStation)),

        // Schulterblatt
        ExerciseTemplateSpec(name: "Scapula Push-Up", equipment: .bodyweight, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.scapulaPushUp", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Scapular Pull-Up", equipment: .bodyweight, primaryMuscle: .back, difficultyLevel: .intermediate, localizationKey: "exercise.name.scapularPullUp",
                             equipmentRequirement: .item(.pullUpBar)),

        // Rücken
        ExerciseTemplateSpec(name: "Pull-Up (Neutral Grip)", equipment: .bodyweight, primaryMuscle: .back, difficultyLevel: .intermediate, localizationKey: "exercise.name.pullUpNeutralGrip",
                             equipmentRequirement: .item(.pullUpBar)),
        ExerciseTemplateSpec(name: "Weighted Pull-Up", equipment: .bodyweight, primaryMuscle: .back, difficultyLevel: .advanced,
                             systemicFatigueFactor: 0.55, localMuscleDamageFactor: 0.60, cnsDemandFactor: 0.50, axialLoadFactor: 0.10, technicalComplexityFactor: 0.45, recoveryClass: .high,
                             localizationKey: "exercise.name.weightedPullUp",
                             equipmentRequirement: .item(.pullUpBar)),
        ExerciseTemplateSpec(name: "Lever Back Extension", equipment: .machine, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.leverBackExtension",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Lever Seated Row", equipment: .machine, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.leverSeatedRow",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Lever High Row", equipment: .machine, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.leverHighRow",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Lever Pullover", equipment: .machine, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.leverPullover",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Barbell Rack Pull", equipment: .barbell, primaryMuscle: .back,
                             systemicFatigueFactor: 0.60, localMuscleDamageFactor: 0.60, cnsDemandFactor: 0.55, axialLoadFactor: 0.45, technicalComplexityFactor: 0.45, recoveryClass: .high,
                             localizationKey: "exercise.name.barbellRackPull",
                             equipmentRequirement: .all([.item(.barbell), .item(.rack)])),

        // Brust
        ExerciseTemplateSpec(name: "Dumbbell Decline Bench Press", equipment: .dumbbell, primaryMuscle: .chest, difficultyLevel: .intermediate, localizationKey: "exercise.name.dumbbellDeclineBenchPress",
                             equipmentRequirement: .all([.item(.dumbbell, minimumCount: 2), .item(.adjustableBench)])),
        ExerciseTemplateSpec(name: "Dumbbell Decline Fly", equipment: .dumbbell, primaryMuscle: .chest, difficultyLevel: .intermediate, localizationKey: "exercise.name.dumbbellDeclineFly",
                             equipmentRequirement: .all([.item(.dumbbell, minimumCount: 2), .item(.adjustableBench)])),
        ExerciseTemplateSpec(name: "Lever Incline Chest Press", equipment: .machine, primaryMuscle: .chest, difficultyLevel: .beginner, localizationKey: "exercise.name.leverInclineChestPress",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Cable Incline Fly", equipment: .cable, primaryMuscle: .chest, difficultyLevel: .intermediate, localizationKey: "exercise.name.cableInclineFly",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Archer Push-Up", equipment: .bodyweight, primaryMuscle: .chest, difficultyLevel: .advanced, localizationKey: "exercise.name.archerPushUp", equipmentRequirement: .all([])),

        // Bizeps
        ExerciseTemplateSpec(name: "EZ Bar Curl", equipment: .barbell, primaryMuscle: .biceps, difficultyLevel: .beginner, localizationKey: "exercise.name.ezBarCurl",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Preacher Curl", equipment: .barbell, primaryMuscle: .biceps, difficultyLevel: .beginner, localizationKey: "exercise.name.barbellPreacherCurl",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Dumbbell Preacher Curl", equipment: .dumbbell, primaryMuscle: .biceps, difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellPreacherCurl",
                             equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Dumbbell Incline Hammer Curl", equipment: .dumbbell, primaryMuscle: .biceps, difficultyLevel: .intermediate, localizationKey: "exercise.name.dumbbellInclineHammerCurl",
                             equipmentRequirement: .all([.item(.dumbbell, minimumCount: 2), .item(.adjustableBench)])),

        // Rumpf
        ExerciseTemplateSpec(name: "Dumbbell Side Bend", equipment: .dumbbell, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellSideBend",
                             equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Cable Side Bend", equipment: .cable, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.cableSideBend",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Decline Crunch", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .intermediate, localizationKey: "exercise.name.declineCrunch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Hanging Oblique Knee Raise", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .intermediate, localizationKey: "exercise.name.hangingObliqueKneeRaise",
                             equipmentRequirement: .item(.pullUpBar)),
        ExerciseTemplateSpec(name: "Lever Seated Crunch", equipment: .machine, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.leverSeatedCrunch",
                             equipmentRequirement: .item(.machineStation)),

        // ── Runde 2: Bekannte Standardübungen ─────────────────────────────────────

        // Brust
        ExerciseTemplateSpec(name: "Wall Push-Up", equipment: .bodyweight, primaryMuscle: .chest, difficultyLevel: .beginner, localizationKey: "exercise.name.wallPushUp", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Clap Push-Up", equipment: .bodyweight, primaryMuscle: .chest, difficultyLevel: .advanced, localizationKey: "exercise.name.clapPushUp", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Suspended Push-Up", equipment: .bodyweight, primaryMuscle: .chest, difficultyLevel: .intermediate, localizationKey: "exercise.name.suspendedPushUp",
                             equipmentRequirement: .item(.pullUpBar)),
        ExerciseTemplateSpec(name: "Medicine Ball Chest Pass", equipment: .bodyweight, primaryMuscle: .chest, difficultyLevel: .intermediate, localizationKey: "exercise.name.medicineBallChestPass",
                             equipmentRequirement: .item(.medicineBall)),

        // Rücken
        ExerciseTemplateSpec(name: "Band Assisted Pull-Up", equipment: .band, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.bandAssistedPullUp",
                             equipmentRequirement: .all([.item(.pullUpBar), .item(.resistanceBand)])),
        ExerciseTemplateSpec(name: "Cable One-Arm Pulldown", equipment: .cable, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.cableOneArmPulldown",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Barbell Reverse-Grip Bent-Over Row", equipment: .barbell, primaryMuscle: .back,
                             systemicFatigueFactor: 0.50, localMuscleDamageFactor: 0.55, cnsDemandFactor: 0.45, axialLoadFactor: 0.30, technicalComplexityFactor: 0.40, recoveryClass: .medium,
                             localizationKey: "exercise.name.barbellReverseGripBentOverRow",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Dumbbell Incline Y-Raise", equipment: .dumbbell, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellInclineYRaise",
                             equipmentRequirement: .all([.item(.dumbbell, minimumCount: 2), .item(.adjustableBench)])),
        ExerciseTemplateSpec(name: "Upward Facing Dog", equipment: .bodyweight, primaryMuscle: .back, difficultyLevel: .beginner, localizationKey: "exercise.name.upwardFacingDog", equipmentRequirement: .all([])),

        // Schultern
        ExerciseTemplateSpec(name: "Lever Lateral Raise", equipment: .machine, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.leverLateralRaise",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Barbell Front Raise", equipment: .barbell, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.barbellFrontRaise",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Weighted Front Raise", equipment: .bodyweight, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.weightedFrontRaise", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Band Reverse Fly", equipment: .band, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.bandReverseFly",
                             equipmentRequirement: .item(.resistanceBand)),
        ExerciseTemplateSpec(name: "Cable Standing External Rotation", equipment: .cable, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.cableStandingExternalRotation",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Dumbbell Lying External Rotation", equipment: .dumbbell, primaryMuscle: .shoulders, difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellLyingExternalRotation",
                             equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Dumbbell One-Arm Shoulder Press", equipment: .dumbbell, primaryMuscle: .shoulders, difficultyLevel: .intermediate, localizationKey: "exercise.name.dumbbellOneArmShoulderPress",
                             equipmentRequirement: .item(.dumbbell)),

        // Bizeps
        ExerciseTemplateSpec(name: "Barbell Drag Curl", equipment: .barbell, primaryMuscle: .biceps, difficultyLevel: .beginner, localizationKey: "exercise.name.barbellDragCurl",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Dumbbell Zottman Curl", equipment: .dumbbell, primaryMuscle: .biceps, difficultyLevel: .intermediate, localizationKey: "exercise.name.dumbbellZottmanCurl",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Lever Bicep Curl", equipment: .machine, primaryMuscle: .biceps, difficultyLevel: .beginner, localizationKey: "exercise.name.leverBicepCurl",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Cable Overhead Curl", equipment: .cable, primaryMuscle: .biceps, difficultyLevel: .intermediate, localizationKey: "exercise.name.cableOverheadCurl",
                             equipmentRequirement: .item(.cableStation)),

        // Trizeps
        ExerciseTemplateSpec(name: "Bench Dip", equipment: .bodyweight, primaryMuscle: .triceps, difficultyLevel: .beginner, localizationKey: "exercise.name.benchDip",
                             equipmentRequirement: .any([.item(.flatBench), .item(.adjustableBench)])),
        ExerciseTemplateSpec(name: "Lever Seated Dip", equipment: .machine, primaryMuscle: .triceps, difficultyLevel: .beginner, localizationKey: "exercise.name.leverSeatedDip",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Lever Triceps Extension", equipment: .machine, primaryMuscle: .triceps, difficultyLevel: .beginner, localizationKey: "exercise.name.leverTricepsExtension",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Cable One-Arm Tricep Pushdown", equipment: .cable, primaryMuscle: .triceps, difficultyLevel: .beginner, localizationKey: "exercise.name.cableOneArmTricepPushdown",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Cable Reverse-Grip Pushdown", equipment: .cable, primaryMuscle: .triceps, difficultyLevel: .beginner, localizationKey: "exercise.name.cableReverseGripPushdown",
                             equipmentRequirement: .item(.cableStation)),
        ExerciseTemplateSpec(name: "Weighted Dips", equipment: .bodyweight, primaryMuscle: .triceps, difficultyLevel: .advanced,
                             systemicFatigueFactor: 0.50, localMuscleDamageFactor: 0.55, cnsDemandFactor: 0.45, axialLoadFactor: 0.10, technicalComplexityFactor: 0.40, recoveryClass: .high,
                             localizationKey: "exercise.name.weightedDips",
                             equipmentRequirement: .item(.pullUpBar)),

        // Beine
        ExerciseTemplateSpec(name: "Dumbbell Squat", equipment: .dumbbell, primaryMuscle: .quads, difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellSquat",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Barbell Wide Squat", equipment: .barbell, primaryMuscle: .quads,
                             systemicFatigueFactor: 0.60, localMuscleDamageFactor: 0.60, cnsDemandFactor: 0.55, axialLoadFactor: 0.40, technicalComplexityFactor: 0.45, recoveryClass: .high,
                             localizationKey: "exercise.name.barbellWideSquat",
                             equipmentRequirement: .all([.item(.barbell), .item(.rack)])),
        ExerciseTemplateSpec(name: "Barbell Box Squat", equipment: .barbell, primaryMuscle: .quads,
                             systemicFatigueFactor: 0.60, localMuscleDamageFactor: 0.60, cnsDemandFactor: 0.55, axialLoadFactor: 0.40, technicalComplexityFactor: 0.45, recoveryClass: .high,
                             localizationKey: "exercise.name.barbellBoxSquat",
                             equipmentRequirement: .all([.item(.barbell), .item(.rack)])),
        ExerciseTemplateSpec(name: "Barbell Step-Up", equipment: .barbell, primaryMuscle: .quads, difficultyLevel: .intermediate, localizationKey: "exercise.name.barbellStepUp",
                             equipmentRequirement: .all([.item(.barbell), .any([.item(.flatBench), .item(.adjustableBench)])])),
        ExerciseTemplateSpec(name: "Barbell Single-Leg Split Squat", equipment: .barbell, primaryMuscle: .quads, difficultyLevel: .advanced, localizationKey: "exercise.name.barbellSingleLegSplitSquat",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Sled Single-Leg Leg Press", equipment: .machine, primaryMuscle: .quads, difficultyLevel: .intermediate, localizationKey: "exercise.name.sledSingleLegLegPress",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Dumbbell Standing Calf Raise", equipment: .dumbbell, primaryMuscle: .calves, difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellStandingCalfRaise",
                             equipmentRequirement: .item(.dumbbell, minimumCount: 2)),
        ExerciseTemplateSpec(name: "Dumbbell Single-Leg Calf Raise", equipment: .dumbbell, primaryMuscle: .calves, difficultyLevel: .beginner, localizationKey: "exercise.name.dumbbellSingleLegCalfRaise",
                             equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Weighted Cossack Squat", equipment: .bodyweight, primaryMuscle: .quads, difficultyLevel: .intermediate, localizationKey: "exercise.name.weightedCossackSquat", equipmentRequirement: .all([])),

        // Rumpf
        ExerciseTemplateSpec(name: "Air Bike", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.airBike", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Alternate Heel Toucher", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.alternateHeelToucher", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Flutter Kicks", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.flutterKicks", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Decline Sit-Up", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .intermediate, localizationKey: "exercise.name.declineSitUp", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Inchworm", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .intermediate, localizationKey: "exercise.name.inchworm", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Band Pallof Press", equipment: .band, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.bandPallofPress",
                             equipmentRequirement: .all([.item(.resistanceBand), .item(.anchorPoint)])),
        ExerciseTemplateSpec(name: "Oblique Crunch", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.obliqueCrunch", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Shoulder Tap", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.shoulderTap", equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Landmine Rotation", equipment: .barbell, primaryMuscle: .core, difficultyLevel: .intermediate, localizationKey: "exercise.name.landmineRotation",
                             equipmentRequirement: .all([.item(.barbell), .item(.landmine)])),
        ExerciseTemplateSpec(name: "Weighted Crunch", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .beginner, localizationKey: "exercise.name.weightedCrunch", equipmentRequirement: .all([])),

        // Ganzkörper / Kondition
        ExerciseTemplateSpec(name: "Barbell Thruster", equipment: .barbell, primaryMuscle: .quads,
                             systemicFatigueFactor: 0.75, localMuscleDamageFactor: 0.65, cnsDemandFactor: 0.65, axialLoadFactor: 0.35, technicalComplexityFactor: 0.60, recoveryClass: .high,
                             localizationKey: "exercise.name.barbellThruster",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Barbell Clean and Press", equipment: .barbell, primaryMuscle: .shoulders,
                             systemicFatigueFactor: 0.75, localMuscleDamageFactor: 0.65, cnsDemandFactor: 0.65, axialLoadFactor: 0.35, technicalComplexityFactor: 0.65, recoveryClass: .high,
                             localizationKey: "exercise.name.barbellCleanAndPress",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Dumbbell One-Arm Snatch", equipment: .dumbbell, primaryMuscle: .shoulders, difficultyLevel: .advanced, localizationKey: "exercise.name.dumbbellOneArmSnatch",
                             equipmentRequirement: .item(.dumbbell)),
        ExerciseTemplateSpec(name: "Kettlebell Sumo High Pull", equipment: .kettlebell, primaryMuscle: .shoulders, difficultyLevel: .intermediate, localizationKey: "exercise.name.kettlebellSumoHighPull",
                             equipmentRequirement: .item(.kettlebell)),
        ExerciseTemplateSpec(name: "Ski Ergometer", equipment: .machine, primaryMuscle: .core, difficultyLevel: .beginner, isCardio: true, localizationKey: "exercise.name.skiErgometer",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Jumping Jack", equipment: .bodyweight, primaryMuscle: .core, difficultyLevel: .beginner, isCardio: true, localizationKey: "exercise.name.jumpingJack", equipmentRequirement: .all([])),
        // ── ADDUCTORS / ABDUCTORS (Tranche 1 – Issue #349) ─────────────────
        ExerciseTemplateSpec(name: "Lever Seated Hip Abduction", equipment: .machine, primaryMuscle: .abductors, difficultyLevel: .beginner, localizationKey: "exercise.name.leverSeatedHipAbduction",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Lever Seated Hip Adduction", equipment: .machine, primaryMuscle: .adductors, difficultyLevel: .beginner, localizationKey: "exercise.name.leverSeatedHipAdduction",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Cable Hip Adduction", equipment: .cable, primaryMuscle: .adductors, difficultyLevel: .beginner, localizationKey: "exercise.name.cableHipAdduction",
                             equipmentRequirement: .all([.item(.cableStation), .item(.ankleStrap)])),
        ExerciseTemplateSpec(name: "Resistance Band Seated Hip Abduction", equipment: .band, primaryMuscle: .abductors, difficultyLevel: .beginner, localizationKey: "exercise.name.resistanceBandSeatedHipAbduction",
                             equipmentRequirement: .item(.resistanceBand)),
        ExerciseTemplateSpec(name: "Side Hip Abduction", equipment: .bodyweight, primaryMuscle: .abductors, difficultyLevel: .beginner, localizationKey: "exercise.name.sideHipAbduction",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Side Lying Hip Adduction", equipment: .bodyweight, primaryMuscle: .adductors, difficultyLevel: .beginner, localizationKey: "exercise.name.sideLyingHipAdduction",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Side Plank Hip Adduction", equipment: .bodyweight, primaryMuscle: .adductors, difficultyLevel: .intermediate, localizationKey: "exercise.name.sidePlankHipAdduction",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Side Bridge Hip Abduction", equipment: .bodyweight, primaryMuscle: .abductors, difficultyLevel: .intermediate, localizationKey: "exercise.name.sideBridgeHipAbduction",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Straight Leg Outer Hip Abduction", equipment: .bodyweight, primaryMuscle: .abductors, difficultyLevel: .beginner, localizationKey: "exercise.name.straightLegOuterHipAbduction",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Monster Walk", equipment: .band, primaryMuscle: .abductors, difficultyLevel: .beginner, localizationKey: "exercise.name.monsterWalk",
                             equipmentRequirement: .item(.resistanceBand)),

        // ── GLUTES – additional (Tranche 1 – Issue #349) ────────────────────
        ExerciseTemplateSpec(name: "Barbell Glute Bridge on Bench", equipment: .barbell, primaryMuscle: .glutes, difficultyLevel: .intermediate, localizationKey: "exercise.name.barbellGluteBridgeOnBench",
                             equipmentRequirement: .all([.item(.barbell), .any([.item(.flatBench), .item(.adjustableBench)])])),
        ExerciseTemplateSpec(name: "Barbell Glute Bridge", equipment: .barbell, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.barbellGluteBridge",
                             equipmentRequirement: .item(.barbell)),
        ExerciseTemplateSpec(name: "Cable Standing Hip Extension", equipment: .cable, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.cableStandingHipExtension",
                             equipmentRequirement: .all([.item(.cableStation), .item(.ankleStrap)])),
        ExerciseTemplateSpec(name: "Band Bent-Over Hip Extension", equipment: .band, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.bandBentOverHipExtension",
                             equipmentRequirement: .all([.item(.resistanceBand), .item(.anchorPoint)])),
        ExerciseTemplateSpec(name: "Lever Hip Extension", equipment: .machine, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.leverHipExtension",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Lever Reverse Hyperextension", equipment: .machine, primaryMuscle: .glutes, difficultyLevel: .intermediate, localizationKey: "exercise.name.leverReverseHyperextension",
                             equipmentRequirement: .item(.machineStation)),
        ExerciseTemplateSpec(name: "Resistance Band Hip Thrusts on Knees", equipment: .band, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.resistanceBandHipThrustsOnKnees",
                             equipmentRequirement: .item(.resistanceBand)),
        ExerciseTemplateSpec(name: "Glute Bridge March", equipment: .bodyweight, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.gluteBridgeMarch",
                             equipmentRequirement: .all([])),
        ExerciseTemplateSpec(name: "Curtsy Squat", equipment: .bodyweight, primaryMuscle: .glutes, difficultyLevel: .beginner, localizationKey: "exercise.name.curtsySquat",
                             equipmentRequirement: .all([])),

    ]

    public static let alternatives: [ExerciseSlug: [EnvironmentType: ExerciseSlug]] = validated([
        // ── CHEST ──────────────────────────────────────────────────────────
        "benchpress": [
            .homeGym:     "pushup",
            .noEquipment: "pushup"
        ],
        "inclineBenchPress": [
            .homeGym:     "pikePushup",
            .noEquipment: "pikePushup"
        ],
        "declineBenchPress": [
            .homeGym:     "declinePushUp",
            .noEquipment: "declinePushUp"
        ],
        "dumbbellBenchPress": [
            .homeGym:     "pushup",
            .noEquipment: "pushup"
        ],
        "dumbbellFlyFlat": [
            .homeGym:     "widePushup",
            .noEquipment: "widePushup"
        ],

        // ── BACK ───────────────────────────────────────────────────────────
        "deadlift": [
            .homeGym:     "dumbbellRDL",
            .noEquipment: "gluteBridge"
        ],
        "romanianDeadlift": [
            .homeGym:     "dumbbellRDL",
            .noEquipment: "bodyweightHipThrust"
        ],
        "barbellrow": [
            .homeGym:     "dumbbellBentOverRow"
        ],
        "pendlayRow": [
            .homeGym:     "dumbbellBentOverRow"
        ],

        // ── SHOULDERS ──────────────────────────────────────────────────────
        "overheadpress": [
            .homeGym:     "dumbbellShoulderPress",
            .noEquipment: "pikePushup"
        ],
        "dumbbellPushPress": [
            .noEquipment: "handstandPushup"
        ],
        "behindNeckPress": [
            .homeGym:     "dumbbellShoulderPress",
            .noEquipment: "pikePushup"
        ],
        "dumbbellShoulderPress": [
            .noEquipment: "pikePushup"
        ],

        // ── LEGS · QUADS ───────────────────────────────────────────────────
        "squat": [
            .homeGym:     "gobletSquat",
            .noEquipment: "bodyweightSquat"
        ],
        "frontSquat": [
            .homeGym:     "gobletSquat",
            .noEquipment: "bodyweightSquat"
        ],
        "gobletSquat": [
            .noEquipment: "bodyweightSquat"
        ],
        "bulgarianSplitSquatDB": [
            .noEquipment: "bodyweightLunge"
        ],
        "barbellLunge": [
            .homeGym:     "dumbbellLunge",
            .noEquipment: "bodyweightLunge"
        ],
        "dumbbellLunge": [
            .noEquipment: "bodyweightLunge"
        ],

        // ── LEGS · HAMSTRINGS / GLUTES ────────────────────────────────────
        "goodMorning": [
            .homeGym:     "dumbbellRDL",
            .noEquipment: "bodyweightHipThrust"
        ],

        // ── CALVES ─────────────────────────────────────────────────────────
        "barbellStandingCalfRaise": [
            .homeGym:     "bodyweightCalfRaise",
            .noEquipment: "bodyweightCalfRaise"
        ],

        // ── ARMS ───────────────────────────────────────────────────────────
        "barbellCurl": [
            .homeGym:     "bandCurl",
            .noEquipment: "pushup"
        ],
        "skullCrusher": [
            .homeGym:     "diamondPushup",
            .noEquipment: "diamondPushup"
        ],
        "closeGripBenchPress": [
            .homeGym:     "diamondPushup",
            .noEquipment: "diamondPushup"
        ],

        // ── MACHINES · CHEST ────────────────────────────────────────────────
        "machineInnerChestPress": [
            .homeGym:     "pushup",
            .noEquipment: "pushup"
        ],
        "cableCrossover": [
            .homeGym:     "widePushup",
            .noEquipment: "widePushup"
        ],

        // ── MACHINES / CABLES · BACK ────────────────────────────────────────
        "latPulldownClose": [
            .homeGym:     "dumbbellBentOverRow"
        ],

        // ── MACHINES / CABLES · SHOULDERS ──────────────────────────────────
        "leverSeatedReverseFly": [
            .homeGym:     "reverseFlyDB"
        ],
        "shoulderPressMachine": [
            .homeGym:     "dumbbellShoulderPress",
            .noEquipment: "pikePushup"
        ],

        // ── MACHINES · LEGS (QUADS) ────────────────────────────────────────
        "legpress": [
            .homeGym:     "gobletSquat",
            .noEquipment: "bodyweightSquat"
        ],
        // Kein Sissy Squat als Ersatz: zu hohe Knielast fuer Einsteiger.
        "legExtension": [
            .homeGym:     "gobletSquat",
            .noEquipment: "bodyweightLunge"
        ],
        "hackSquat": [
            .homeGym:     "dumbbellLunge",
            .noEquipment: "bodyweightSquat"
        ],

        // ── MACHINES · LEGS (HAMSTRINGS / GLUTES) ──────────────────────────
        "seatedLegCurl": [
            .homeGym:     "dumbbellRDL",
            .noEquipment: "bodyweightHipThrust"
        ],
        "lyingLegCurl": [
            .homeGym:     "dumbbellRDL",
            .noEquipment: "bodyweightHipThrust"
        ],

        // ── CABLES · ARMS ──────────────────────────────────────────────────
        "preacherCurl": [
            .homeGym:     "concentrationCurl",
            .noEquipment: "pushup"
        ],

        // ── CABLES · CORE ──────────────────────────────────────────────────
        "cableCrunch": [
            .homeGym:     "crunch",
            .noEquipment: "crunch"
        ],
        "hangingStraightLegRaise": [
            .homeGym:     "lyingLegRaise",
            .noEquipment: "lyingLegRaise"
        ],

        // ── CABLES / MACHINES · TEMPLATE EXERCISES ───────────────────────────────
        "seatedCableRow": [
            .homeGym:     "dumbbellBentOverRow"
        ],
        "cableLateralRaise": [
            .homeGym:     "lateralRaise",
            .noEquipment: "pikePushup"
        ],
        "cableCurl": [
            .homeGym:     "hammerCurl",
            .noEquipment: "pushup"
        ],
        "tricepPushdown": [
            .homeGym:     "dumbbellTricepKickback",
            .noEquipment: "diamondPushup"
        ],
        "cableOverheadTricepExtension": [
            .homeGym:     "dumbbellStandingTricepsExt",
            .noEquipment: "diamondPushup"
        ],
        "chestPressMachine": [
            .homeGym:     "pushup",
            .noEquipment: "pushup"
        ],
        "pecDeck": [
            .homeGym:     "widePushup",
            .noEquipment: "widePushup"
        ],
        "seatedCalfRaise": [
            .homeGym:     "bodyweightCalfRaise",
            .noEquipment: "bodyweightCalfRaise"
        ],

        // ── DUMBBELLS · BODYWEIGHT PATH ──────────────────────────────────────────
        "hammerCurl": [
            .noEquipment: "pushup"
        ],
        "bicepcurl": [
            .noEquipment: "pushup"
        ],
        "dumbbellInclineBenchPress": [
            .homeGym:     "pikePushup",
            .noEquipment: "pikePushup"
        ],
        "dumbbellFlyIncline": [
            .homeGym:     "widePushup",
            .noEquipment: "widePushup"
        ],

        "dumbbellRDL": [
            .noEquipment: "bodyweightHipThrust"
        ],
        "dumbbellSeatedCalfRaise": [
            .noEquipment: "bodyweightCalfRaise"
        ],
        "concentrationCurl": [
            .noEquipment: "pushup"
        ],
        "inclineDumbbellCurl": [
            .noEquipment: "pushup"
        ],
        "dumbbellStandingTricepsExt": [
            .noEquipment: "diamondPushup"
        ],
        "dumbbellTricepKickback": [
            .noEquipment: "diamondPushup"
        ],
        "cablePulldown": [
            .homeGym:     "dumbbellBentOverRow"
        ],
        "lateralRaise": [
            .noEquipment: "pikePushup"
        ],

        // ── MACHINES / CABLES · ADDITIONAL CATALOG ENTRIES ───────────────────────
        "barbellHackSquat": [
            .homeGym:     "dumbbellLunge",
            .noEquipment: "bodyweightSquat"
        ],
        "smithHackSquat": [
            .homeGym:     "dumbbellLunge",
            .noEquipment: "bodyweightSquat"
        ],
        "lyingLegExtension": [
            .homeGym:     "gobletSquat",
            .noEquipment: "bodyweightLunge"
        ],
        "standingLegCurl": [
            .homeGym:     "dumbbellRDL",
            .noEquipment: "bodyweightHipThrust"
        ],
        "cableStandingLegCurl": [
            .homeGym:     "dumbbellRDL",
            .noEquipment: "bodyweightHipThrust"
        ],
        "bandLyingLegCurl": [
            .homeGym:     "dumbbellRDL",
            .noEquipment: "bodyweightHipThrust"
        ],
        "verticalLegRaise": [
            .homeGym:     "lyingLegRaise",
            .noEquipment: "lyingLegRaise"
        ],
        "hangingLegRaise": [
            .homeGym:     "lyingLegRaise",
            .noEquipment: "lyingLegRaise"
        ],
        "neutralGripLatPulldown": [
            .homeGym:     "dumbbellBentOverRow"
        ],
        "cableBarLateralPulldown": [
            .homeGym:     "dumbbellBentOverRow"
        ],
        "cableLatPulldownFull": [
            .homeGym:     "dumbbellBentOverRow"
        ],
        "leverFrontPulldown": [
            .homeGym:     "dumbbellBentOverRow"
        ],
        "reverseCableFly": [
            .homeGym:     "reverseFlyDB"
        ],
        "cableSupineReverseFly": [
            .homeGym:     "reverseFlyDB"
        ],
        "cableCrossOverVariation": [
            .homeGym:     "widePushup",
            .noEquipment: "widePushup"
        ],
        "cableLowFly": [
            .homeGym:     "widePushup",
            .noEquipment: "widePushup"
        ],
        "cableStandingFly": [
            .homeGym:     "widePushup",
            .noEquipment: "widePushup"
        ],
        "treadmill": [
            .homeGym:     "easyRun",
            .noEquipment: "easyRun"
        ],
        "stairStepper": [
            .homeGym:     "easyRun",
            .noEquipment: "easyRun"
        ],
        "elliptical": [
            .homeGym:     "easyRun",
            .noEquipment: "easyRun"
        ],
        "cycleCrossTrainer": [
            .homeGym:     "easyRun",
            .noEquipment: "easyRun"
        ],
        "stationaryBike": [
            .homeGym:     "cycling",
            .noEquipment: "cycling"
        ],
        "stationaryBikeWalk": [
            .homeGym:     "cycling",
            .noEquipment: "cycling"
        ],
        "walkingInclineTreadmill": [
            .homeGym:     "warmupWalk",
            .noEquipment: "warmupWalk"
        ]
    ])

    private static func validated(_ table: [ExerciseSlug: [EnvironmentType: ExerciseSlug]]) -> [ExerciseSlug: [EnvironmentType: ExerciseSlug]] {
        #if DEBUG
        for (source, targets) in table {
            assert(bySlug[source] != nil, "alternatives: unbekannter Quell-Slug \(source)")
            for target in targets.values {
                assert(bySlug[target] != nil, "alternatives: unbekannter Ziel-Slug \(target) (Quelle \(source))")
            }
        }
        #endif
        return table
    }

    /// Resolves the best alternative for `exerciseName` in `environment`. Returns:
    ///   - `.swap(spec)`: a different exercise should replace the old one
    ///   - `.keep`: no mapping exists, leave the exercise in place (user will see
    ///     a Warn-Indicator in the UI)
    ///   - `.stayCompatible`: the exercise is already compatible with the target
    ///     environment, no swap needed
    ///
    /// Reihenfolge der Ersatzsuche: kuratierter Eintrag in `alternatives`, dann (nur
    /// `.homeGym`) die Heim-Suche `homeAlternative`. `.noEquipment` kennt bewusst nur
    /// kuratierte Ersatzuebungen (siehe `HyperextensionAuditRegressionTests`).
    /// `taken`: Namen, die der Tag schon traegt - ein Ersatz darf nie eine Dublette erzeugen.
    ///
    /// Namens-Bruecke fuer Aufrufer, die nur einen Namen halten (inkl. alter deutscher Namen); wer die Zeile
    /// bereits einem Katalogeintrag zugeordnet hat, ruft `resolveAlternative(forSlug:...)` direkt.
    public static func resolveAlternative(
        forExerciseName name: String,
        targetEnvironment env: EnvironmentType,
        excluding taken: Set<String> = []
    ) -> AlternativeResolution {
        resolveAlternative(forSlug: byName[name]?.slug, targetEnvironment: env, excluding: taken)
    }

    /// Wie `resolveAlternative(forExerciseName:...)`, aber ueber den stabilen Slug. `nil` oder ein unbekannter Slug
    /// heisst "Katalogeintrag nicht gefunden" und ergibt `.keep`.
    public static func resolveAlternative(
        forSlug slug: ExerciseSlug?,
        targetEnvironment env: EnvironmentType,
        excluding taken: Set<String> = []
    ) -> AlternativeResolution {
        let sourceSpec = slug.flatMap { bySlug[$0] }
        // Eine deaktivierte Quelluebung darf NIE stayCompatible
        // liefern, auch wenn ihr Equipment zur Umgebung passt - sonst bleibt
        // der Nutzer stillschweigend auf einer fachlich als falsch erkannten
        // Uebung (z.B. fehlende/falsche GIF) haengen, obwohl unten ein
        // aktiver Ersatz gefunden werden koennte. Faellt stattdessen in den
        // alternatives-Lookup durch; findet der keinen Ersatz, bleibt es bei
        // `.keep` (Uebung bleibt sichtbar/nutzbar, UI zeigt Warn-Indicator) -
        // Trainingshistorie/PRs/Plaene werden dadurch nicht angetastet.
        if let sourceSpec, !sourceSpec.isDeactivated, isCompatible(sourceSpec, with: env) {
            return .stayCompatible
        }

        if let altSlug = sourceSpec.flatMap({ alternatives[$0.slug]?[env] }),
           let altSpec = bySlug[altSlug],
           !altSpec.isDeactivated,
           !taken.contains(altSpec.name),
           isCompatible(altSpec, with: env) {
            return .swap(altSpec)
        }
        if env == .homeGym, let sourceSpec, let altSpec = homeAlternative(for: sourceSpec, excluding: taken) {
            return .swap(altSpec)
        }
        return .keep
    }

    /// Heim-Ersatz ohne kuratierten Eintrag: gleicher Muskel, gleiches Bewegungsmuster
    /// (`movementPattern` und `planPattern`), nie schwerer als das Original, nur Uebungen
    /// die zu Kurzhantel/Kugelhantel/Band/Koerpergewicht passen. Gewoehnliches Geraet vor Band
    /// vor Kugelhantel, dann `ExerciseAlternativeFinder.rankScore`, dann der Name (deterministisch).
    /// Keine Cardio- und keine Dehnuebung als Quelle.
    private static func homeAlternative(
        for source: ExerciseTemplateSpec,
        excluding taken: Set<String>
    ) -> ExerciseTemplateSpec? {
        guard !source.isCardio, source.planPattern != .stretch else { return nil }
        func level(_ difficulty: DifficultyLevel) -> Int { DifficultyLevel.allCases.firstIndex(of: difficulty) ?? 0 }
        func equipmentTier(_ spec: ExerciseTemplateSpec) -> Int {
            switch spec.equipment {
            case .kettlebell: return 2
            case .band: return 1
            default: return 0
            }
        }
        let sourcePattern = source.planPattern
        return all.filter {
            $0.name != source.name
                && !taken.contains($0.name)
                && !$0.isDeactivated
                && !$0.isCardio
                && $0.primaryMuscle == source.primaryMuscle
                && $0.movementPattern == source.movementPattern
                && $0.planPattern == sourcePattern
                && level($0.difficultyLevel) <= level(source.difficultyLevel)
                && isCompatible($0, with: .homeGym)
        }
        .min { lhs, rhs in
            if equipmentTier(lhs) != equipmentTier(rhs) { return equipmentTier(lhs) < equipmentTier(rhs) }
            let lhsScore = ExerciseAlternativeFinder.rankScore(lhs, replacing: source)
            let rhsScore = ExerciseAlternativeFinder.rankScore(rhs, replacing: source)
            return lhsScore != rhsScore ? lhsScore > rhsScore : lhs.name < rhs.name
        }
    }

    /// Whether an exercise's native equipment is doable in the target environment.
    /// Zuerst die grobe Geraeteklasse (`isEquipment`), dann die `equipmentRequirement`
    /// gegen die feste Annahme des Ortes (`impliedEquipmentProfile`) - eine Uebung ohne
    /// Anforderung zaehlt nur ueber ihre Klasse.
    private static func isCompatible(
        _ spec: ExerciseTemplateSpec,
        with env: EnvironmentType
    ) -> Bool {
        guard isEquipment(spec.equipment, compatibleWith: env) else { return false }
        guard let profile = impliedEquipmentProfile(for: env),
              let requirement = spec.equipmentRequirement
        else { return true }
        return requirement.evaluate(against: profile).isSatisfied
    }

    /// Ort ist nicht Ausstattung (siehe `UserEquipmentProfile`) - fuer den Ortswechsel gilt trotzdem
    /// eine feste Annahme: zuhause Kurzhanteln (2), Kugelhantel (1) und Band, sonst nichts (keine
    /// Bank, kein Rack, keine Klimmzugstange); ohne Ausstattung nichts. Studio (`nil`): alles da.
    static func impliedEquipmentProfile(for env: EnvironmentType) -> UserEquipmentProfile? {
        switch env {
        case .gym: return nil
        case .homeGym: return homeProfile
        case .noEquipment: return bareProfile
        }
    }

    private static let homeProfile = impliedProfile(
        present: [.dumbbell, .kettlebell, .resistanceBand],
        counts: [.dumbbell: 2, .kettlebell: 1]
    )
    private static let bareProfile = impliedProfile(present: [], counts: [:])

    private static func impliedProfile(present: Set<EquipmentItem>, counts: [EquipmentItem: Int]) -> UserEquipmentProfile {
        var availability: [EquipmentItem: EquipmentAvailability] = [:]
        for item in EquipmentItem.allCases {
            availability[item] = present.contains(item) ? .available : .unavailable
        }
        return UserEquipmentProfile(availability: availability, counts: counts)
    }

    /// Cross-module wrapper (DeltiqData → DeltiqCore): prüft Exercise-Kompatibilität
    /// inkl. `equipmentRequirement`, nicht nur `equipment`-Klasse.
    public static func isCompatibleWith(exerciseName name: String, environment env: EnvironmentType) -> Bool {
        isCompatibleWith(slug: byName[name]?.slug, environment: env)
    }

    /// Wie `isCompatibleWith(exerciseName:...)` ueber den Slug; `nil`/unbekannt zaehlt als nicht kompatibel.
    public static func isCompatibleWith(slug: ExerciseSlug?, environment env: EnvironmentType) -> Bool {
        guard let spec = slug.flatMap({ bySlug[$0] }) else { return false }
        return isCompatible(spec, with: env)
    }

    /// Publiche Variante derselben Check — wird von der UI fuer Bottom-Up-
    /// Konflikt-Detection benutzt: "Diese Maschinen-Uebung passt
    /// nicht zum Bodyweight-Plan — willst du den Plan auf Gym umstellen?"
    public static func isEquipment(
        _ equipment: Equipment,
        compatibleWith env: EnvironmentType
    ) -> Bool {
        switch env {
        case .gym:
            return true
        case .homeGym:
            return [.bodyweight, .dumbbell, .kettlebell, .band].contains(equipment)
        case .noEquipment:
            return equipment == .bodyweight
        }
    }
}

/// Result of an alternative lookup. Surfaces the three real cases as distinct
/// values so the UI can decide separately (swap → silent, keep → warning,
/// stayCompatible → no-op).
public enum AlternativeResolution: Equatable {
    case swap(ExerciseTemplateSpec)
    case keep
    case stayCompatible
}
