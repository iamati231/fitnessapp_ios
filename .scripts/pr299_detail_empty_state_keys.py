#!/usr/bin/env python3
"""
Review-Follow-up (PR #299, 2026-12-03): StrengthExerciseDetailView rendered a
permanently blank body (header only) whenever an exercise had neither 1RM
points nor best sets for the selected period - no explanation shown to the
user. Adds a localized empty state for that case.

Idempotent: skips already-present keys.
"""
from __future__ import annotations
import json
from pathlib import Path

CATALOG = Path(__file__).resolve().parents[1] / "Sources" / "DeltiqUI" / "Resources" / "Localizable.xcstrings"

NEW_KEYS: dict[str, dict[str, str]] = {
    "strength.progress.detail.emptyTitle": {
        "de": "Keine Daten für diesen Zeitraum",
        "en": "No Data For This Period",
        "tr": "Bu dönem için veri yok",
    },
    "strength.progress.detail.emptyDescription": {
        "de": "Für diese Übung liegen im gewählten Zeitraum keine Sätze vor. Wähle einen anderen Zeitraum oder trainiere die Übung erneut.",
        "en": "No sets were logged for this exercise in the selected period. Try a different period or log this exercise again.",
        "tr": "Bu egzersiz için seçilen dönemde kayıtlı set bulunmuyor. Farklı bir dönem dene veya bu egzersizi tekrar kaydet.",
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
    data = json.loads(CATALOG.read_text(encoding="utf-8-sig"))
    strings = data.setdefault("strings", {})

    added = skipped = 0
    for key, values in NEW_KEYS.items():
        if key in strings:
            skipped += 1
            continue
        strings[key] = build_entry(values)
        added += 1

    CATALOG.write_text(
        json.dumps(data, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    keys = set(strings.keys())
    collisions = sorted({k for k in keys if any(o != k and o.startswith(k + ".") for o in keys)})
    new_key_collisions = [c for c in collisions if c in NEW_KEYS]
    print(f"PR #299 empty-state catalog patch: added={added}, skipped={skipped}, total={len(strings)}")
    if new_key_collisions:
        print("WARN new-key parent-leaf collisions:")
        for c in new_key_collisions:
            print(f"  - {c}")
    else:
        print("OK: no parent-leaf collisions among new keys.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
