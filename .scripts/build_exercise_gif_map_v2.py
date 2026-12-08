"""v2 von build_exercise_gif_map.py: lokale Datenquelle statt Remote-Fetch
(GIF-Bibliotheks-Epic, Lizenz-Entscheidung des Users: "Nur bereits gebuendelte
GIFs sofort verdrahten, neue GIF-Downloads erst nach Rechteklaerung").

Dataset: lokale exercises.json (vom User bereitgestellt, 1324 Eintraege).
Datenpruefung vor diesem Skript: `target`-Vokabular (abs/pectorals/biceps/
glutes/delts/triceps/upper back/lats/calves/quads/hamstrings) und
`equipment`-Vokabular (body weight/dumbbell/cable/barbell/leverage machine/
smith machine/band/kettlebell/ez barbell/weighted/assisted/medicine ball/
stability ball/bosu ball/rope/roller/resistance band/olympic barbell/wheel
roller/upper body ergometer/skierg machine/hammer/stationary bike/tire)
decken sich fast 1:1 mit TARGET_TO_MUSCLE/EQUIPMENT_SYNONYMS unten (identisch
zum Original-Skript) -- `target` statt `muscle_group` verwendet, `muscle_group`
ist granularer/inkompatibel (z. B. "quadriceps" statt "quads").

GIFs: NUR bereits unter Sources/DeltiqUI/ExerciseGifs/ vorhandene Dateien
({id}.gif, Hash-Suffix bereits entfernt) -- kein Download, keine neue Datei.
Ein Dataset-Match, dessen GIF nicht im Bundle liegt, landet in
exercise_gif_pending_license.json statt in den Overrides.

Ausgaben:
  - exercise_gif_overrides.json / ExerciseGifOverrides.swift
    ergaenzt um neue, sofort nutzbare Treffer (GIF bereits im Bundle).
  - exercise_gif_pending_license.json
    Treffer, deren GIF im Dataset existiert, aber NICHT im Bundle -- fertig
    vorbereitet, aber bewusst nicht verdrahtet, bis die Nutzungsrechte
    geklaert sind.
  - GIF_MATCH_REPORT_V2.md
    Eine Zeile je Bibliotheks-Uebung: VALID / NEWLY-VALID-FREE /
    PENDING-LICENSE / UNSICHER / NO-MATCH.

Lauf von Repo-Root (stdlib-only):
    python .scripts/build_exercise_gif_map_v2.py [--dataset PFAD/zu/exercises.json]
"""

import argparse
import collections
import difflib
import json
import os
import re
import sys
import unicodedata

ROOT = os.path.normpath(os.path.join(os.path.dirname(__file__), ".."))

LIBRARY_SWIFT = os.path.join(ROOT, "Sources/DeltiqCore/Programs/ExerciseLibraryData.swift")
XCSTRINGS = os.path.join(ROOT, "Sources/DeltiqUI/Resources/Localizable.xcstrings")
OVERRIDES_JSON = os.path.join(ROOT, "exercise_gif_overrides.json")
GEN_OVERRIDES_SWIFT = os.path.join(ROOT, "Sources/DeltiqCore/Exercises/ExerciseGifOverrides.swift")
GIFS_DEST_DIR = os.path.join(ROOT, "Sources/DeltiqUI/ExerciseGifs")
PENDING_LICENSE_JSON = os.path.join(ROOT, "exercise_gif_pending_license.json")
REPORT_V2_MD = os.path.join(ROOT, "GIF_MATCH_REPORT_V2.md")


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument(
        "--dataset", required=True,
        help="Pfad zur lokalen exercises.json (kein Default -- kein Rechner-spezifischer Pfad im Repo)",
    )
    return parser.parse_args()

SICHER_RATIO = 0.90
UNSICHER_RATIO_FLOOR = 0.70
AMBIGUOUS_MARGIN = 0.02
WORD_OVERLAP_MIN = 0.999

