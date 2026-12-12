#!/usr/bin/env python3
"""
Smart-Onboarding-Epic Phase 2 (Issue #308): 4 neue `EquipmentItem`-Faelle
(landmine/trapBar/battleRopes/medicineBall) schliessen 4 der 17 in
PLAN_EQUIPMENT_MATCHING_AUDIT.md Abschnitt 13.1 dokumentierten Annotations-
Luecken (T-Bar Rudern, Trap-Bar-Kreuzheben, Battle Ropes, Medizinball-Slam).
Catalog-Keys fuer `EquipmentItem.localizedName` (DomainEnums+Localization.swift).
"""
from __future__ import annotations
import json
from pathlib import Path

CATALOG = Path(__file__).resolve().parents[1] / "Sources" / "DeltiqUI" / "Resources" / "Localizable.xcstrings"

KEYS: dict[str, dict[str, str]] = {
    "equipmentItem.landmine": {
        "de": "Landmine",
        "en": "Landmine",
        "tr": "Landmine",
    },
    "equipmentItem.trapBar": {
        "de": "Trap-Bar",
        "en": "Trap bar",
        "tr": "Trap bar",
    },
    "equipmentItem.battleRopes": {
        "de": "Battle Ropes",
        "en": "Battle ropes",
        "tr": "Battle rope",
    },
    "equipmentItem.medicineBall": {
        "de": "Medizinball",
        "en": "Medicine ball",
        "tr": "Sağlık topu",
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
    print(f"Phase 2 equipmentItem catalog inject: added={added}, skipped={skipped}, total={len(strings)}")
    if collisions:
        print("WARN: parent-leaf collisions:")
        for c in collisions:
            print(f"  - {c}")
    else:
        print("OK: no parent-leaf collisions.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
