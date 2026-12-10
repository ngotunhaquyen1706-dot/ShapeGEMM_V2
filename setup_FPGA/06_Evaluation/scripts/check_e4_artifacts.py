"""Inventory canonical artifacts without changing their byte seals."""
import argparse
import hashlib
import json
from pathlib import Path


AP = Path("Official_experiment_for_paper/attention_precision")
OFF = AP / "SETUP/official"
RESULT = AP / "RESULT/OUTPUT/official"
MODEL = "74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db"

PINS = {
    "Nghiên cứu thuật toán/OFFICIAL_EVALUATION_PROTOCOL_V2.md":
        "c4d86b15c0158d8ed6e6709f94d93de314ca04dd4647ad3ad63bd2fb5b96abe8",
    OFF / "config/downstream_profiles/E4-aggressive.json":
        "4e59a7673cfe1785796f748dd617a8675e8fa60496ea1895b2ecd0d778c0de43",
    OFF / "config/balancing.json":
        "8cfa17ce56b8be48bf443a7266b52bc03272eb6971fb9175113ab1789358afb7",
    OFF / "assets/model/qwen2.5-0.5b-instruct-q4_k_m.gguf": MODEL,
}
REQUIRED = [
    "research_note_handoff/FROZEN_ALGORITHM_SPEC.json", "research_note_handoff/HARDWARE_MODULE_SPEC.md",
    *(OFF / "config" / p for p in (
        "fixtures.json", "dataset_manifest.json", "exclusion_manifest.json",
        "run_manifest.json", "run_manifest.json.sha256", "run_manifest_e3.json", "run_manifest_e3.json.sha256",
    )),
    OFF / "inputs/inputs.jsonl",
    RESULT / "analysis-v2/provenance/relocation.json",
    RESULT / "evidence/host-runtime-and-evaluators.json",
    *(OFF / f"{p}.py" for p in ("contract", "replay", "runner", "metrics", "datasets", "ruler")),
    *(OFF / "assets" / p for p in ("tokenizer", "longbench", "ruler")),
    AP / "SETUP/src/integer_attention.py", AP / "SETUP/development",
]


def inventory(root, model=None):
    entries = []
    for relative, pin in [*PINS.items(), *((path, None) for path in REQUIRED)]:
        path = root / relative
        if pin == MODEL and model is not None:
            path = model
        digest = None
        if path.is_file():
            with path.open("rb") as handle:
                digest = hashlib.file_digest(handle, "sha256").hexdigest()
        status = "missing"
        if path.exists():
            status = ("sha256_verified" if digest == pin else "sha256_mismatch") if pin else "present_unverified"
        entries.append({"canonical": str(relative), "local": str(path), "status": status, "sha256": digest})
    return entries


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("--model", type=Path)
    args = parser.parse_args()
    entries = inventory(args.root, args.model)
    print(json.dumps(entries, indent=2, ensure_ascii=False))
    raise SystemExit(any(e["status"] in {"missing", "sha256_mismatch"} for e in entries))

