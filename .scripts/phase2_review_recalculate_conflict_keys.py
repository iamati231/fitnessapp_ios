#!/usr/bin/env python3
"""
Unabhaengiges Review PR #309 ("Equipment-Wechsel bei Recalculate", Issue #308):
neuer Toast-Baustein fuer `PlanEditorView.recalculateFromGenerator()`, wenn
`RecalculateSummary.skippedDueToUnresolvableEquipmentCount > 0` - sichtbarer
Konflikt statt eines still unveraendert/unausfuehrbar stehenden Tages.
"""
from __future__ import annotations
import json
from pathlib import Path

CATALOG = Path(__file__).resolve().parents[1] / "Sources" / "DeltiqUI" / "Resources" / "Localizable.xcstrings"

KEYS: dict[str, dict[str, str]] = {
    "planEditor.recalculate.toast.unresolvableEquipment.one": {
        "de": "%lld Tag wegen fehlendem Equipment nicht ausführbar",
        "en": "%lld day not executable due to missing equipment",
        "tr": "%lld gün eksik ekipman nedeniyle uygulanamıyor",
    },
    "planEditor.recalculate.toast.unresolvableEquipment.other": {
        "de": "%lld Tage wegen fehlendem Equipment nicht ausführbar",
        "en": "%lld days not executable due to missing equipment",
        "tr": "%lld gün eksik ekipman nedeniyle uygulanamıyor",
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
    print(f"Phase 2 review recalculate-conflict toast keys: added={added}, skipped={skipped}, total={len(strings)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
