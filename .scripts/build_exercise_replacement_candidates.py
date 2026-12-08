"""Teil 2 des GIF-Bibliotheks-Epics (#314): fuer die 110 Uebungen, die nach
dem Audit (build_exercise_gif_map_v2.py) KEINE verlaessliche GIF-Zuordnung
haben -- UNSICHER, NO-MATCH, VALID-METADATA-MISMATCH -- wird das volle
exercises.json (nicht nur der eine bereits gewaehlte Eintrag) nach besseren
Kandidaten durchsucht.

Wiederverwendet die Matching-Bausteine aus build_exercise_gif_map_v2.py
(normalize/name_similarity/equipment_compatible/muscle_hint/gif_filename) --
keine Logik dupliziert, nur eine zweite, pro Uebung bereits TOP-N statt
Top-1-Kandidaten liefernde Suche gegen den vollen Datensatz.

Zusaetzliches Signal gegenueber v2: ein Kandidat, dessen Name ein
Equipment-/Varianten-Wort traegt, das im App-Namen NICHT vorkommt (z. B.
"kettlebell"/"smith"/"lever"/"assisted"/"seated"/"standing"/"lying"), wird
als VARIANTEN-WARNUNG markiert -- genau das Muster, das beim Thruster (KH)
-> Kettlebell-GIF, Beincurl stehend -> Bodyweight-GIF, Beinpresse ->
Smith-Leg-Press-GIF und T-Bar Rudern -> Lever-Machine-GIF zur falschen
Zuordnung fuehrte (siehe Issue #314).

Lauf von Repo-Root (stdlib-only):
    python .scripts/build_exercise_replacement_candidates.py --dataset PFAD/zu/exercises.json
"""

import argparse
import importlib.util
import json
import os
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(__file__), ".."))
LIBRARY_SWIFT = os.path.join(ROOT, "Sources/DeltiqCore/Programs/ExerciseLibraryData.swift")
XCSTRINGS = os.path.join(ROOT, "Sources/DeltiqUI/Resources/Localizable.xcstrings")
OVERRIDES_JSON = os.path.join(ROOT, "exercise_gif_overrides.json")
GIFS_DEST_DIR = os.path.join(ROOT, "Sources/DeltiqUI/ExerciseGifs")
PENDING_LICENSE_JSON = os.path.join(ROOT, "exercise_gif_pending_license.json")
OUT_JSON = os.path.join(ROOT, "exercise_replacement_candidates.json")
OUT_MD = os.path.join(ROOT, "GIF_REPLACEMENT_CANDIDATES.md")

# Wortteile, die auf eine ANDERE Ausfuehrungsvariante hindeuten, wenn sie im
# Kandidaten-Namen auftauchen, aber im App-Namen fehlen (normalisierte Tokens).
VARIANT_TOKENS = {
    "kettlebell", "smith", "lever", "leverage", "assisted", "banded", "band",
    "weighted", "seated", "standing", "lying", "kneeling", "incline",
    "decline", "wide", "narrow", "close", "reverse", "single", "alternating",
    "suspended", "resistance", "machine", "cable", "sled", "trap",
}


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dataset", required=True, help="Pfad zur lokalen exercises.json")
    parser.add_argument("--top-n", type=int, default=3, help="Kandidaten je Uebung (Default 3)")
    return parser.parse_args()


def variant_flag(app_name_en, candidate_name, m):
    app_tokens = set(m.normalize(app_name_en).split())
    cand_tokens = set(m.normalize(candidate_name).split())
    extra = (cand_tokens & VARIANT_TOKENS) - app_tokens
    return sorted(extra)


