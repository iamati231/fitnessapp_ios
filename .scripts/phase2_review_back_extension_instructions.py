#!/usr/bin/env python3
"""Adds the missing DE/EN/TR instructions for 'Rueckenstrecken (Boden)',
explicitly required by the Phase 2 review (Issue #308) and missed in the
earlier Teil-2 instructions pass. Same normalize() as build_exercise_instructions.py."""
import json
import unicodedata

PATH = "Sources/DeltiqCore/Resources/exercise_instructions.json"


def normalize(name: str) -> str:
    name = name.replace("ß", "ss")
    name = unicodedata.normalize("NFD", name)
    name = "".join(c for c in name if unicodedata.category(c) != "Mn")
    name = name.lower()
    name = "".join(c if c.isalnum() and c.isascii() or c == " " else " " for c in name)
    return " ".join(name.split())


ENTRIES = {
    "Rückenstrecken (Boden)": {
        "de": [
            "Lege dich bäuchlings auf den Boden, Arme neben dem Körper oder leicht nach vorn gestreckt.",
            "Spanne den unteren Rücken an und hebe Brust und Oberkörper leicht vom Boden ab.",
            "Halte die Position kurz.",
            "Senke dich kontrolliert wieder ab und wiederhole fuer die gewuenschte Anzahl Wiederholungen.",
        ],
        "en": [
            "Lie face down on the floor, arms by your sides or extended slightly forward.",
            "Engage your lower back and lift your chest and upper body slightly off the floor.",
            "Hold the position briefly.",
            "Lower back down with control.",
            "Repeat for the desired number of repetitions.",
        ],
        "tr": [
            "Yüzüstü yere uzanın, kollar yanda veya hafifçe öne uzatılmış olsun.",
            "Bel bölgenizi sıkın ve göğsünüzü ve üst gövdenizi yerden hafifçe kaldırın.",
            "Pozisyonu kısa bir süre koruyun.",
            "Kontrollü şekilde tekrar indirin.",
            "İstediğiniz tekrar sayısı için tekrarlayın.",
        ],
    },
}


def main():
    with open(PATH, encoding="utf-8") as f:
        data = json.load(f)

    added = 0
    for name, langs in ENTRIES.items():
        key = normalize(name)
        if key in data:
            print(f"skip (already present): {key}")
            continue
        data[key] = langs
        added += 1

    with open(PATH, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")

    print(f"added={added}, total={len(data)}")


if __name__ == "__main__":
    main()