# Identisch zu build_exercise_gif_map.py (gleiche Dataset-Familie, siehe
# Modul-Docstring).
EQUIPMENT_SYNONYMS = {
    "body weight": "bodyweight",
    "dumbbell": "dumbbell",
    "cable": "cable",
    "barbell": "barbell",
    "ez barbell": "barbell",
    "olympic barbell": "barbell",
    "trap bar": "barbell",
    "leverage machine": "machine",
    "smith machine": "machine",
    "sled machine": "machine",
    "band": "band",
    "resistance band": "band",
    "kettlebell": "kettlebell",
}

EQUIPMENT_NAME_TOKENS = {
    "body weight": set(),
    "dumbbell": {"dumbbell", "dumbbells"},
    "cable": {"cable"},
    "barbell": {"barbell"},
    "ez barbell": {"ez", "bar", "barbell"},
    "olympic barbell": {"olympic", "barbell"},
    "trap bar": {"trap", "bar"},
    "leverage machine": {"lever", "leverage", "machine"},
    "smith machine": {"smith", "machine"},
    "sled machine": {"sled", "machine"},
    "band": {"band"},
    "resistance band": {"resistance", "band"},
    "kettlebell": {"kettlebell", "kettlebells"},
    "weighted": {"weighted"},
    "assisted": {"assisted"},
    "medicine ball": {"medicine", "ball"},
    "stability ball": {"stability", "exercise", "ball"},
    "bosu ball": {"bosu", "ball"},
    "rope": {"rope"},
    "roller": {"roller"},
    "wheel roller": {"wheel", "roller"},
}

TARGET_TO_MUSCLE = {
    "abs": "core",
    "pectorals": "chest",
    "biceps": "biceps",
    "glutes": "glutes",
    "delts": "shoulders",
    "triceps": "triceps",
    "upper back": "back",
    "lats": "back",
    "calves": "calves",
    "quads": "quads",
    "hamstrings": "hamstrings",
}

BODY_PART_TO_MUSCLE = {
    "back": "back",
    "waist": "core",
    "chest": "chest",
    "shoulders": "shoulders",
    "lower legs": "calves",
}

# Namen, fuer die fruehere manuelle Tiefensuche-Runden (siehe
# build_exercise_gif_map.py, FORCE_NO_GIF) bewusst gegen ein GIF entschieden
# haben. Ein v2-Treffer fuer einen dieser Namen wird NICHT automatisch
# uebernommen, sondern als UNSICHER mit Review-Hinweis gemeldet -- die alte
# Entscheidung faellt nicht stillschweigend durch einen neuen Datensatz-Stand.
FORCE_NO_GIF = {
    "Beinheben (liegend)",
    "Kettlebell Clean to Front Squat",
    "Kettlebell Overhead Press",
    "Kettlebell Push Press",
    "Kettlebell Thruster einarmig",
    "Latzug (weit)",
    "Liegestütze auf Kettlebell",
    "Trizepsstrecker über Kopf (KH)",
    "Turkish Get-Up",
    "Wadenheben (KH)",
}


def log(*args):
    print(*args, file=sys.stderr)


# ── Normalisierung (1:1 aus build_exercise_gif_map.py / ExerciseMediaProvider.normalizedKey) ──

def normalize(s: str) -> str:
    s = s.replace("ß", "ss")
    s = unicodedata.normalize("NFKD", s)
    s = "".join(c for c in s if not unicodedata.combining(c))
    s = s.lower()
    s = re.sub(r"[^a-z0-9\s]", " ", s)
    s = re.sub(r"\s+", " ", s).strip()
    return s


def normalize_token_sorted(s: str) -> str:
    return " ".join(sorted(normalize(s).split()))


def best_ratio(a: str, b: str) -> float:
    return max(
        difflib.SequenceMatcher(None, normalize(a), normalize(b)).ratio(),
        difflib.SequenceMatcher(None, normalize_token_sorted(a), normalize_token_sorted(b)).ratio(),
    )


def strip_equipment_tokens(name: str, equipment: str) -> str:
    tokens = EQUIPMENT_NAME_TOKENS.get(equipment.lower())
    if tokens is None:
        tokens = set(normalize(equipment).split())
    kept = [t for t in normalize(name).split() if t not in tokens]
    return " ".join(kept) if kept else normalize(name)


