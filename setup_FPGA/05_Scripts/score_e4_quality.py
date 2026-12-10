"""Score E4 quality checkpoints using the frozen E3 scorer and tokenizer."""
import argparse
import csv
import importlib.metadata
import json
import math
import subprocess
import sys
from pathlib import Path

from e4_workflow import HANDOFF, MODES, digest, read, write_once


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for option in ("research", "evaluators", "payload", "raw", "output"):
        parser.add_argument("--" + option, type=Path, required=True)
    args = parser.parse_args()
    subprocess.run([sys.executable, "-B", str(Path(__file__).with_name("verify_research_e4.py")),
                    "--payload", str(args.payload), "--evaluators", str(args.evaluators)], check=True)
    if importlib.metadata.version("transformers") != "4.57.6":
        raise ValueError("E3 tokenizer requires transformers 4.57.6")
    setup = args.research / "Official_experiment_for_paper/attention_precision/SETUP"
    sys.path.insert(0, str(setup.resolve()))
    from official.datasets import longbench_scorer, ruler_scorer
    from transformers import AutoTokenizer
    tokenizer = AutoTokenizer.from_pretrained(HANDOFF / "tokenizer", local_files_only=True,
                                               trust_remote_code=False)
    longbench = longbench_scorer(args.evaluators / "longbench")
    ruler = ruler_scorer(args.evaluators / "ruler")
    cases = read(args.payload / "quality_fixtures.json")
    args.output.mkdir(parents=True, exist_ok=True)
    scored = []
    for i, case in enumerate(cases):
        for mode in MODES:
            source = args.raw / f"{i:03d}-{mode}.json"
            if not source.exists():
                continue
            measured = read(source)
            for field in ("fixture_id", "input_sha256", "answer_sha256"):
                if measured[field] != case[field]:
                    raise ValueError(f"sealed pair mismatch: {source}")
            if measured["mode"] != mode:
                raise ValueError(f"invalid mode: {source}")
            row = {**measured, "checkpoint_sha256": digest(source)}
            task = case["dataset"]
            if task != "pg19":
                text = tokenizer.decode(row["generated_ids"], skip_special_tokens=True)
                score = ruler(text, case["gold"]) if task == "ruler" else longbench(task, text, case["gold"])
                if not math.isfinite(score) or not 0 <= score <= 1:
                    raise ValueError(f"invalid evaluator score: {source}")
                row.update(generated_text=text, raw_score=score, generation_length=len(row["generated_ids"]),
                           scorer="ruler@c3f5e3b" if task == "ruler" else "longbench@2e00731")
            write_once(args.output / source.name, row)
            scored.append(row)
    by_key = {(row["fixture_id"], row["mode"]): row for row in scored}
    with (args.output / "quality_cases.jsonl").open("w", encoding="utf-8") as stream:
        for row in scored:
            stream.write(json.dumps(row, ensure_ascii=False, allow_nan=False) + "\n")
    with (args.output / "llm_quality_by_context.csv").open("w", newline="", encoding="utf-8") as stream:
        writer = csv.writer(stream)
        writer.writerow(("task", "context", "pairs", "metric", "H0", "H1", "delta", "delta_unit"))
        for task, metric in (("pg19", "prefix_last_ppl"), ("qasper", "F1"),
                             ("gov_report", "ROUGE-L"), ("ruler", "native_retrieval")):
            for cap in (512, 1024, 2048, "pooled"):
                ids = [c["fixture_id"] for c in cases if c["dataset"] == task
                       and (cap == "pooled" or c["context_cap"] == cap)
                       and all((c["fixture_id"], m) in by_key for m in MODES)]
                if not ids:
                    continue
                field = "nll" if task == "pg19" else "raw_score"
                means = [sum(by_key[id_, m][field] for id_ in ids) / len(ids) for m in MODES]
                if task == "pg19":
                    h0, h1 = map(math.exp, means)
                    delta, unit = 100 * (h1 / h0 - 1), "%"
                else:
                    h0, h1 = (100 * value for value in means)
                    delta, unit = h1 - h0, "pp"
                writer.writerow((task, cap, len(ids), metric, h0, h1, delta, unit))


if __name__ == "__main__":
    main()
