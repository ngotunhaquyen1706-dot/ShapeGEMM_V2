"""Diagnostic-only H0/H1, with positive evidence for native CPU and FPGA IO."""
import argparse
import csv
import json
import math
import os
import platform
import re
import subprocess
import sys
import tempfile
from pathlib import Path

from board_preflight import DEVICE, ROOT, STATE, boot_id, digest, lock, mark, marked, require

MODEL_SHA = "74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db"
TABLE_SHA = "fe2f71b55d180fc0f3bcfd63c2784908a942aa6d252147182d359f3527717a62"
RUNTIME = ROOT / "runtime/kv260_software_v2_1_fixed"
RUNNER = RUNTIME / "bin/shapegemm-e4"
CAL = ROOT / "04_Calibration"
INPUTS = ROOT / "03_Model/DIAGNOSTIC_ONLY"
DMA_FINISH = re.compile(r"^ioctl\(\d+</dev/shapegemm-poll(?:<[^>]*>)?>,\s*(?:0xc0185304|_IOC\(_IOC_READ\|_IOC_WRITE,\s*0x53,\s*0x4,\s*0x18\))[^\n]*\)\s+= 0\s*$", re.M)
FALLBACK = re.compile(r"fallback|uses baseline|H1 rejected|ShapeGEMM:.*(?:failed|error)", re.I)


def runtime():
    require(platform.machine() == "aarch64", "diagnostic runner needs AArch64")
    manifest = json.loads((ROOT / "02_Software/runner_provenance.json").read_bytes())
    require(digest(RUNNER) == manifest["runner_sha256"]
            and digest(RUNTIME / "bin/libllama.so.1") == manifest["libllama_sha256"], "unrecognized runtime bytes")
    subprocess.run(["sha256sum", "-c", "SHA256SUMS.txt", "--quiet"], cwd=RUNTIME, check=True)
    mem = re.search(r"^MemAvailable:\s*(\d+) kB", Path("/proc/meminfo").read_text(), re.M)
    require(mem is not None and int(mem[1]) >= 2 * 1024 * 1024, "reserve at least 2 GiB available RAM")


def run_logged(argv, output, log, env=None):
    with output.open("x", encoding="utf-8") as out, log.open("x", encoding="utf-8") as err:
        subprocess.run(list(map(str, argv)), stdout=out, stderr=err, env=env, check=True)


def smoke(out):
    runtime()
    with lock():
        require(marked() == "driver-ready" and DEVICE.is_char_device(), "preflight driver stage required")
        require(digest(CAL / "coefficients.bin") == TABLE_SHA, "coefficient table hash mismatch")
        subprocess.run([sys.executable, "-B", str(CAL / "verify_coefficients.py"), str(CAL)], check=True)
        mark("smoke-in-progress")
        run_logged([RUNNER, "--probe-fpga", DEVICE], out / "version.json", out / "version.stderr")
        sample = json.loads((out / "version.json").read_bytes())
        require(sample == {"ip_version": "2.1", "dma_mode": "polling"}, "unexpected VERSION result")
        run_logged([sys.executable, "-B", ROOT / "06_Evaluation/scripts/smoke_polling.py",
                    "--table", CAL / "coefficients.bin", "--sha256", TABLE_SHA],
                   out / "coefficient.json", out / "coefficient.stderr")
        value = json.loads((out / "coefficient.json").read_bytes())
        require(value["coefficient_upload_verified"] and value["coefficient_sha256"] == TABLE_SHA,
                "coefficient upload result did not confirm commit")
        mark("smoke-ready")


def verify_trace(mode, trace_paths, n, repeats):
    traces = [p.read_text(errors="replace") for p in trace_paths]
    require(bool(traces), "missing syscall evidence")
    traffic = sum(len(DMA_FINISH.findall(trace)) for trace in traces)
    device_seen = any("/dev/shapegemm-poll" in trace for trace in traces)
    if mode == "H0":
        require(not device_seen, "unexpected H0 polling device activity")
    else:
        # One retained QK frame and one AV frame per layer/query head per prefill.
        require(traffic == 24 * 14 * 2 * repeats,
                f"H1 RX_FINISH count {traffic}, expected {24 * 14 * 2 * repeats} for {n} tokens")
    return traffic


