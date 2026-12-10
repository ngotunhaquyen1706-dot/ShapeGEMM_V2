"""Export an independently approved ShapeGEMM V2.1 calibration."""
import argparse
import csv
import hashlib
import json
import math
import shutil
import struct
from pathlib import Path
from tempfile import TemporaryDirectory

MODEL_SHA256 = "74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db"
IDS = [(p, l, h) for p in range(3) for l in range(24) for h in range(14)]
FIELDS = ["profile", "layer", "head", "lambda_q14", "delta_q12"]
BALANCE = [f"d{i}" for i in range(64)]
ARTIFACTS = [
    "coefficients.csv", "coefficients.bin", "coefficients.mem",
    "calibration_metadata.json", "llama_calibration.txt",
    "export_coefficients.py", "verify_coefficients.py", "CALIBRATION_REPORT.md",
    "protocol.json", "validation.json",
]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read_table(path):
    rows = {}
    with path.open(newline="", encoding="utf-8-sig") as stream:
        reader = csv.DictReader(stream)
        if not reader.fieldnames or sorted(reader.fieldnames) != sorted(FIELDS + BALANCE):
            raise ValueError("expected columns: " + ",".join(FIELDS + BALANCE))
        for row in reader:
            if None in row:
                raise ValueError("extra CSV values")
            p, l, h, lam, delta = (int(row[key]) for key in FIELDS)
            key = (p, l, h)
            if key not in IDS or key in rows:
                raise ValueError(f"invalid or duplicate address {key}")
            if not (0 <= lam < 2**15 and -2**23 <= delta < 2**23):
                raise ValueError(f"invalid fixed-point codes at {key}")
            factors = [struct.unpack("<f", struct.pack("<f", float(row[name])))[0] for name in BALANCE]
            if any(not math.isfinite(d) or d <= 0 or 1 / d > 3.4028234663852886e38 for d in factors):
                raise ValueError(f"invalid FP32 balance at {key}")
            rows[key] = (lam, delta, *factors)
    if len(rows) != len(IDS):
        raise ValueError(f"expected {len(IDS)} entries, found {len(rows)}")
    return [rows[key] for key in IDS]


def export(table, protocol, validation, report, output):
    from verify_coefficients import verify

    records = read_table(table)
    evidence = json.loads(validation.read_text(encoding="utf-8"))
    if (evidence.get("decision") != "approved" or not evidence.get("reviewer")
            or evidence.get("model_sha256") != MODEL_SHA256
            or evidence.get("protocol_sha256") != digest(protocol)
            or evidence.get("table_sha256") != digest(table)
            or evidence.get("report_sha256") != digest(report)):
        raise ValueError("review evidence must bind the approved protocol, report, table and pinned GGUF")
    output = output.resolve()
    if output.exists():
        raise FileExistsError("choose a new output directory for the approved package")
    output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=output.parent) as temp:
        stage = Path(temp) / output.name
        stage.mkdir()
        shutil.copyfile(table, stage / "coefficients.csv")
        shutil.copyfile(protocol, stage / "protocol.json")
        shutil.copyfile(validation, stage / "validation.json")
        shutil.copyfile(report, stage / "CALIBRATION_REPORT.md")
        words = [(r[0] << 24) | (r[1] & 0xFFFFFF) for r in records]
        (stage / "coefficients.bin").write_bytes(struct.pack("<1008Q", *words))
        (stage / "coefficients.mem").write_text("".join(f"{w:010X}\n" for w in words), encoding="ascii")
        with (stage / "llama_calibration.txt").open("w", encoding="ascii", newline="\n") as stream:
            stream.write("SHAPEGEMM_V2_1_CALIBRATION\n")
            for row in records:
                stream.write(" ".join(map(str, row)) + "\n")
        metadata = {
            "model_sha256": MODEL_SHA256, "entries": 1008, "bytes": 8064,
            "profile_slots": json.loads(protocol.read_text(encoding="utf-8"))["profile_slots"],
            "address": "profile*336+layer*14+head",
            "layout": "LE64, Lambda U15/Q14 [38:24], Delta S24/Q12 [23:0]",
            "protocol_sha256": digest(protocol), "validation_sha256": digest(validation),
            "binary_sha256": digest(stage / "coefficients.bin"),
        }
        (stage / "calibration_metadata.json").write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
        for name in ("export_coefficients.py", "verify_coefficients.py"):
            shutil.copyfile(Path(__file__).with_name(name), stage / name)
        (stage / "SHA256SUMS.txt").write_text(
            "".join(f"{digest(stage / name)}  {name}\n" for name in ARTIFACTS), encoding="ascii")
        verify(stage)
        stage.rename(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("table", "protocol", "validation", "report", "output"):
        parser.add_argument(arg, type=Path)
    export(**vars(parser.parse_args()))