def word_overlap(app_name: str, candidate_name: str) -> float:
    app_tokens = set(normalize(app_name).split())
    cand_tokens = set(normalize(candidate_name).split())
    if not app_tokens:
        return 0.0
    return len(app_tokens & cand_tokens) / len(app_tokens)


def name_similarity(app_en_name: str, entry):
    stripped = strip_equipment_tokens(entry["name"], entry["equipment"])
    best_text = max((entry["name"], stripped), key=lambda t: best_ratio(app_en_name, t))
    return best_ratio(app_en_name, best_text), word_overlap(app_en_name, best_text)


def equipment_compatible(app_equipment: str, dataset_equipment: str) -> bool:
    mapped = EQUIPMENT_SYNONYMS.get(dataset_equipment.lower())
    return mapped == app_equipment


def muscle_hint(entry):
    hint = TARGET_TO_MUSCLE.get(entry.get("target", "").lower())
    if hint:
        return hint
    return BODY_PART_TO_MUSCLE.get(entry.get("body_part", "").lower())


def gif_filename(entry) -> str:
    """V2: Bundle-Dateien sind bare {id}.gif (Hash-Suffix bereits entfernt),
    anders als das Original-Skript, das gif_url's Basename (inkl. Hash) nahm."""
    return f"{entry['id']}.gif"


# ── ExerciseLibraryData.swift parsen (1:1 aus build_exercise_gif_map.py) ──

def extract_spec_blocks(source: str):
    blocks = []
    marker = "ExerciseTemplateSpec("
    pos = 0
    while True:
        start = source.find(marker, pos)
        if start == -1:
            break
        i = start + len(marker)
        depth = 1
        in_string = False
        escape = False
        while i < len(source) and depth > 0:
            ch = source[i]
            if in_string:
                if escape:
                    escape = False
                elif ch == "\\":
                    escape = True
                elif ch == '"':
                    in_string = False
            else:
                if ch == '"':
                    in_string = True
                elif ch == "(":
                    depth += 1
                elif ch == ")":
                    depth -= 1
            i += 1
        blocks.append(source[start + len(marker):i - 1])
        pos = i
    return blocks


def parse_library_specs(path: str):
    source = open(path, encoding="utf-8").read()
    specs = []
    for block in extract_spec_blocks(source):
        name_m = re.search(r'name:\s*"((?:[^"\\]|\\.)*)"', block)
        equip_m = re.search(r"equipment:\s*\.(\w+)", block)
        muscle_m = re.search(r"primaryMuscle:\s*\.(\w+)", block)
        key_m = re.search(r'localizationKey:\s*"([^"]+)"', block)
        if not name_m or not equip_m or not muscle_m:
            raise ValueError(f"Konnte Pflichtfelder nicht parsen: {block[:80]!r}")
        specs.append({
            "name": name_m.group(1),
            "equipment": equip_m.group(1),
            "primaryMuscle": muscle_m.group(1),
            "localizationKey": key_m.group(1) if key_m else None,
        })
    return specs


def load_en_names(path: str):
    data = json.load(open(path, encoding="utf-8"))
    out = {}
    for key, entry in data["strings"].items():
        if not key.startswith("exercise.name."):
            continue
        value = entry.get("localizations", {}).get("en", {}).get("stringUnit", {}).get("value")
        if value:
            out[key] = value
    return out


def load_or_seed_overrides():
    if os.path.exists(OVERRIDES_JSON):
        # utf-8-sig: exercise_gif_overrides.json traegt aktuell ein BOM (vermutlich
        # durch einen Windows-Editor hinzugefuegt) -- das Original-Skript bricht
        # daran unter Python 3.14 genauso.
        return json.load(open(OVERRIDES_JSON, encoding="utf-8-sig"))
    with open(OVERRIDES_JSON, "w", encoding="utf-8") as f:
        json.dump({}, f, ensure_ascii=False, indent=2)
        f.write("\n")
    return {}


