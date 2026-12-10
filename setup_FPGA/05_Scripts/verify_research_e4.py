"""Run the unmodified research verifier on Python 3.10 or later."""
import hashlib
from pathlib import Path
import runpy
import sys

HANDOFF = Path(__file__).resolve().parents[1] / "06_Evaluation/research_e4"


def file_digest(stream, algorithm):
    result = hashlib.new(algorithm)
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        result.update(chunk)
    return result


if __name__ == "__main__":
    if not hasattr(hashlib, "file_digest"):
        hashlib.file_digest = file_digest
    sys.path.insert(0, str(HANDOFF))
    runpy.run_path(str(HANDOFF / "verify_setup.py"), run_name="__main__")
