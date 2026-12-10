"""Recover the three frozen research policies as a V2.1 coefficient table."""
import argparse
import csv
import hashlib
import json
import math
import struct
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

from export_coefficients import BALANCE, FIELDS, MODEL_SHA256, digest, read_table

PROFILES = {
    "E2-conservative.json": "e16f8b00eff2e74b0a8dc11d64c9a32b9783d18e00c1fc1867250eeeb2df452c",
    "E3-regularized-balanced.json": "7c583680a7a10917da882b0161a02bbf750ee3194e4f1d4ff7b1c2e317aef41e",
    "E4-aggressive.json": "4e59a7673cfe1785796f748dd617a8675e8fa60496ea1895b2ecd0d778c0de43",
}
BALANCING = "8cfa17ce56b8be48bf443a7266b52bc03272eb6971fb9175113ab1789358afb7"
PROTOCOL = "c4d86b15c0158d8ed6e6709f94d93de314ca04dd4647ad3ad63bd2fb5b96abe8"
SLOTS = {"conservative": 0, "balanced": 1, "aggressive": 2}
REVISION = "9217f5db79a29953eb74d5343926648285ec7e67"
FILES = ("coefficients.csv", "coefficients.bin", "coefficients.mem", "llama_calibration.txt",
         "calibration.txt", "calibration_metadata.json")


def fp32(value):
    return struct.unpack("<f", struct.pack("<f", value))[0]


def pinned(path, pin):
    if digest(path) != pin:
        raise ValueError(f"SHA256 mismatch: {path}")
    return path.read_bytes()


