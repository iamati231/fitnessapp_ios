#!/usr/bin/env python3
"""
P1-Review (Issue #314): 2 neue `EquipmentItem`-Faelle (smithMachine/
gluteHamRaiseMachine) schliessen die Equipment-Modell-Luecke aus dem Review --
Smith Machine und Glute-Ham-Raise-Maschine waren vorher nur durch die
generische `.machineStation` abgedeckt. Catalog-Keys fuer
`EquipmentItem.localizedName` (DomainEnums+Localization.swift), gleiches
Muster wie .scripts/phase2_equipment_item_keys.py.
"""
from __future__ import annotations
import json
from pathlib import Path

CATALOG = Path(__file__).resolve().parents[1] / "Sources" / "DeltiqUI" / "Resources" / "Localizable.xcstrings"

KEYS: dict[str, dict[str, str]] = {
    "equipmentItem.smithMachine": {
        "de": "Smith Machine",
        "en": "Smith machine",
        "tr": "Smith machine",
    },
    "equipmentItem.gluteHamRaiseMachine": {
        "de": "Glute-Ham-Raise-Maschine",
        "en": "Glute-ham raise machine",
        "tr": "Glute-ham raise makinesi",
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
    print(f"P1-Review equipmentItem catalog inject: added={added}, skipped={skipped}, total={len(strings)}")
    if collisions:
        print("WARN: parent-leaf collisions:")
        for c in collisions:
            print(f"  - {c}")
    else:
        print("OK: no parent-leaf collisions.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