def swift_escape(s: str) -> str:
    return s.replace("\\", "\\\\").replace('"', '\\"')


def build_normalized_pairs(pairs, label):
    resolved = {}
    for raw_name, gif in pairs:
        key = normalize(raw_name)
        if key in resolved and resolved[key] != gif:
            raise ValueError(
                f"Normalisierungs-Kollision in {label}: {raw_name!r} -> {key!r} "
                f"kollidiert ({resolved[key]!r} vs. {gif!r})"
            )
        resolved[key] = gif
    return sorted(resolved.items())


def write_swift_table(path, type_name, pairs, header_comment):
    entries = ",\n".join(f'            ("{swift_escape(k)}", "{swift_escape(v)}")' for k, v in pairs)
    content = f"""// Generiert von .scripts/build_exercise_gif_map_v2.py — nicht von Hand editieren.
{header_comment}

public enum {type_name} {{
    public static let byNormalizedName: [String: String] = Dictionary(
        uniqueKeysWithValues: [
{entries}
        ]
    )
}}
"""
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)


# ── Klassifikation ────────────────────────────────────────────────────────

def classify(specs, en_names, dataset, bundled_files, existing_overrides):
    by_norm_exact = {}
    for e in dataset:
        by_norm_exact.setdefault(normalize(e["name"]), []).append(e)
    by_id = {e["id"]: e for e in dataset}

    # Audit-Fix (externe Review auf Commit 81e371ad): "name in existing_overrides"
    # verglich den rohen Spec-Namen gegen die rohen JSON-Schluessel -- bei kleinsten
    # Unicode-/Zeichensetzungsabweichungen (z.B. Apostroph-Variante, komponierte vs.
    # dekomponierte Umlaute) schlug der Treffer fehl, obwohl ExerciseMediaProvider zur
    # Laufzeit normalisiert matcht. Das stufte 6 tatsaechlich funktionierende Uebungen
    # faelschlich als UNSICHER/NEWLY-VALID-FREE ein (200 statt echter 206 VALID).
    # Normalisierter Vergleich macht die Klassifikation deckungsgleich mit dem
    # echten Laufzeitverhalten (ExerciseMediaProvider.normalizedKey).
    norm_existing_overrides = {}
    for raw_name, gif in existing_overrides.items():
        norm_existing_overrides[normalize(raw_name)] = gif
    norm_force_no_gif = {normalize(n) for n in FORCE_NO_GIF}

    rows = []
    new_overrides = {}
    pending = []
    integrity_warnings = []

    for spec in specs:
        name = spec["name"]
        name_key = normalize(name)

        # 0) Bestehender Override gewinnt immer -- unveraendertes heutiges
        # App-Verhalten, v2 fasst das nicht an.
        if name_key in norm_existing_overrides:
            gif = norm_existing_overrides[name_key]
            dataset_id = gif[:-4] if gif.endswith(".gif") else ""

            # Audit-Fix: eine Override-Zeile, deren GIF-Datei gar nicht im
            # Bundle liegt, ist kein VALID -- das ist ein kaputter Verweis,
            # unabhaengig davon, was das Dataset dazu sagt.
            if gif not in bundled_files:
                note = "GIF-Datei fehlt im Bundle (bestehender Override, v2 hat das nicht neu eingefuehrt)"
                integrity_warnings.append(f"{name}: Override zeigt auf {gif!r}, Datei fehlt im Bundle")
                rows.append({"name": name, "datasetId": dataset_id, "gif": gif, "equipment": spec["equipment"],
                             "muscle": spec["primaryMuscle"], "decision": "OVERRIDE-FILE-MISSING", "note": note})
                continue

            note = "bestehender Override"

            # Audit-Fix: Dateiexistenz allein heisst nicht fachlich richtig.
            # Wo die GIF-ID im aktuellen exercises.json auffindbar ist,
            # Equipment/Muskel gegen die App-Spec gegenpruefen statt blind VALID
            # zu melden. Aber auch eine Equipment/Muskel-Uebereinstimmung
            # beweist noch keine korrekte Animation (siehe Review: Thruster
            # (KH) -> Kettlebell-GIF, Beincurl stehend -> Bodyweight-GIF,
            # Beinpresse -> Smith-Leg-Press-GIF, T-Bar Rudern -> Lever-
            # Machine-GIF -- vier bestaetigte Faelle, bei denen Metadaten
            # VALID-METADATA-MISMATCH ausloesten, aber auch Faelle mit
            # equip_ok=True sind nicht automatisch korrekt). Dieser Check
            # bleibt eine grobe Vorfilterung, keine fachliche Freigabe.
            dataset_entry = by_id.get(dataset_id)
            decision = "VALID"
            if dataset_entry is not None:
                equip_ok = equipment_compatible(spec["equipment"], dataset_entry["equipment"])
                muscle = muscle_hint(dataset_entry)
                muscle_ok = muscle is None or muscle == spec["primaryMuscle"]
                if not equip_ok or not muscle_ok:
                    decision = "VALID-METADATA-MISMATCH"
                    note += (f" | ⚠ Datensatz-Metadaten weichen ab (equipment={dataset_entry['equipment']!r}, "
                             f"target={dataset_entry.get('target', '')!r}) — fachliche Pruefung empfohlen")
            else:
                note += " | kein Datensatz-Abgleich moeglich (ID nicht in exercises.json gefunden)"

            rows.append({"name": name, "datasetId": dataset_id, "gif": gif, "equipment": spec["equipment"],
                         "muscle": spec["primaryMuscle"], "decision": decision, "note": note})
            continue

        en_name = en_names.get(spec["localizationKey"]) if spec["localizationKey"] else None
        if not en_name:
            rows.append({"name": name, "datasetId": "", "gif": "", "equipment": spec["equipment"],
                         "muscle": spec["primaryMuscle"], "decision": "NO-MATCH",
                         "note": "keine EN-Uebersetzung (localizationKey fehlt/unbekannt)"})
            continue

        matched_entry = None
        reason = ""

        exact = by_norm_exact.get(normalize(en_name), [])
        if len(exact) == 1:
            matched_entry, reason = exact[0], "exact"
        elif len(exact) > 1:
            equip_matches = [e for e in exact if equipment_compatible(spec["equipment"], e["equipment"])]
            if len(equip_matches) == 1:
                matched_entry, reason = equip_matches[0], "exact+equipment"
            else:
                cands = [(1.0, e) for e in exact[:3]]
                rows.append({"name": name, "datasetId": "", "gif": "", "equipment": spec["equipment"],
                             "muscle": spec["primaryMuscle"], "decision": "UNSICHER",
                             "note": "; ".join(f"{e['name']} (1.00, {e['equipment']}, {gif_filename(e)})" for _, e in cands)})
                continue

        if matched_entry is None:
            def score(e):
                ratio, overlap = name_similarity(en_name, e)
                equip_ok = equipment_compatible(spec["equipment"], e["equipment"])
                return ratio + (0.05 if equip_ok else 0.0), ratio, overlap, equip_ok

            scored = sorted(((score(e), e) for e in dataset), key=lambda t: -t[0][0])
            (top_combined, top_ratio, top_overlap, top_equip_ok), top_e = scored[0]
            second_combined = scored[1][0][0] if len(scored) > 1 else 0.0
            ambiguous = (top_combined - second_combined) < AMBIGUOUS_MARGIN
            top_safe = top_ratio >= SICHER_RATIO and top_overlap >= WORD_OVERLAP_MIN

            if ambiguous and top_safe:
                second_e = scored[1][1]
                top_muscle_ok = muscle_hint(top_e) == spec["primaryMuscle"]
                second_muscle_ok = muscle_hint(second_e) == spec["primaryMuscle"]
                if top_equip_ok and top_muscle_ok and not second_muscle_ok:
                    matched_entry = top_e
                    reason = "exact(eq-var)+muscle-tiebreak" if top_ratio >= 0.999 else f"fuzzy {top_ratio:.2f}+muscle-tiebreak"

            if matched_entry is None:
                if not ambiguous and top_safe and top_equip_ok:
                    matched_entry = top_e
                    reason = "exact(eq-var)" if top_ratio >= 0.999 else f"fuzzy {top_ratio:.2f}"
                elif top_ratio >= UNSICHER_RATIO_FLOOR:
                    cands = [(r, e) for (_, r, _, _), e in scored[:3]]
                    rows.append({"name": name, "datasetId": "", "gif": "", "equipment": spec["equipment"],
                                 "muscle": spec["primaryMuscle"], "decision": "UNSICHER",
                                 "note": "; ".join(f"{e['name']} ({r:.2f}, {e['equipment']}, {gif_filename(e)})" for r, e in cands)})
                    continue
                else:
                    rows.append({"name": name, "datasetId": "", "gif": "", "equipment": spec["equipment"],
                                 "muscle": spec["primaryMuscle"], "decision": "NO-MATCH",
                                 "note": f"kein Kandidat (bester Ratio {top_ratio:.2f})"})
                    continue

        gif = gif_filename(matched_entry)
        bundled = gif in bundled_files
        if name_key in norm_force_no_gif:
            rows.append({"name": name, "datasetId": matched_entry["id"], "gif": gif,
                         "equipment": spec["equipment"], "muscle": spec["primaryMuscle"], "decision": "UNSICHER",
                         "note": f"⚠ FORCE_NO_GIF-Konflikt ({reason}): fruehere Tiefensuche hat ein GIF fuer diese "
                                 "Uebung bewusst ausgeschlossen -- neuer Treffer NICHT automatisch uebernommen, "
                                 "manuelle Review noetig"})
        elif bundled:
            new_overrides[name] = gif
            rows.append({"name": name, "datasetId": matched_entry["id"], "gif": gif,
                         "equipment": spec["equipment"], "muscle": spec["primaryMuscle"],
                         "decision": "NEWLY-VALID-FREE", "note": reason})
        else:
            pending.append({
                "appName": name,
                "datasetId": matched_entry["id"],
                "gifUrl": matched_entry.get("gif_url", ""),
                "equipment": spec["equipment"],
                "targetMuscle": spec["primaryMuscle"],
            })
            rows.append({"name": name, "datasetId": matched_entry["id"], "gif": gif,
                         "equipment": spec["equipment"], "muscle": spec["primaryMuscle"],
                         "decision": "PENDING-LICENSE", "note": reason})

    return rows, new_overrides, pending, integrity_warnings


