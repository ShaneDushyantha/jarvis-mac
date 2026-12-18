"""Build step: keep only the British male voices offered in Settings.

    python3 trim_voices.py SOURCE.bin DEST.bin
Falls back to copying the full file if anything looks unexpected.
"""
import shutil
import sys

import numpy as np

KEEP = ["bm_daniel", "bm_george", "bm_lewis", "bm_fable",
        "bf_emma", "bf_isabella", "bf_alice", "bf_lily", "af_heart", "af_nova"]

source, dest = sys.argv[1], sys.argv[2]
try:
    voices = np.load(source)
    missing = [name for name in KEEP if name not in voices.files]
    if missing:
        raise ValueError(f"missing voices: {missing}")
    with open(dest, "wb") as handle:
        np.savez(handle, **{name: voices[name] for name in KEEP})
    print("trimmed voices to", ", ".join(KEEP))
except Exception as error:
    print("voice trim skipped:", error)
    shutil.copyfile(source, dest)
