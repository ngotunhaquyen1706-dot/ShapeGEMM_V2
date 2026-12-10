"""Export the approved cohort from the sealed source and verify exact fixture payloads."""
import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent
CONTEXTS = (512, 1024, 2048)
QUOTAS = {"pg19": 16, "qasper": 5, "gov_report": 5, "ruler": 5}
COUNTS = {"diagnostic": 36, "quality": 93, "timing": 12}
SOURCE_SHA = "7b7979c89a8d5df050388311087c798a0dfa63763fb3a89fdd4e61b4ce6caf39"


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def sha(data):
    return hashlib.sha256(data).hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def rank(key, source):
    return sha(key.encode()), source


def select(source):
    replay, e3 = source["replay"], source["e3"]
    quality, timing = [], []
    for dataset, quota in QUOTAS.items():
        key = "cluster_id" if dataset == "ruler" else "source_id"
        replay_rows = [r for r in replay if r["dataset"] == dataset]
        chosen = min({r[key] for r in replay_rows},
                     key=lambda v: rank(f"42|{dataset}|{v}", v))
        timing.extend(r for r in replay_rows if r[key] == chosen)
        e3_rows = [r for r in e3 if r["dataset"] == dataset]
        if dataset in ("pg19", "ruler"):
            ids = sorted({r[key] for r in e3_rows},
                         key=lambda v: rank(f"42|{dataset}|{v}", v))[:quota]
            quality.extend(r for r in e3_rows if r[key] in ids)
        else:
            for cap in CONTEXTS:
                rows = [r for r in e3_rows if r["context_cap"] == cap]
                quality.extend(sorted(rows, key=lambda r: (
                    *rank(f"42|{dataset}|{cap}|{r[key]}", r[key]), r["fixture_id"]
                ))[:quota])
    return {name: sorted(rows, key=lambda r: (r["context_cap"], r["dataset"], r["fixture_id"]))
            for name, rows in (("diagnostic", replay), ("quality", quality), ("timing", timing))}


def project(row):
    keys = ("phase", "fixture_id", "dataset", "source_id", "cluster_id", "context_cap",
            "actual_n", "input_ids", "input_sha256")
    out = {key: row[key] for key in keys}
    answer_keys = ("target_id", "target_position") if row["dataset"] == "pg19" else ("gold",)
    answer = {key: row[key] for key in answer_keys}
    out.update(answer, answer_sha256=sha(canonical(answer)))
    return out


def index(rows):
    result = []
    for row in rows:
        excluded = {"input_ids", "gold", "target_id", "target_position", "answer_sha256"}
        result.append({k: v for k, v in row.items() if k not in excluded})
    return result


def check_rows(rows, name):
    require(len(rows) == COUNTS[name], f"{name}: wrong row count")
    require(len({r["fixture_id"] for r in rows}) == len(rows), f"{name}: duplicate ID")
    for cap in CONTEXTS:
        for dataset in QUOTAS:
            expected = QUOTAS[dataset] if name == "quality" else (3 if name == "diagnostic" else 1)
            require(sum(r["context_cap"] == cap and r["dataset"] == dataset for r in rows)
                    == expected, f"{name}/{dataset}/{cap}: wrong quota")


def verify_payload(directory):
    sums = json.loads((ROOT / "fixture-index/payload-sha256.json").read_text())
    for name in COUNTS:
        data = (directory / f"{name}_fixtures.json").read_bytes()
        require(sha(data) == sums[name], f"{name}: payload SHA256 mismatch")
        rows = json.loads(data)
        check_rows(rows, name)
        require(index(rows) == json.loads((ROOT / f"fixture-index/{name}.json").read_text()),
                f"{name}: fixture index mismatch")
        for row in rows:
            ids = row["input_ids"]
            require(len(ids) == row["actual_n"] == row["context_cap"],
                    f"{row['fixture_id']}: token count mismatch")
            require(sha(canonical(ids)) == row["input_sha256"],
                    f"{row['fixture_id']}: token checksum mismatch")
            require(project(row) == row, f"{row['fixture_id']}: target/gold checksum mismatch")
    print("PASS: exact diagnostic/quality/timing payloads (36/93/12)")


def export(source_file, directory, write_index):
    data = source_file.read_bytes()
    require(sha(data) == SOURCE_SHA, "fixtures.json differs from sealed source")
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    sums = {}
    for name, selected in select(json.loads(data)).items():
        rows = [project(r) for r in selected]
        check_rows(rows, name)
        body = canonical(rows) + b"\n"
        sums[name] = sha(body)
        path = directory / f"{name}_fixtures.json"
        path.write_bytes(body)
        path.chmod(0o600)
        if write_index:
            (ROOT / f"fixture-index/{name}.json").write_text(
                json.dumps(index(rows), indent=2, ensure_ascii=False) + "\n")
    if write_index:
        (ROOT / "fixture-index/payload-sha256.json").write_text(json.dumps(sums, indent=2) + "\n")
    verify_payload(directory)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--payload", type=Path, default=ROOT / "local-only")
    parser.add_argument("--source", type=Path, help="Exact sealed E1/E2/E3 fixtures.json")
    parser.add_argument("--write-index", action="store_true", help="Maintainer only: write committed indexes")
    args = parser.parse_args()
    if args.source:
        export(args.source, args.payload, args.write_index)
    else:
        if args.write_index:
            parser.error("--write-index requires --source")
        verify_payload(args.payload)


if __name__ == "__main__":
    main()
