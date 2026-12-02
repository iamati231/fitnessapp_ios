#!/usr/bin/env python3
"""Audit-Finding (ProgressOverviewView.swift:291): 'measurement.history.older'
bekommt echte Plural-Varianten statt eines einzelnen Flachstrings, damit
String.localizedStringWithFormat korrekt pluralisieren kann (gleiches Muster
wie 'muscle.progress.sets.label' / 'progress.review.sessions')."""
import json
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
CATALOG = REPO / "Sources" / "DeltiqUI" / "Resources" / "Localizable.xcstrings"
KEY = "measurement.history.older"

PLURAL = {
    "de": {
        "one": "Älteste %lld Messung ausgeblendet.",
        "other": "Älteste %lld Messungen ausgeblendet.",
    },
    "en": {
        "one": "Older %lld measurement hidden.",
        "other": "Older %lld measurements hidden.",
    },
    "tr": {
        "one": "En eski %lld ölçüm gizlendi.",
        "other": "En eski %lld ölçüm gizlendi.",
    },
}


def main() -> int:
    data = json.loads(CATALOG.read_text(encoding="utf-8"))
    locs = data["strings"][KEY]["localizations"]
    for lang, forms in PLURAL.items():
        locs[lang] = {
            "variations": {
                "plural": {
                    kind: {"stringUnit": {"state": "translated", "value": val}}
                    for kind, val in forms.items()
                }
            }
        }
    CATALOG.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Patched '{KEY}' with plural variations for {list(PLURAL)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