def write_report(rows, counts, total, integrity_warnings):
    lines = [
        "# GIF-Match-Report V2 (lokales exercises.json, kein Remote-Download)",
        "",
        f"**{counts['VALID']} VALID · {counts['VALID-METADATA-MISMATCH']} VALID-METADATA-MISMATCH · "
        f"{counts['OVERRIDE-FILE-MISSING']} OVERRIDE-FILE-MISSING · "
        f"{counts['NEWLY-VALID-FREE']} NEWLY-VALID-FREE · "
        f"{counts['PENDING-LICENSE']} PENDING-LICENSE · {counts['UNSICHER']} UNSICHER · "
        f"{counts['NO-MATCH']} NO-MATCH** (Gesamt {total})",
        "",
    ]
    if integrity_warnings:
        lines.append("## ⚠ Integritaets-Warnungen")
        lines.append("")
        for w in integrity_warnings:
            lines.append(f"- {w}")
        lines.append("")
    lines.append("## Alle Uebungen")
    lines.append("")
    lines.append("| Übung | Dataset-ID | GIF | Equipment | Muskel | Entscheidung | Hinweis |")
    lines.append("|---|---|---|---|---|---|---|")
    for r in sorted(rows, key=lambda r: (r["decision"], r["name"])):
        lines.append(f"| {r['name']} | {r['datasetId']} | `{r['gif']}` | {r['equipment']} | {r['muscle']} | "
                      f"{r['decision']} | {r['note']} |")
    lines.append("")
    with open(REPORT_V2_MD, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def main():
    args = parse_args()

    specs = parse_library_specs(LIBRARY_SWIFT)
    en_names = load_en_names(XCSTRINGS)
    log(f"{len(specs)} App-Uebungen aus ExerciseLibraryData.swift geladen.")

    with open(args.dataset, encoding="utf-8") as f:
        dataset = json.load(f)
    log(f"{len(dataset)} Dataset-Eintraege geladen (lokal: {args.dataset}).")

    bundled_files = set(os.listdir(GIFS_DEST_DIR))
    log(f"{len(bundled_files)} GIF-Dateien bereits im Bundle ({GIFS_DEST_DIR}).")

    existing_overrides = load_or_seed_overrides()
    log(f"{len(existing_overrides)} bestehende Overrides geladen.")

    rows, new_overrides, pending, integrity_warnings = classify(
        specs, en_names, dataset, bundled_files, existing_overrides
    )

    assert len(rows) == len(specs), f"Zeilenzahl {len(rows)} != Specs {len(specs)}"
    counts = collections.Counter(r["decision"] for r in rows)
    assert sum(counts.values()) == len(specs), "Bucket-Summe muss der Spec-Anzahl entsprechen"

    merged = existing_overrides
    if new_overrides:
        merged = {**existing_overrides, **new_overrides}
        with open(OVERRIDES_JSON, "w", encoding="utf-8") as f:
            json.dump(merged, f, ensure_ascii=False, indent=2, sort_keys=True)
            f.write("\n")

        # Nur bei echten neuen Treffern neu generieren -- sonst produziert ein
        # reiner Lesevorgang eine inhaltlich identische, aber anders sortierte
        # Datei und damit Diff-Rauschen in der von Hand gepflegten Quelle.
        overrides_pairs = build_normalized_pairs(list(merged.items()), "ExerciseGifOverrides.swift")
        write_swift_table(
            GEN_OVERRIDES_SWIFT, "ExerciseGifOverrides", overrides_pairs,
            "// Aus exercise_gif_overrides.json — dort pflegen, nicht hier.",
        )

    # Selbstpruefung: jeder als VALID/NEWLY-VALID-FREE gemeldete Treffer muss
    # (abgesehen von der bereits separat gemeldeten Integritaets-Warnung)
    # wirklich im Bundle liegen -- kein Treffer wird "frei" behauptet, ohne
    # dass die Datei tatsaechlich existiert.
    for r in rows:
        if r["decision"] in ("VALID", "VALID-METADATA-MISMATCH", "NEWLY-VALID-FREE") and "fehlt im Bundle" not in r["note"]:
            assert r["gif"] in bundled_files, f"{r['name']}: {r['gif']!r} angeblich gebuendelt, ist es aber nicht"
        if r["decision"] == "OVERRIDE-FILE-MISSING":
            assert r["gif"] not in bundled_files, f"{r['name']}: OVERRIDE-FILE-MISSING, aber Datei liegt im Bundle"

    pending_sorted = sorted(pending, key=lambda p: p["appName"])
    with open(PENDING_LICENSE_JSON, "w", encoding="utf-8") as f:
        json.dump(pending_sorted, f, ensure_ascii=False, indent=2)
        f.write("\n")

    write_report(rows, counts, len(specs), integrity_warnings)

    log("")
    log(f"VALID {counts['VALID']} | VALID-METADATA-MISMATCH {counts['VALID-METADATA-MISMATCH']} | "
        f"OVERRIDE-FILE-MISSING {counts['OVERRIDE-FILE-MISSING']} | "
        f"NEWLY-VALID-FREE {counts['NEWLY-VALID-FREE']} | "
        f"PENDING-LICENSE {counts['PENDING-LICENSE']} | UNSICHER {counts['UNSICHER']} | "
        f"NO-MATCH {counts['NO-MATCH']} | Gesamt {len(specs)}")
    if integrity_warnings:
        log(f"WARNUNG ({len(integrity_warnings)}): bestehende Overrides ohne Datei im Bundle:")
        for w in integrity_warnings:
            log(f"  {w}")


if __name__ == "__main__":
    main()
