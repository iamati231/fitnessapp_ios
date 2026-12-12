#!/usr/bin/env python3
"""
Unabhaengiges Review PR #309, Phase 2 Teil 2 (Issue #308): neue Cable-
Uebungen fuer Quads/Hamstrings/Calves und neue Band-Uebungen fuer Chest/
Shoulders/Triceps/Hamstrings/Calves (ExerciseLibraryData.swift) sowie die
zwei neuen `TrainingTypeKind`-Faelle `.cable`/`.band` (PlanGeneratorInput.swift)
brauchen DE/EN/TR-Strings fuer Katalog-Anzeigename bzw. Schritt-1-Auswahlzeile.
"""
from __future__ import annotations
import json
from pathlib import Path

CATALOG = Path(__file__).resolve().parents[1] / "Sources" / "DeltiqUI" / "Resources" / "Localizable.xcstrings"

KEYS: dict[str, dict[str, str]] = {
    "exercise.name.cableCounterbalancedSquat": {
        "de": "Kabel-Kniebeuge (Gegengewicht)",
        "en": "Counterbalanced Cable Squat",
        "tr": "Kablo Karşı Ağırlıklı Squat",
    },
    "exercise.name.cableReverseLunge": {
        "de": "Kabel Ausfallschritt rückwärts",
        "en": "Cable Reverse Lunge",
        "tr": "Kablo Geri Hamle",
    },
    "exercise.name.cableStandingLegCurl": {
        "de": "Kabel Beinbeuge stehend",
        "en": "Standing Cable Leg Curl",
        "tr": "Ayakta Kablo Bacak Curl",
    },
    "exercise.name.cableRomanianDeadlift": {
        "de": "Kabel Rumänisches Kreuzheben",
        "en": "Cable Romanian Deadlift",
        "tr": "Kablo Romen Ölü Kaldırış",
    },
    "exercise.name.cableStandingCalfRaise": {
        "de": "Kabel Wadenheben stehend",
        "en": "Standing Cable Calf Raise",
        "tr": "Ayakta Kablo Baldır Kaldırma",
    },
    "exercise.name.cableSingleLegCalfRaise": {
        "de": "Kabel Wadenheben einbeinig",
        "en": "Single-Leg Cable Calf Raise",
        "tr": "Tek Bacak Kablo Baldır Kaldırma",
    },
    "exercise.name.bandPushUp": {
        "de": "Band Liegestütz",
        "en": "Banded Push-Up",
        "tr": "Bantlı Şınav",
    },
    "exercise.name.bandStandingChestPress": {
        "de": "Band Chest Press stehend",
        "en": "Standing Band Chest Press",
        "tr": "Ayakta Bant Göğüs Press",
    },
    "exercise.name.bandLateralRaise": {
        "de": "Band Seitheben",
        "en": "Band Lateral Raise",
        "tr": "Bant Yana Kaldırış",
    },
    "exercise.name.bandOverheadPress": {
        "de": "Band Schulterdrücken",
        "en": "Band Overhead Press",
        "tr": "Bant Omuz Press",
    },
    "exercise.name.bandTricepsPushdown": {
        "de": "Band Trizepsdrücken",
        "en": "Band Triceps Pushdown",
        "tr": "Bant Triceps Pushdown",
    },
    "exercise.name.bandTricepsKickback": {
        "de": "Band Kickback",
        "en": "Band Triceps Kickback",
        "tr": "Bant Triceps Kickback",
    },
    "exercise.name.bandLyingLegCurl": {
        "de": "Band Beinbeuge liegend",
        "en": "Lying Band Leg Curl",
        "tr": "Yatarak Bant Bacak Curl",
    },
    "exercise.name.bandRomanianDeadlift": {
        "de": "Band Rumänisches Kreuzheben",
        "en": "Band Romanian Deadlift",
        "tr": "Bant Romen Ölü Kaldırış",
    },
    "exercise.name.bandCalfRaise": {
        "de": "Band Wadenheben",
        "en": "Band Calf Raise",
        "tr": "Bant Baldır Kaldırma",
    },
    "exercise.name.bandSingleLegCalfRaise": {
        "de": "Band Wadenheben einbeinig",
        "en": "Single-Leg Band Calf Raise",
        "tr": "Tek Bacak Bant Baldır Kaldırma",
    },
    "planBuilder.type.cable": {
        "de": "Kabelzug",
        "en": "Cable",
        "tr": "Kablo",
    },
    "planBuilder.type.band": {
        "de": "Widerstandsband",
        "en": "Resistance Band",
        "tr": "Direnç Bandı",
    },
}


def build_entry(values: dict[str, str]) -> dict:
    return {
        "extractionState": "manual",
        "localizations": {
            lang: {"stringUnit": {"state": "translated", "value": v}}
            for lang, v in values.items()
        },
    }


def main() -> int:
    data = json.loads(CATALOG.read_text(encoding="utf-8"))
    strings = data.setdefault("strings", {})
    added = skipped = 0
    for key, values in KEYS.items():
        if key in strings:
            skipped += 1
            continue
        strings[key] = build_entry(values)
        added += 1
    if added:
        CATALOG.write_text(
            json.dumps(data, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
    keys = set(strings.keys())
    collisions = sorted({k for k in keys if any(o != k and o.startswith(k + ".") for o in keys)})
    print(f"Phase 2 Teil 2 cable/band catalog inject: added={added}, skipped={skipped}, total={len(strings)}")
    if collisions:
        print("WARN: parent-leaf collisions:")
        for c in collisions:
            print(f"  - {c}")
    else:
        print("OK: no parent-leaf collisions.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
