#!/usr/bin/env python3
"""Inject Schwerpunkt localisation keys into Localizable.xcstrings. Idempotent."""
import json, sys
from pathlib import Path

CATALOG = Path(__file__).resolve().parents[1] / "Sources" / "DeltiqUI" / "Resources" / "Localizable.xcstrings"

KEYS = {
    "training.focus.title": {
        "de": "Schwerpunkt",
        "en": "Focus",
        "tr": "Odak",
    },
    "onboarding.focus.title": {
        "de": "Wo soll dein Plan den Schwerpunkt setzen?",
        "en": "Where should your plan put its focus?",
        "tr": "Planın nereye ağırlık versin?",
    },
    "onboarding.focus.preselected": {
        "de": "Vorauswahl nach deinen Angaben. Du kannst sie jederzeit ändern.",
        "en": "Preselected from your details. You can change it anytime.",
        "tr": "Bilgilerine göre önceden seçildi. İstediğin zaman değiştirebilirsin.",
    },
    "training.focus.balanced.label": {
        "de": "Ausgewogen",
        "en": "Balanced",
        "tr": "Dengeli",
    },
    "training.focus.lowerBody.label": {
        "de": "Unterkörper und Po",
        "en": "Lower body and glutes",
        "tr": "Alt vüut ve kalça",
    },
    "training.focus.upperBody.label": {
        "de": "Oberkörper",
        "en": "Upper body",
        "tr": "Üst vüut",
    },
    "training.focus.balanced.blurb": {
        "de": "Alle Muskelgruppen gleich gewichtet.",
        "en": "All muscle groups weighted equally.",
        "tr": "Tüm kas grupları eşit ağırlıkta.",
    },
    "training.focus.lowerBody.blurb": {
        "de": "Mehr Übungen für Beine und Gesäß. Der Oberkörper bleibt im Plan.",
        "en": "More exercises for legs and glutes. Upper body stays in the plan.",
        "tr": "Bacak ve kalça için daha fazla egzersiz. Üst vüut planda kalır.",
    },
    "training.focus.upperBody.blurb": {
        "de": "Mehr Übungen für Schultern, Rücken und Brust. Die Beine bleiben im Plan.",
        "en": "More exercises for shoulders, back and chest. Legs stay in the plan.",
        "tr": "Omuz, sırt ve göğüs için daha fazla egzersiz. Bacaklar planda kalır.",
    },
    "plan.dosing.focus.lowerBody": {
        "de": "Schwerpunkt Unterkörper und Po: mehr Übungen für Beine und Gesäß. Alle anderen Muskelgruppen bleiben im Plan.",
        "en": "Focus on lower body and glutes: more exercises for legs and glutes. All other muscle groups stay in the plan.",
        "tr": "Odak alt vüut ve kalça: bacak ve kalça için daha fazla egzersiz. Diğer kas grupları planda kalır.",
    },
    "plan.dosing.focus.upperBody": {
        "de": "Schwerpunkt Oberkörper: mehr Übungen für Schultern, Rücken und Brust. Alle anderen Muskelgruppen bleiben im Plan.",
        "en": "Focus on upper body: more exercises for shoulders, back and chest. All other muscle groups stay in the plan.",
        "tr": "Odak üst vüut: omuz, sırt ve göğüs için daha fazla egzersiz. Diğer kas grupları planda kalır.",
    },
    "plan.dosing.focus.unavailable": {
        "de": "Für diesen Plan gibt es keinen Schwerpunkt-Zuschnitt. Er bleibt ausgewogen.",
        "en": "This plan has no focus variant. It stays balanced.",
        "tr": "Bu plan için odak seçeneği yok. Plan dengeli kalır.",
    },
}


def build_entry(values: dict) -> dict:
    locs = {}
    for lang, text in values.items():
        locs[lang] = {"stringUnit": {"state": "translated", "value": text}}
    return {"extractionState": "manual", "localizations": locs}


def main() -> int:
    data = json.loads(CATALOG.read_text(encoding="utf-8"))
    strings = data.setdefault("strings", {})
    added = 0
    for key, translations in KEYS.items():
        if key in strings:
            continue
        strings[key] = build_entry(translations)
        added += 1
    if added:
        CATALOG.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"Added {added} key(s).")
    else:
        print("All keys already present.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
