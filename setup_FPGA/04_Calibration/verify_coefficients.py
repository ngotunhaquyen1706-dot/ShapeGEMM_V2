"""Cross-check calibration CSV, AXI binary, RAM MEM, llama.cpp table and hashes."""
import argparse
import json
import struct
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

from export_coefficients import ARTIFACTS, MODEL_SHA256, digest, read_table


def verify(directory, harness=None, golden_dir=None):
    table = read_table(directory / "coefficients.csv")
    checksums = (directory / "SHA256SUMS.txt").read_text(encoding="ascii").splitlines()
    if checksums != [f"{digest(directory / name)}  {name}" for name in ARTIFACTS]:
        raise ValueError("checksum manifest mismatch")
    raw = (directory / "coefficients.bin").read_bytes()
    if len(raw) != 8064:
        raise ValueError("binary must contain exactly 8064 bytes")
    words = [item[0] for item in struct.iter_unpack("<Q", raw)]
    if any(w >> 39 for w in words):
        raise ValueError("nonzero reserved AXI bits")
    if (directory / "coefficients.mem").read_text(encoding="ascii").splitlines() != [f"{w:010X}" for w in words]:
        raise ValueError("MEM differs from AXI words")
    for index, (word, row) in enumerate(zip(words, table)):
        delta = word & 0xFFFFFF
        decoded = (word >> 24, (delta ^ 0x800000) - 0x800000)
        if decoded != row[:2]:
            raise ValueError(f"binary differs from CSV at address {index}")
    text = directory / "llama_calibration.txt"
    magic, *lines = text.read_text(encoding="ascii").splitlines()
    if magic != "SHAPEGEMM_V2_1_CALIBRATION" or len(lines) != 1008:
        raise ValueError("llama.cpp calibration text geometry mismatch")
    for line, row in zip(lines, table):
        lam, delta, *balance = line.split()
        if (int(lam), int(delta), *map(float, balance)) != row:
            raise ValueError("llama.cpp table differs from CSV")
    metadata = json.loads((directory / "calibration_metadata.json").read_text(encoding="utf-8"))
    protocol = directory / "protocol.json"
    evidence = directory / "validation.json"
    review = json.loads(evidence.read_text(encoding="utf-8"))
    expected = {
        "binary_sha256": digest(directory / "coefficients.bin"),
        "protocol_sha256": digest(protocol), "validation_sha256": digest(evidence),
        "model_sha256": MODEL_SHA256, "entries": 1008, "bytes": 8064,
        "profile_slots": json.loads(protocol.read_text(encoding="utf-8"))["profile_slots"],
    }
    if any(metadata[key] != value for key, value in expected.items()):
        raise ValueError("metadata mismatch")
    if (review.get("decision") != "approved" or not review.get("reviewer")
            or review.get("protocol_sha256") != expected["protocol_sha256"]
            or review.get("model_sha256") != MODEL_SHA256
            or review.get("table_sha256") != digest(directory / "coefficients.csv")
            or review.get("report_sha256") != digest(directory / "CALIBRATION_REPORT.md")):
        raise ValueError("review evidence mismatch")
    if golden_dir:
        import sys
        sys.path.insert(0, str(golden_dir))
        from coefficient_ram_golden import decode, dma_payload
        if dma_payload(words) != raw or [decode(w) for w in words] != [r[:2] for r in table]:
            raise ValueError("Golden Model disagrees")
    if harness:
        with TemporaryDirectory() as temp:
            encoded = Path(temp) / "llama.bin"
            subprocess.run([str(harness.resolve()), "encode", str(text), str(encoded)], check=True)
            if encoded.read_bytes() != raw:
                raise ValueError("llama.cpp encoder disagrees")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--harness", type=Path)
    parser.add_argument("--golden-dir", type=Path)
    parser.add_argument("--research", type=Path, help="source repository for a frozen transfer")
    args = parser.parse_args()
    metadata = json.loads((args.directory / "calibration_metadata.json").read_text(encoding="utf-8"))
    if metadata.get("status") == "verified_frozen_transfer":
        from restore_frozen import verify as verify_frozen
        verify_frozen(args.directory, args.research, args.golden_dir, args.harness)
    else:
        verify(args.directory, args.harness, args.golden_dir)
    print("Coefficient package checks completed.")
