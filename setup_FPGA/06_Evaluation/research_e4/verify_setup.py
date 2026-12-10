"""Verify E4 handoff inputs and upstream assets without loading a model."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

from fixture_tools import ROOT, verify_payload

MODEL_NAME = "qwen2.5-0.5b-instruct-q4_k_m.gguf"
MODEL_SHA = "74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db"


def check(path, expected):
    with path.open("rb") as stream:
        actual = hashlib.file_digest(stream, "sha256").hexdigest()
    if actual != expected:
        raise ValueError(f"SHA256 mismatch: {path}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--payload", type=Path)
    parser.add_argument("--model", type=Path)
    parser.add_argument("--evaluators", type=Path)
    args = parser.parse_args()
    for line in (ROOT / "SHA256SUMS").read_text().splitlines():
        digest, name = line.split("  ", 1)
        check(ROOT / name, digest)
    for name in ("run_manifest.json", "run_manifest_e3.json"):
        path = ROOT / "provenance" / name
        check(path, path.with_suffix(".json.sha256").read_text().split()[0])
    check(ROOT / "config/E4-aggressive.json",
          "4e59a7673cfe1785796f748dd617a8675e8fa60496ea1895b2ecd0d778c0de43")
    check(ROOT / "config/balancing.json",
          "8cfa17ce56b8be48bf443a7266b52bc03272eb6971fb9175113ab1789358afb7")
    evidence = json.loads((ROOT / "provenance/host-runtime-and-evaluators.json").read_text())
    for name, digest in evidence["serialized_gguf_tokenizer"].items():
        check(ROOT / "tokenizer" / name, digest)
    print("PASS: Git package, original seals, profile, balancing and tokenizer")
    if args.model:
        check(args.model, MODEL_SHA)
        print("PASS: pinned GGUF")
    else:
        print("NOT CHECKED: GGUF (--model)")
    if args.evaluators:
        for name, pin in evidence["evaluators"].items():
            checkout = args.evaluators / name
            revision = subprocess.check_output(
                ["git", "-C", str(checkout), "rev-parse", "HEAD"], text=True).strip()
            if revision != pin["revision"]:
                raise ValueError(f"Wrong evaluator revision: {checkout}")
            for file, digest in pin["files"].items():
                check(checkout / file, digest)
        print("PASS: pinned evaluator commits and official file hashes")
    else:
        print("NOT CHECKED: upstream evaluators (--evaluators)")
    if args.payload:
        verify_payload(args.payload)
    else:
        print("NOT CHECKED: exact input payload (--payload)")


if __name__ == "__main__":
    main()