def records(research):
    protocol, = research.rglob("OFFICIAL_EVALUATION_PROTOCOL_V2.md")
    pinned(protocol, PROTOCOL)
    handoff = research / "E4_SETUP/config"
    evidence = (research / "research_note_handoff/evidence/experiments/attention_precision"
                / "layer_head/downstream_profiles")
    pinned(handoff / "E4-aggressive.json", PROFILES["E4-aggressive.json"])
    balance = [fp32(x) for x in json.loads(pinned(handoff / "balancing.json", BALANCING))
               ["Q01-model"]["factors"]["0"]]
    if len(balance) != 64 or any(not math.isfinite(x) or x <= 0 for x in balance):
        raise ValueError("invalid frozen C11 balancing vector")
    for slot, (filename, pin) in enumerate(PROFILES.items()):
        profile = json.loads(pinned(evidence / filename, pin))
        assignments = profile["profile"]["assignments"]
        if profile["model_revision"] != REVISION or len(assignments) != 336:
            raise ValueError(f"model/geometry mismatch: {filename}")
        for address, row in enumerate(assignments):
            layer, head = divmod(address, 14)
            context = row["contexts"]["2048"]
            if ((row["layer"], row["head"], row["kv_group"]) != (layer, head, head // 7)
                    or any(row["contexts"][n] != context for n in ("512", "1024"))
                    or context["bypass"]):
                raise ValueError(f"wrong frozen assignment: {filename}/{address}")
            parameters = context["parameters"]
            # Match official/replay.py codes(): FP32 input, scale, ties-to-even.
            lam = round(fp32(parameters["weight"]) * 2**14)
            delta = round(fp32(parameters["delta"]) * 2**12)
            yield slot, layer, head, lam, delta, *balance


def restore(research, output):
    rows = list(records(research))
    output.mkdir(parents=True, exist_ok=True)
    if any((output / name).exists() for name in FILES):
        raise FileExistsError("use a fresh output directory")
    with TemporaryDirectory(dir=output) as temp:
        stage = Path(temp)
        with (stage / "coefficients.csv").open("w", encoding="ascii", newline="") as f:
            writer = csv.writer(f, lineterminator="\n")
            writer.writerow(FIELDS + BALANCE)
            writer.writerows(rows)
        table = read_table(stage / "coefficients.csv")
        words = [(r[0] << 24) | (r[1] & 0xFFFFFF) for r in table]
        (stage / "coefficients.bin").write_bytes(struct.pack("<1008Q", *words))
        (stage / "coefficients.mem").write_bytes("".join(f"{w:010X}\n" for w in words).encode("ascii"))
        text = "SHAPEGEMM_V2_1_CALIBRATION\n" + "".join(" ".join(map(str, row)) + "\n" for row in table)
        for name in ("llama_calibration.txt", "calibration.txt"):
            (stage / name).write_bytes(text.encode("ascii"))
        meta = {"status": "verified_frozen_transfer", "model_sha256": MODEL_SHA256,
                "model_revision": REVISION, "profile_slots": SLOTS, "entries": len(table), "bytes": 8064,
                "profile_sources_sha256": PROFILES, "balancing_sha256": BALANCING,
                "balancing_source": 'Q01-model.factors["0"]', "protocol_sha256": PROTOCOL,
                "independent_v21_quality_validation": "pending_sealed_payload",
                "hardware_validation": "not_run",
                "artifacts_sha256": {name: digest(stage / name) for name in FILES[:-1]}}
        (stage / "calibration_metadata.json").write_bytes((json.dumps(meta, indent=2) + "\n").encode())
        for name in FILES:
            (stage / name).rename(output / name)


def verify(directory, research=None, golden=None, harness=None):
    table = read_table(directory / "coefficients.csv")
    if research is not None and [row[3:] for row in records(research)] != table:
        raise ValueError("CSV differs from frozen profiles")
    meta = json.loads((directory / "calibration_metadata.json").read_bytes())
    if (meta["profile_slots"] != SLOTS or meta["entries"] != 1008 or meta["bytes"] != 8064
            or meta["profile_sources_sha256"] != PROFILES or meta["protocol_sha256"] != PROTOCOL
            or meta["balancing_sha256"] != BALANCING or meta["model_sha256"] != MODEL_SHA256
            or meta["artifacts_sha256"] != {name: digest(directory / name) for name in FILES[:-1]}):
        raise ValueError("metadata or hash mismatch")
    binary = (directory / "coefficients.bin").read_bytes()
    words = list(struct.unpack("<1008Q", binary))
    if any(w >> 39 for w in words):
        raise ValueError("reserved bits set")
    if (directory / "coefficients.mem").read_text().splitlines() != [f"{w:010X}" for w in words]:
        raise ValueError("MEM mismatch")
    path = directory / "llama_calibration.txt"
    if path.read_bytes() != (directory / "calibration.txt").read_bytes():
        raise ValueError("llama.cpp calibration alias mismatch")
    header, *lines = path.read_text().splitlines()
    if header != "SHAPEGEMM_V2_1_CALIBRATION" or len(lines) != 1008:
        raise ValueError("invalid llama.cpp calibration format")
    for word, line, row in zip(words, lines, table):
        lam, delta, *balance = line.split()
        code = word & 0xFFFFFF
        if ((word >> 24, (code ^ 0x800000) - 0x800000) != row[:2]
                or (int(lam), int(delta), *map(float, balance)) != row):
            raise ValueError("binary/loader/CSV disagreement")
    if golden:
        sys.path.insert(0, str(golden))
        from coefficient_ram_golden import decode, dma_payload
        if dma_payload(words) != binary or list(map(decode, words)) != [r[:2] for r in table]:
            raise ValueError("Golden Model mismatch")
    if harness:
        with TemporaryDirectory() as tmp:
            encoded = Path(tmp) / "coefficients.bin"
            subprocess.run([str(harness.resolve()), "encode", str(path), str(encoded)], check=True)
            if encoded.read_bytes() != binary:
                raise ValueError("llama.cpp encoder mismatch")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--research", type=Path)
    parser.add_argument("--golden", type=Path)
    parser.add_argument("--harness", type=Path)
    parser.add_argument("--restore", action="store_true")
    args = parser.parse_args()
    if args.restore:
        if args.research is None:
            parser.error("--restore requires --research")
        restore(args.research, args.directory)
    verify(args.directory, args.research, args.golden, args.harness)
    print("1008 frozen entries verified. Aggressive = slot 2.")