def core_ratio(app_en_name, app_equipment, entry, m):
    """Wie m.name_similarity, aber Equipment-Worte werden auf BEIDEN Seiten
    entfernt -- sonst teilen sich z. B. "Dumbbell Shrug" und "dumbbell lunge"
    das Wort "dumbbell" und bekommen einen irrefuehrend hohen Ratio-Wert,
    obwohl die eigentliche Bewegung (shrug/lunge) komplett verschieden ist."""
    app_core = m.strip_equipment_tokens(app_en_name, app_equipment)
    cand_core = m.strip_equipment_tokens(entry["name"], entry["equipment"])
    return m.best_ratio(app_core, cand_core), m.word_overlap(app_core, cand_core)


def search_candidates(spec, en_name, dataset, bundled_files, exclude_ids, m, top_n):
    app_equipment = spec["equipment"]
    app_muscle = spec["primaryMuscle"]
    scored = []
    for e in dataset:
        if e["id"] in exclude_ids:
            continue
        ratio, overlap = core_ratio(en_name, app_equipment, e, m)
        if ratio < 0.45:
            continue
        equip_exact = e["equipment"].lower() in {k for k, v in m.EQUIPMENT_SYNONYMS.items() if v == app_equipment}
        equip_ok = m.equipment_compatible(app_equipment, e["equipment"])
        muscle = m.muscle_hint(e)
        muscle_ok = muscle == app_muscle
        score = ratio + (0.20 if equip_exact else 0.0) + (0.10 if equip_ok and not equip_exact else 0.0) + (0.05 if muscle_ok else 0.0)
        scored.append((score, ratio, overlap, equip_ok, equip_exact, muscle_ok, e))
    scored.sort(key=lambda t: -t[0])
    out = []
    for score, ratio, overlap, equip_ok, equip_exact, muscle_ok, e in scored[:top_n]:
        gif = m.gif_filename(e)
        out.append({
            "datasetId": e["id"],
            "datasetName": e["name"],
            "equipment": e["equipment"],
            "target": e.get("target", ""),
            "score": round(score, 3),
            "nameRatio": round(ratio, 3),
            "equipmentExact": equip_exact,
            "equipmentBucketOk": equip_ok,
            "muscleOk": muscle_ok,
            "gifBundled": gif in bundled_files,
            "variantFlags": variant_flag(en_name, e["name"], m),
        })
    return out


