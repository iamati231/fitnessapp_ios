"""Regressionstest: build_secondary_muscles.py muss exercises.json und
exercise_gif_overrides.json ueber die Exercise-ID matchen, nicht ueber den
vollen GIF-Dateinamen -- overrides.json traegt keinen Hash-Suffix,
exercises.json immer einen.

Lauf: py -I .scripts/test_build_secondary_muscles.py
"""
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
from build_secondary_muscles import gif_id

DATASET_GIF_URL = "videos/0032-ila4NZS.gif"  # exercises.json: Id + Hash-Suffix
OVERRIDE_VALUE = "0032.gif"                  # exercise_gif_overrides.json: nur Id

# Der eigentliche Bug: direkter String-Vergleich der beiden rohen Werte schlaegt
# fehl, weil exercises.json einen Hash anhaengt, den overrides.json nicht hat.
assert os.path.basename(DATASET_GIF_URL) != OVERRIDE_VALUE

# Die Fix: beide Seiten muessen ueber gif_id() auf dieselbe Id abgebildet werden.
assert gif_id(DATASET_GIF_URL) == gif_id(OVERRIDE_VALUE) == "0032"

print("OK: gif_id matcht exercises.json und exercise_gif_overrides.json ueber die Id.")
