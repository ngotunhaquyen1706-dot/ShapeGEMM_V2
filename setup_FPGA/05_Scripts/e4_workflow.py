"""Verify sealed E4 payloads, plan paired runs and checkpoint supported quality inference."""
import argparse
import csv
import json
import math
import os
import platform
import subprocess
import sys
from pathlib import Path
from tempfile import NamedTemporaryFile, TemporaryDirectory

from verify_research_e4 import file_digest

ROOT = Path(__file__).resolve().parents[1]
HANDOFF = ROOT / "06_Evaluation/research_e4"
CALIBRATION = ROOT / "04_Calibration"
GENERATION = HANDOFF / "config/generation.json"
MODEL_SHA = "74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db"
MODES = ("H0", "H1")


def digest(path):
    with path.open("rb") as stream:
        return file_digest(stream, "sha256").hexdigest()


def read(path):
    return json.loads(path.read_bytes())


def write_once(path, value):
    body = (json.dumps(value, sort_keys=True, allow_nan=False, ensure_ascii=False) + "\n").encode()
    if path.exists():
        if path.read_bytes() != body:
            raise ValueError(f"checkpoint conflict: {path}")
        return
    with NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        temporary = Path(stream.name)
        stream.write(body)
        stream.flush()
        os.fsync(stream.fileno())
    try:
        os.link(temporary, path)
    finally:
        temporary.unlink()


def plan(indexes):
    for fixture in indexes["diagnostic"]:
        yield fixture, "diagnostic", "H1", 0, False
    for fixture in indexes["timing"]:
        for mode in MODES:
            yield fixture, "timing", mode, 0, True
        for repeat in range(1, 6):
            for mode in (MODES if repeat % 2 else MODES[::-1]):
                yield fixture, "timing", mode, repeat, False
    for fixture in indexes["quality"]:
        for mode in MODES:
            yield fixture, "quality", mode, 0, False


def indexes():
    sys.path.insert(0, str(HANDOFF))
    from fixture_tools import check_rows
    result = {}
    for kind in ("diagnostic", "quality", "timing"):
        result[kind] = read(HANDOFF / f"fixture-index/{kind}.json")
        check_rows(result[kind], kind)
    return result


def preflight(args, needs_board=False):
    sys.path.insert(0, str(HANDOFF))
    from fixture_tools import verify_payload
    missing = [kind for kind in ("diagnostic", "quality", "timing")
               if not (args.payload / f"{kind}_fixtures.json").is_file()]
    if missing:
        raise FileNotFoundError(f"missing sealed payload in {args.payload}: {', '.join(missing)}")
    verify_payload(args.payload)
    if args.model is not None and digest(args.model) != MODEL_SHA:
        raise ValueError("GGUF SHA256 mismatch")
    subprocess.run([sys.executable, "-B", str(CALIBRATION / "restore_frozen.py"),
                    str(CALIBRATION)], check=True)
    if needs_board:
        if platform.machine() != "aarch64" or not Path("/dev/shapegemm-poll").is_char_device():
            raise RuntimeError("KV260 aarch64 and /dev/shapegemm-poll are required")
        if not args.model or not args.runner or not args.manifest:
            raise ValueError("provide --model, --runner and a sealed --manifest")
        if not args.evaluators:
            raise ValueError("provide --evaluators for the E3 scorer pins")
        subprocess.run([sys.executable, "-B", str(ROOT / "05_Scripts/verify_research_e4.py"),
                        "--model", str(args.model), "--evaluators", str(args.evaluators)], check=True)
        manifest = read(args.manifest)
        if any(manifest["gates"].get(key) != "pass" for key in
               ("environment_and_hook", "smoke_correctness", "seal")):
            raise RuntimeError("protocol E4 gates 0–2 are required")
        if (manifest["profile_slot"] != 2 or manifest["runner_sha256"] != digest(args.runner)
                or manifest["model_sha256"] != MODEL_SHA
                or manifest["coefficients_sha256"] != digest(CALIBRATION / "coefficients.bin")
                or manifest["generation_sha256"] != digest(GENERATION)
                or manifest["payload_sha256"] != read(HANDOFF / "fixture-index/payload-sha256.json")
                or manifest["threads"] != args.threads):
            raise ValueError("sealed manifest differs from this run")
        return manifest
    return None


