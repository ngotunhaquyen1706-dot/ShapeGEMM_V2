"""Integrate gross board/rail energy over recorded, synchronized prefill intervals."""
import argparse
import bisect
import csv
import math
from pathlib import Path


def read(path):
    with path.open(newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def integrate(timestamps, watts, start, end, max_gap):
    if not timestamps[0] <= start < end <= timestamps[-1]:
        raise ValueError("samples do not bracket the full prefill interval")
    left = bisect.bisect_right(timestamps, start) - 1
    right = bisect.bisect_left(timestamps, end)
    energy = 0
    for i in range(left, right):
        t0, t1 = timestamps[i:i + 2]
        if t1 - t0 > max_gap:
            raise ValueError("meter sample gap exceeds the configured limit")
        a, b = max(t0, start), min(t1, end)
        p0, p1 = watts[i:i + 2]
        slope = (p1 - p0) / (t1 - t0)
        energy += (2 * p0 + slope * (a + b - 2 * t0)) * (b - a) / 2e9
    return energy


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("samples", type=Path)
    parser.add_argument("intervals", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--max-gap-ns", type=int, required=True)
    args = parser.parse_args()
    samples = read(args.samples)
    intervals = read(args.intervals)
    if len(samples) < 2 or not intervals or args.max_gap_ns <= 0:
        raise ValueError("samples, intervals and positive max gap are required")
    scopes = {(r["scope"], r["clock_id"]) for r in samples + intervals}
    if len(scopes) != 1 or any(not part.strip() for part in next(iter(scopes))):
        raise ValueError("different or missing scope/clock ID across H0/H1")
    times = [int(r["timestamp_ns"]) for r in samples]
    watts = [float(r["power_W"]) for r in samples]
    if any(a >= b for a, b in zip(times, times[1:])) or any(not math.isfinite(p) or p < 0 for p in watts):
        raise ValueError("invalid chronological power samples")
    fields = list(intervals[0]) + ["power_W", "energy_J", "energy_J_per_token", "power_status"]
    with args.output.open("x", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        for interval in intervals:
            try:
                start, end = int(interval["prefill_start_ns"]), int(interval["prefill_end_ns"])
                tokens = int(interval["actual_n"])
                if tokens not in (512, 1024, 2048):
                    raise ValueError("invalid actual token count")
                energy = integrate(times, watts, start, end, args.max_gap_ns)
                values = dict(power_W=energy * 1e9 / (end - start), energy_J=energy,
                              energy_J_per_token=energy / tokens, power_status="measured")
            except ValueError as error:
                values = dict(power_W="NA", energy_J="NA", energy_J_per_token="NA", power_status=str(error))
            writer.writerow({**interval, **values})


if __name__ == "__main__":
    main()
