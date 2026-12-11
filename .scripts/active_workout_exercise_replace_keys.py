#!/usr/bin/env python3
"""
Uebung im laufenden Workout ersetzen (ActiveWorkoutView): Menue-Eintrag und Austausch-Dialog mit den drei Optionen
(nur diese Einheit / dauerhaft im Plan / dauerhaft + Geraet ausschliessen). Idempotent: ueberspringt vorhandene Keys.
Flache Key-Namen (kein "x" neben "x.y"), damit keine Parent-Leaf-Kollision im Katalog entsteht.
"""
from __future__ import annotations
import json
from pathlib import Path

CATALOG = Path(__file__).resolve().parents[1] / "Sources" / "DeltiqUI" / "Resources" / "Localizable.xcstrings"

KEYS: dict[str, dict[str, str]] = {
    "active.exercise.replace": {
        "de": "Übung ersetzen",
        "en": "Replace exercise",
        "tr": "Egzersizi değiştir",
    },
    "active.replace.title": {
        "de": "Übung ersetzen",
        "en": "Replace exercise",
        "tr": "Egzersizi değiştir",
    },
    "active.replace.scopeHeader": {
        "de": "Wie lange?",
        "en": "For how long?",
        "tr": "Ne kadar süreyle?",
    },
    "active.replace.scopeSession": {
        "de": "Nur diese Einheit",
        "en": "This session only",
        "tr": "Yalnızca bu antrenman",
    },
    "active.replace.scopePlan": {
        "de": "Dauerhaft im Plan",
        "en": "Permanently in the plan",
        "tr": "Planda kalıcı olarak",
    },
    "active.replace.scopeExclude": {
        "de": "Dauerhaft, Gerät ausschließen",
        "en": "Permanently, exclude equipment",
        "tr": "Kalıcı, ekipmanı hariç tut",
    },
    "active.replace.scopeSessionFooter": {
        "de": "Der Plan bleibt unverändert – beim nächsten Training steht wieder die ursprüngliche Übung darin.",
        "en": "Your plan stays unchanged – the original exercise is back next time.",
        "tr": "Planın değişmez – bir sonraki antrenmanda yine asıl egzersiz yer alır.",
    },
    "active.replace.scopePlanFooter": {
        "de": "Die ursprüngliche Übung wird archiviert (Verlauf und Rekorde bleiben erhalten) und im Plan durch die Ersatzübung ersetzt.",
        "en": "The original exercise is archived (history and records are kept) and replaced by the replacement in your plan.",
        "tr": "Asıl egzersiz arşivlenir (geçmiş ve rekorlar korunur) ve planında yedek egzersizle değiştirilir.",
    },
    "active.replace.scopeExcludeFooter": {
        "de": "Wie „Dauerhaft im Plan“. Zusätzlich gilt das Gerät für deine Planung als nicht verfügbar: neue Pläne und Ersatzvorschläge nutzen es nicht mehr.",
        "en": "Same as “Permanently in the plan”. In addition, the equipment counts as unavailable for your planning: new plans and suggestions no longer use it.",
        "tr": "“Planda kalıcı olarak” ile aynı. Ayrıca ekipman planlamanda kullanılamaz sayılır: yeni planlar ve öneriler onu artık kullanmaz.",
    },
    "active.replace.equipmentHeader": {
        "de": "Welches Gerät fehlt?",
        "en": "Which equipment is missing?",
        "tr": "Hangi ekipman yok?",
    },
    "active.replace.candidatesHeader": {
        "de": "Ersatzübung",
        "en": "Replacement",
        "tr": "Yedek egzersiz",
    },
    "active.replace.candidatesFooter": {
        "de": "Bereits geloggte Sätze und Rekorde der ursprünglichen Übung bleiben unverändert. Die Sätze der Ersatzübung zählen unter deren eigenem Namen.",
        "en": "Logged sets and records of the original stay untouched. The replacement's sets count under its own name.",
        "tr": "Asıl egzersizin kayıtlı setleri ve rekorları değişmez. Yedek egzersizin setleri kendi adı altında sayılır.",
    },
    "active.replace.noCandidates": {
        "de": "Keine passende Ersatzübung gefunden.",
        "en": "No suitable replacement found.",
        "tr": "Uygun yedek egzersiz bulunamadı.",
    },
    "active.replace.confirm": {
        "de": "Ersetzen",
        "en": "Replace",
        "tr": "Değiştir",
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
    for key, values in KEYS.items():
        if key in strings:
            skipped += 1
            continue
        strings[key] = build_entry(values)
        added += 1

    # newline="\n": die Datei ist LF (.gitattributes eol=lf) - auf Windows wuerde write_text sonst CRLF schreiben.
    with CATALOG.open("w", encoding="utf-8", newline="\n") as handle:
        handle.write(json.dumps(data, ensure_ascii=False, indent=2) + "\n")

    keys = set(strings.keys())
    collisions = sorted({k for k in keys if any(o != k and o.startswith(k + ".") for o in keys)})
    new_key_collisions = [c for c in collisions if c in KEYS]
    print(f"Exercise-replace catalog patch: added={added}, skipped={skipped}, total={len(strings)}")
    if new_key_collisions:
        print("WARN new-key parent-leaf collisions:")
        for c in new_key_collisions:
            print(f"  - {c}")
    else:
        print("OK: no parent-leaf collisions among new keys.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