def quality(args):
    manifest = preflight(args, needs_board=True)
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    write_once(out / "run_identity.json", {"manifest_sha256": digest(args.manifest),
                                          "run_id": manifest["run_id"]})
    rows = read(args.payload / "quality_fixtures.json")
    generation = read(GENERATION)
    for number, row in enumerate(rows):
        prefix = "".join(f"{token}\n" for token in row["input_ids"])
        eos = "".join(f"{token}\n" for token in generation["eos_token_ids"])
        for mode in MODES:
            checkpoint = out / f"{number:03d}-{mode}.json"
            identity = {k: row[k] for k in ("fixture_id", "dataset", "source_id", "cluster_id",
                                            "context_cap", "actual_n", "input_sha256", "answer_sha256")}
            identity.update(run_id=manifest["run_id"], mode=mode, status="measured")
            if checkpoint.exists():
                saved = read(checkpoint)
                if any(saved.get(k) != v for k, v in identity.items()):
                    raise ValueError(f"checkpoint identity mismatch: {checkpoint}")
                continue
            task = "nll" if row["dataset"] == "pg19" else "greedy"
            value = row["target_id"] if task == "nll" else generation["generation_caps"][row["dataset"]]
            command = [str(args.runner.resolve()), mode, str(args.model.resolve()),
                       "", str(args.threads), task, str(value), "", "1"]
            env = os.environ.copy()
            env.pop("E4_TRACE_Q", None)
            if mode == "H1":
                env.update(LLAMA_SHAPEGEMM_PROFILE="2",
                           LLAMA_SHAPEGEMM_CALIBRATION=str(CALIBRATION / "calibration.txt"))
            with TemporaryDirectory(dir=out) as scratch:
                prefix_file = Path(scratch) / "prefix.tokens"
                eos_file = Path(scratch) / "eos.tokens"
                prefix_file.write_text(prefix, encoding="ascii")
                eos_file.write_text(eos, encoding="ascii")
                command[3], command[7] = str(prefix_file), str(eos_file)
                with (out / f"{number:03d}-{mode}.stderr.log").open("ab") as log:
                    proc = subprocess.run(command, env=env, stdout=subprocess.PIPE, stderr=log,
                                          text=True, check=True)
            result = json.loads(proc.stdout)
            if result["mode"] != mode or result["actual_n"] != row["actual_n"]:
                raise ValueError("runner output identity mismatch")
            if task == "nll" and not math.isfinite(result["nll"]):
                raise ValueError("nonfinite NLL")
            if task == "greedy" and (not 0 < len(result["generated_ids"]) <= value
                                     or result["stop_reason"] not in ("eos", "cap")):
                raise ValueError("invalid greedy output")
            write_once(checkpoint, {**result, **identity})


def report(args):
    rows = [read(path) for path in sorted(args.output.glob("[0-9][0-9][0-9]-H?.json"))]
    pairs = {}
    for row in rows:
        pair = pairs.setdefault(row["fixture_id"], {})
        if row["mode"] in pair:
            raise ValueError("duplicate checkpoint")
        pair[row["mode"]] = row
    for pair in pairs.values():
        if len(pair) == 2 and any(pair["H0"][key] != pair["H1"][key] for key in
                                  ("run_id", "input_sha256", "answer_sha256")):
            raise ValueError("pair hash mismatch")
    with (args.output / "quality_cases.jsonl").open("w", encoding="utf-8") as stream:
        for row in rows:
            stream.write(json.dumps(row, ensure_ascii=False, allow_nan=False) + "\n")
    with (args.output / "llm_quality_by_context.csv").open("w", newline="", encoding="utf-8") as stream:
        writer = csv.writer(stream)
        writer.writerow(("dataset", "context_cap", "paired_cases", "metric", "H0", "H1", "delta_percent"))
        for cap in (512, 1024, 2048, "pooled"):
            matched = [p for p in pairs.values() if len(p) == 2 and p["H0"]["dataset"] == "pg19"
                       and (cap == "pooled" or p["H0"]["context_cap"] == cap)]
            if matched:
                values = [math.exp(sum(p[m]["nll"] for p in matched) / len(matched)) for m in MODES]
                writer.writerow(("pg19", cap, len(matched), "prefix_last_ppl", *values,
                                 100 * (values[1] / values[0] - 1)))
    status = {"status": "partial", "diagnostic_expected": 36, "timing_expected": 120,
                      "quality_expected": 186, "quality_inference_checkpoints": len(rows),
                      "paired": sum(len(p) == 2 for p in pairs.values()),
                      "generation_scores": "pending pinned E3 scorer",
                      "power": "NA: no validated prefill interval and meter supplied"}
    (args.output / "validation.json").write_text(json.dumps(status, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(status))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("plan", "preflight", "quality", "report"))
    parser.add_argument("--payload", type=Path, default=HANDOFF / "local-only")
    parser.add_argument("--runner", type=Path)
    parser.add_argument("--model", type=Path)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--evaluators", type=Path)
    parser.add_argument("--threads", type=int, default=4)
    parser.add_argument("--output", type=Path, default=ROOT / "07_Results")
    args = parser.parse_args()
    if args.command == "plan":
        writer = csv.writer(sys.stdout)
        writer.writerow(("fixture_id", "context", "task", "mode", "repeat_id", "warmup"))
        for fixture, task, mode, repeat, warmup in plan(indexes()):
            writer.writerow((fixture["fixture_id"], fixture["context_cap"], task, mode, repeat, int(warmup)))
    elif args.command == "preflight":
        try:
            preflight(args)
        except (FileNotFoundError, ValueError) as error:
            parser.exit(2, f"E4 preflight blocked: {error}\n")
    elif args.command == "quality":
        quality(args)
    else:
        report(args)


if __name__ == "__main__":
    main()