def main():
    args = parse_args()
    m = load_module("gifmap_v2", os.path.join(ROOT, ".scripts", "build_exercise_gif_map_v2.py"))

    specs = m.parse_library_specs(LIBRARY_SWIFT)
    en_names = m.load_en_names(XCSTRINGS)
    with open(args.dataset, encoding="utf-8") as f:
        dataset = json.load(f)
    bundled_files = set(os.listdir(GIFS_DEST_DIR))
    existing_overrides = m.load_or_seed_overrides()

    rows, new_overrides, pending, integrity_warnings = m.classify(specs, en_names, dataset, bundled_files, existing_overrides)
    assert not new_overrides, "Audit-Skript meldet neue Automatch-Treffer -- erst build_exercise_gif_map_v2.py erneut laufen lassen"

    by_name = {s["name"]: s for s in specs}
    by_id = {e["id"]: e for e in dataset}
    needs_work = [r for r in rows if r["decision"] in ("UNSICHER", "NO-MATCH", "VALID-METADATA-MISMATCH")]

    results = []
    for r in needs_work:
        spec = by_name[r["name"]]
        en_name = en_names.get(spec["localizationKey"]) if spec["localizationKey"] else None

        if not en_name:
            results.append({"name": r["name"], "decision": r["decision"], "currentGif": r["gif"],
                             "note": "keine EN-Uebersetzung -- Kandidatensuche nicht moeglich", "candidates": []})
            continue

        exclude_ids = set()
        current_likely_ok = False
        if r["decision"] == "VALID-METADATA-MISMATCH":
            # Nur als "vermutlich unbedenklich" werten, wenn WEDER das Equipment
            # widerspricht (z. B. Kurzhantel vs. Kettlebell) NOCH der Datensatz-
            # Name selbst ein Varianten-/Geraetewort traegt, das im App-Namen
            # fehlt (z. B. "smith"/"lever"/"sled" bei "Beinpresse"/"T-Bar
            # Rudern") -- genau die vier von der Review bestaetigten Faelle.
            # Weicht nur das Ziel-Muskel-Label ab (z. B. Shrug: "traps" vs.
            # "shoulders"), ist das typischerweise eine harmlose Primaer-/
            # Sekundaermuskel-Konvention bei Verbunduebungen.
            current_entry = by_id.get(r["datasetId"])
            current_variant_flags = variant_flag(en_name, current_entry["name"], m) if current_entry else []
            if (current_entry is not None
                    and m.equipment_compatible(spec["equipment"], current_entry["equipment"])
                    and not current_variant_flags):
                current_likely_ok = True
            else:
                exclude_ids.add(r["datasetId"])

        candidates = search_candidates(spec, en_name, dataset, bundled_files, exclude_ids, m, args.top_n)
        results.append({
            "name": r["name"], "decision": r["decision"], "currentGif": r["gif"],
            "currentLikelyOk": current_likely_ok,
            "equipment": spec["equipment"], "muscle": spec["primaryMuscle"], "enName": en_name,
            "candidates": candidates,
        })

    with open(OUT_JSON, "w", encoding="utf-8") as f:
        json.dump(results, f, ensure_ascii=False, indent=2)
        f.write("\n")

    lines = [
        "# Ersatzkandidaten fuer die 110 unausgereiften Uebungen (UNSICHER/NO-MATCH/VALID-METADATA-MISMATCH)",
        "",
        f"**{len(results)} Uebungen** durchsucht gegen die vollen {len(dataset)} Dataset-Eintraege.",
        "",
        "Legende: ⚠V = Varianten-Warnung (Kandidat traegt ein Equipment-/Variantenwort, das im App-Namen fehlt -- erst "
        "Anleitung/GIF pruefen, bevor uebernommen wird). ⚠M = Equipment nur im groben Bucket kompatibel, keine exakte "
        "Uebereinstimmung.",
        "",
    ]
    for r in sorted(results, key=lambda r: (r["decision"], r["name"])):
        lines.append(f"## {r['name']} — {r['decision']} (aktuell: `{r['currentGif'] or '(keins)'}`)")
        if r.get("currentLikelyOk"):
            lines.append("- ✅ bestehender Treffer: Equipment stimmt ueberein, nur Ziel-Muskel-Label weicht ab "
                          "(typische Verbunduebungs-Konvention) -- vermutlich unbedenklich, aber nicht automatisch "
                          "uebernommen bestaetigt.")
        if not r["candidates"]:
            lines.append(f"- {r.get('note', 'keine Kandidaten ueber der Mindest-Aehnlichkeit gefunden')}")
        for c in r["candidates"]:
            flags = []
            if c["variantFlags"]:
                flags.append(f"⚠V({','.join(c['variantFlags'])})")
            if c["equipmentBucketOk"] and not c["equipmentExact"]:
                flags.append("⚠M")
            flagtext = " " + " ".join(flags) if flags else ""
            bundle = "gebuendelt" if c["gifBundled"] else "NICHT gebuendelt (Lizenz offen)"
            lines.append(f"- `{c['datasetId']}` **{c['datasetName']}** (equipment={c['equipment']}, target={c['target']}, "
                          f"score={c['score']}, {bundle}){flagtext}")
        lines.append("")

    with open(OUT_MD, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")

    m.log(f"{len(results)} Uebungen verarbeitet, Kandidaten in {OUT_MD} / {OUT_JSON}.")
    no_candidates = sum(1 for r in results if not r["candidates"])
    m.log(f"Davon ohne jeden Kandidaten ueber der Mindest-Aehnlichkeit: {no_candidates}.")


if __name__ == "__main__":
    main()