def inference(args, out):
    runtime()
    mode = args.mode
    meta = json.loads((INPUTS / "manifest.json").read_bytes())
    fixture = meta["cases"][str(args.context)]
    ids = INPUTS / fixture["file"]
    model = args.model.resolve()
    require(digest(model) == MODEL_SHA == meta["model_sha256"], "GGUF checksum mismatch")
    tokens = [int(t) for t in ids.read_text().split()]
    require(meta["scope"] == "DIAGNOSTIC_ONLY" and len(tokens) == fixture["tokens"] == args.context
            and digest(ids) == fixture["sha256"], "invalid diagnostic fixture")
    require(1 <= args.threads <= (os.cpu_count() or 1) and 1 <= args.repeats <= 5, "invalid threads or repeats")
    eos = out / "eos.tokens"
    eos.write_text("".join(f"{x}\n" for x in meta["eos_token_ids"]))
    env = {key: val for key, val in os.environ.items() if not key.startswith(("LLAMA_", "LD_"))
           and key != "E4_TRACE_Q"}
    value = fixture["target_id"] if args.task == "nll" else args.generate if args.task == "greedy" else 0
    require(args.task != "greedy" or 1 <= value <= 512, "generation cap outside CLI contract")
    env["E4_TRACE_Q"] = "1"
    trace_base = out / "syscall"
    argv = ["strace", "-ff", "-yy", "-X", "raw", "-e", "trace=open,openat,ioctl", "-o", trace_base,
            RUNNER, mode, model, ids, args.threads, args.task, value, eos, args.repeats]
    def execute():
        run_logged(argv, out / "runner.jsonl", out / "runner.stderr", env)
        log = (out / "runner.stderr").read_text(errors="replace")
        allowed = "ShapeGEMM: baseline fallback (single-token decode)"
        check_log = log.replace(allowed, "") if args.task == "greedy" else log
        require(not FALLBACK.search(check_log), "unexpected fallback or runtime failure in log")
        q = re.findall(r"^E4 q Qcur-(\d+) head_dim=64 heads=14 tokens=(\d+)$", log, re.M)
        layers = [int(layer) for layer, n in q if int(n) == args.context]
        # The callback may observe the same named tensor more than once.
        require(set(layers) == set(range(24)) and min(layers.count(i) for i in range(24)) >= args.repeats,
                "incomplete full-prefix Q capture scope")
        rx = verify_trace(mode, list(out.glob("syscall.*")), args.context, args.repeats)
        rows = [json.loads(line) for line in (out / "runner.jsonl").read_text().splitlines()]
        require(len(rows) == args.repeats, "runner returned incomplete repeats")
        for i, row in enumerate(rows):
            ms = row["prefill_total_ms"]
            require(row["mode"] == mode and row["actual_n"] == args.context and row["repeat_id"] == i
                    and math.isfinite(ms) and ms > 0, "invalid runner record")
            if args.task == "nll":
                require(math.isfinite(row["nll"]), "nonfinite NLL")
            if args.task == "greedy":
                generated = row["generated_ids"]
                require(0 < len(generated) <= value and row["stop_reason"] in {"eos", "cap"}
                        and all(type(t) is int and t >= 0 for t in generated)
                        and (generated[-1] in meta["eos_token_ids"]) == (row["stop_reason"] == "eos"),
                        "invalid greedy output")
            row.update(scope="DIAGNOSTIC_ONLY", status="measured_with_trace", throughput_tokens_s=args.context * 1000 / ms,
                       input_sha256=fixture["sha256"], target_id=fixture["target_id"] if args.task == "nll" else None,
                       task=args.task, boot_id=boot_id(), threads=args.threads, model_sha256=MODEL_SHA,
                       runner_sha256=digest(RUNNER), rx_finish_count=rx, trace_scope="strace + E4_TRACE_Q")
        (out / "summary.json").write_text(json.dumps(rows, indent=2) + "\n")
    if mode == "H0":
        execute()
    else:
        with lock():
            require(marked() == "smoke-ready" and DEVICE.is_char_device(), "valid smoke result in same boot required")
            subprocess.run([sys.executable, "-B", str(CAL / "verify_coefficients.py"), str(CAL)], check=True)
            require(digest(CAL / "coefficients.bin") == TABLE_SHA, "wrong frozen table")
            env.update(LLAMA_SHAPEGEMM_PROFILE="2", LLAMA_SHAPEGEMM_CALIBRATION=str(CAL / "calibration.txt"))
            mark("h1-in-progress")
            execute()
            mark("smoke-ready")


def compare(args):
    import statistics

    results = [json.loads(path.read_bytes()) for path in (args.h0, args.h1)]
    with args.destination.open("x", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(("scope", "tokens", "h0_median_ms", "h1_median_ms",
                         "h0_tokens_s", "h1_tokens_s", "speedup_with_trace"))
        h0, h1 = results
        keys = ("scope", "trace_scope", "actual_n", "threads", "model_sha256", "runner_sha256", "input_sha256", "boot_id")
        require(len(h0) == len(h1) and bool(h0) and all(
            r["mode"] == mode and r["task"] == "prefill" and all(r[k] == h0[0][k] for k in keys)
            for rows, mode in zip(results, ("H0", "H1")) for r in rows), "unpaired diagnostic records")
        n = h0[0]["actual_n"]
        a, b = [statistics.median(r["prefill_total_ms"] for r in rows) for rows in (h0, h1)]
        writer.writerow(("DIAGNOSTIC_ONLY_WITH_TRACE", n, a, b, n * 1000 / a, n * 1000 / b, a / b))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="mode", required=True)
    for name in ("H0", "H1", "smoke"):
        item = sub.add_parser(name)
        item.add_argument("--output", type=Path, default=ROOT / "07_Results")
        if name != "smoke":
            item.add_argument("--model", type=Path, default=ROOT / "03_Model/qwen2.5-0.5b-instruct-q4_k_m.gguf")
            item.add_argument("--context", type=int, choices=(512, 1024, 2048), default=512)
            item.add_argument("--threads", type=int, default=4)
            item.add_argument("--task", choices=("prefill", "nll", "greedy"), default="prefill")
            item.add_argument("--generate", type=int, default=8)
            item.add_argument("--repeats", type=int, default=1)
    item = sub.add_parser("compare")
    for param in ("h0", "h1", "destination"):
        item.add_argument(param, type=Path)
    args = parser.parse_args()
    try:
        if args.mode == "compare":
            compare(args)
        else:
            out = Path(tempfile.mkdtemp(prefix=f"{args.mode}-", dir=args.output.resolve()))
            print(f"Diagnostic logs: {out}", flush=True)
            if args.mode == "smoke":
                smoke(out)
            else:
                inference(args, out)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        parser.exit(2, f"BLOCKED: {error}. Preserve logs and PL on hardware failure.\n")
