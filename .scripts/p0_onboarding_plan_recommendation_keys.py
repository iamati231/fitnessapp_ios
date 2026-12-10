#!/usr/bin/env python3
"""
P0 Onboarding-Planempfehlung: Schluessel fuer den aus den Antworten erzeugten Plan (Karte, Erholungstage-Hinweis),
den sichtbaren Konflikt, das bewusste "Ohne Plan starten" und die Frequenz-Bestaetigung (harte Tage vs. freie Tage). Idempotent: ueberspringt bereits vorhandene Keys.
"""
from __future__ import annotations
import json
from pathlib import Path

CATALOG = Path(__file__).resolve().parents[1] / "Sources" / "DeltiqUI" / "Resources" / "Localizable.xcstrings"

KEYS: dict[str, dict[str, str]] = {
    "planBuilder.result.explanation.recovery": {
        "de": "Die Woche enthält bewusst aktive Erholungstage (leichte Körpergewichts-Einheiten) zwischen den harten Trainingstagen – so bleibt die Belastung auch bei vielen freien Tagen verträglich.",
        "en": "The week deliberately includes active recovery days (light bodyweight sessions) between the hard training days, so the load stays manageable even with many free days.",
        "tr": "Hafta, zor antrenman günlerinin arasına bilinçli olarak aktif dinlenme günleri (hafif vücut ağırlığı seansları) koyar; böylece çok boş gün olsa bile yük dengede kalır.",
    },
    "onboarding.plan.generated.title": {
        "de": "Dein persönlicher Plan",
        "en": "Your personal plan",
        "tr": "Kişisel planın",
    },
    "onboarding.plan.generated.subtitle": {
        "de": "Aus deinen Antworten erstellt – keine Vorlage passte genau.",
        "en": "Built from your answers – no template fit exactly.",
        "tr": "Cevaplarından oluşturuldu – hiçbir şablon tam uymadı.",
    },
    "onboarding.plan.generated.recovery": {
        "de": "Aktive Erholungstage (leicht): %lld",
        "en": "Active recovery days (light): %lld",
        "tr": "Aktif dinlenme günleri (hafif): %lld",
    },
    "onboarding.plan.generated.review": {
        "de": "Ansehen & anpassen",
        "en": "Review & adjust",
        "tr": "İncele ve uyarla",
    },
    "onboarding.plan.generated.footnote": {
        "de": "„Fertig“ legt diesen Plan an. Unter „Ansehen & anpassen“ kannst du Tage, Übungen und Dosierung vorher ändern.",
        "en": "“Finish” creates this plan. Under “Review & adjust” you can change days, exercises and dosing first.",
        "tr": "“Bitir” bu planı oluşturur. “İncele ve uyarla” ile önce günleri, egzersizleri ve dozajı değiştirebilirsin.",
    },
    "onboarding.plan.conflict.tooFewDays": {
        "de": "Dein Ziel braucht mindestens %1$lld Trainingstage pro Woche, du hast %2$lld gewählt.",
        "en": "Your goal needs at least %1$lld training days per week, you chose %2$lld.",
        "tr": "Hedefin haftada en az %1$lld antrenman günü gerektiriyor, sen %2$lld seçtin.",
    },
    "onboarding.plan.conflict.raiseDays": {
        "de": "Auf %lld Tage erhöhen",
        "en": "Raise to %lld days",
        "tr": "%lld güne çıkar",
    },
    "onboarding.plan.conflict.changeGoal": {
        "de": "Ziel ändern",
        "en": "Change goal",
        "tr": "Hedefi değiştir",
    },
    "onboarding.plan.conflict.noExercises": {
        "de": "Mit deiner Ausstattung und deinem Start-Check konnte kein Plan zusammengestellt werden.",
        "en": "No plan could be put together with your equipment and starting check.",
        "tr": "Ekipmanın ve başlangıç kontrolünle bir plan oluşturulamadı.",
    },
    "onboarding.plan.skip.title": {
        "de": "Ohne Plan starten",
        "en": "Start without a plan",
        "tr": "Plansız başla",
    },
    "onboarding.plan.skip.subtitle": {
        "de": "Du kannst jederzeit unter Training einen Plan anlegen.",
        "en": "You can create a plan any time under Training.",
        "tr": "Planı istediğin zaman Antrenman bölümünden oluşturabilirsin.",
    },
    # Evidenzbasierte Trainingsplanung: weniger harte Tage als freie Tage wird erklaert und bestaetigt
    # (WeeklyLoadPolicy). Die Texte nennen die Regel ausdruecklich eine vorsichtige Produktempfehlung - keine Obergrenze,
    # die die Wissenschaft belegt (docs/TRAININGSPLANUNG_EVIDENZ.md).
    "onboarding.plan.frequency.header": {
        "de": "Training und Erholung",
        "en": "Training and recovery",
        "tr": "Antrenman ve dinlenme",
    },
    "onboarding.plan.frequency.explain": {
        "de": "Du hast %1$lld Tage Zeit. Mehr Tage heißen nicht automatisch mehr harte Einheiten: Für den Start empfehlen wir %2$lld intensive Krafteinheiten pro Woche – Fortschritte sind schon ab etwa zwei Einheiten möglich. Die übrigen Tage sind leichte Aktivität oder Erholung. Das ist eine vorsichtige Empfehlung von Deltiq, keine feste Grenze.",
        "en": "You have %1$lld days available. More days don't automatically mean more hard sessions: to start, we recommend %2$lld intensive strength sessions per week – progress is already possible from about two sessions. The other days are light activity or rest. This is a cautious Deltiq recommendation, not a fixed limit.",
        "tr": "%1$lld günün var. Daha fazla gün otomatik olarak daha fazla zor antrenman demek değildir: Başlangıç için haftada %2$lld yoğun kuvvet antrenmanı öneriyoruz – ilerleme zaten yaklaşık iki antrenmandan itibaren mümkündür. Kalan günler hafif aktivite veya dinlenme içindir. Bu Deltiq'in temkinli bir önerisidir, kesin bir sınır değildir.",
    },
    "onboarding.plan.frequency.explainExperienced": {
        "de": "Du hast %1$lld Tage Zeit. Sieben harte Einheiten pro Woche sind kein Standard: Wir planen %2$lld intensive Einheiten plus einen Tag aktive Erholung. Das ist eine vorsichtige Empfehlung von Deltiq, keine feste Grenze.",
        "en": "You have %1$lld days available. Seven hard sessions per week are not a default: we plan %2$lld intensive sessions plus one day of active recovery. This is a cautious Deltiq recommendation, not a fixed limit.",
        "tr": "%1$lld günün var. Haftada yedi zor antrenman standart değildir: %2$lld yoğun antrenman ve bir gün aktif dinlenme planlıyoruz. Bu Deltiq'in temkinli bir önerisidir, kesin bir sınır değildir.",
    },
    "onboarding.plan.frequency.option.recommended": {
        "de": "%lld intensive Einheiten, übrige Tage leicht (empfohlen)",
        "en": "%lld intensive sessions, other days light (recommended)",
        "tr": "%lld yoğun antrenman, diğer günler hafif (önerilen)",
    },
    "onboarding.plan.frequency.option.maximum": {
        "de": "Bis zu %lld intensive Einheiten (mehr Belastung, weniger Erholung)",
        "en": "Up to %lld intensive sessions (more load, less recovery)",
        "tr": "En fazla %lld yoğun antrenman (daha çok yük, daha az dinlenme)",
    },
    "onboarding.plan.frequency.confirm.hint": {
        "de": "Wähle eine Option, um fortzufahren.",
        "en": "Choose an option to continue.",
        "tr": "Devam etmek için bir seçenek seç.",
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


# Bestehende Texte, die eine Produktregel als "evidenzbasiert" ausgaben (docs/TRAININGSPLANUNG_EVIDENZ.md): nur ersetzt,
# wenn der Wert noch exakt der alte ist (idempotent, ueberschreibt keine spaetere Aenderung).
REWORDED: dict[str, dict[str, tuple[str, str]]] = {
    "coaching.soft.reEntry.analytical.2": {
        "en": ("After a break, re-entering at ~80-90% of your last weights is the evidence-based play.",
               "After a break, re-entering at ~80-90% of your last weights is a cautious rule of thumb."),
        "de": ("Nach einer Pause ist der Wiedereinstieg mit ~80-90% der letzten Gewichte der evidenzbasierte Weg.",
               "Nach einer Pause ist der Wiedereinstieg mit ~80-90% der letzten Gewichte eine vorsichtige Faustregel."),
        "tr": ("Aradan sonra son ağırlıkların ~%80-90'ı ile dönmek kanıta dayalı yoldur.",
               "Aradan sonra son ağırlıkların ~%80-90'ı ile dönmek ihtiyatlı bir pratik kuraldır."),
    },
}


def main() -> int:
    data = json.loads(CATALOG.read_text(encoding="utf-8-sig"))
    strings = data.setdefault("strings", {})

    added = skipped = 0
    for key, values in KEYS.items():
        if key in strings:
            skipped += 1
            continue
        strings[key] = build_entry(values)
        added += 1

    reworded = 0
    for key, langs in REWORDED.items():
        for lang, (old, new) in langs.items():
            unit = strings.get(key, {}).get("localizations", {}).get(lang, {}).get("stringUnit")
            if unit and unit.get("value") == old:
                unit["value"] = new
                reworded += 1

    # newline="\n": die Datei ist LF (.gitattributes eol=lf) - auf Windows wuerde write_text sonst CRLF schreiben.
    with CATALOG.open("w", encoding="utf-8", newline="\n") as handle:
        handle.write(json.dumps(data, ensure_ascii=False, indent=2) + "\n")

    keys = set(strings.keys())
    collisions = sorted({k for k in keys if any(o != k and o.startswith(k + ".") for o in keys)})
    new_key_collisions = [c for c in collisions if c in KEYS]
    print(f"P0 onboarding plan recommendation catalog patch: added={added}, skipped={skipped}, reworded={reworded}, total={len(strings)}")
    if new_key_collisions:
        print("WARN new-key parent-leaf collisions:")
        for c in new_key_collisions:
            print(f"  - {c}")
    else:
        print("OK: no parent-leaf collisions among new keys.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
