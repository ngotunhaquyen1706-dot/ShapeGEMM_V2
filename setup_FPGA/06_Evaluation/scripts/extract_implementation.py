"""Extract routed report observations. Operating clock and bitstream linkage remain external."""
import argparse
import csv
import hashlib
import json
import re
from pathlib import Path

LABELS = dict(LUT="CLB LUTs", FF="CLB Registers", DSP="DSPs", BRAM36_equivalent="Block RAM Tile", URAM="URAM")


def extract(source, output):
    names = ("resource.rpt", "timing.rpt", "route_status.rpt", "drc.rpt", "check_timing.rpt")
    data = {name: (source / name).read_bytes() for name in names}
    report = {name: value.decode("utf-8", "replace") for name, value in data.items()}
    rows = []
    for name, label in LABELS.items():
        row = re.search(rf"^\|\s*{re.escape(label)}\s*\|([^\n]+)", report["resource.rpt"], re.M)
        fields = [x.strip() for x in row[1].split("|")]
        rows.append((name, int(fields[0]), int(fields[3]), float(fields[4])))
    decimal = r"(-?\d+\.\d+)"
    timing = re.search(rf"(?m)^\s*{decimal}\s+{decimal}\s+\d+\s+\d+\s+{decimal}\s+{decimal}\s+\d+\s+\d+",
                       report["timing.rpt"])
    clocks = re.findall(r"(?m)^\s*(\S+)\s+\{[\d.]+ [\d.]+\}\s+([\d.]+)\s+([\d.]+)\s*$", report["timing.rpt"])
    errors = re.search(r"nets with routing errors\.*\s*:\s*(\d+)", report["route_status.rpt"])
    details = dict(zip(("wns_ns", "tns_ns", "whs_ns", "ths_ns"), map(float, timing.groups())))
    details.update(
        routing_error_nets=int(errors[1]),
        report_clocks=[dict(name=name, period_ns=float(period), constrained_mhz=float(mhz)) for name, period, mhz in clocks],
        drc_rule_ids=sorted(set(re.findall(r"\b[A-Z]{2,}[A-Z0-9]*-\d+\b", report["drc.rpt"]))),
        operating_mhz=None, bitstream_sha256=None, timing_signoff="pending",
        report_sha256={name: hashlib.sha256(value).hexdigest() for name, value in data.items()},
    )
    output.mkdir(parents=True, exist_ok=True)
    with (output / "observed_utilization.csv").open("w", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerow(("resource", "used", "available", "percent"))
        writer.writerows(rows)
    (output / "observed_timing.json").write_text(json.dumps(details, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    extract(args.source, args.output)

