"""Independent predictor, matrix-product and host F3 reference."""
import argparse
from pathlib import Path
import sys

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "model"))
from coefficient_ram_golden import address, decode
from predictor_top_golden import run as predict
from representative_buffer_golden import Representative, pack_codes


def pack(values, width):
    mask = (1 << width) - 1
    return "".join(f"{int(x) & mask:0{width // 4}x}" for x in reversed(values))


def f3(qk, query, keys, tokens):
    # Restore logits with SQ=1/256, SK=1/128, and 1/sqrt(64).
    logits = qk.astype(np.float64) / (256 * 128 * 8)
    query_tokens = query * 32 + np.arange(32)
    key_tokens = (np.asarray(keys)[:, None] * 32 + np.arange(32)).ravel()
    allowed = (key_tokens <= query_tokens[:, None]) & (query_tokens[:, None] < tokens)
    flat = logits.transpose(1, 0, 2).reshape(32, -1)
    masked = np.where(allowed, flat, -np.inf)
    maximum = np.max(masked, axis=1, keepdims=True)
    maximum[~np.isfinite(maximum)] = 0
    a8 = np.rint(127 * np.exp(masked - maximum)).astype(np.int32)
    totals = a8.sum(axis=1)
    scale = np.divide(1.0, totals, out=np.full(32, 1e-8), where=totals != 0)
    assert np.all(a8[~allowed] == 0)
    return a8.reshape(32, len(keys), 32).transpose(1, 0, 2), scale


def batches(counts, capacity):
    """Partition complete upper rows by capacity, then keep lower rows separate."""
    begin = 0
    while begin < len(counts):
        end = begin + 1
        used = counts[begin]
        if begin < 32:
            limit = min(len(counts), 32)
            while end < limit and used + counts[end] <= capacity:
                used += counts[end]
                end += 1
        yield range(begin, end)
        begin = end


def make_job(out, coeff, capacity, job, tokens, profile, mode=0, reuse=False, group=1,
             scenario="normal"):
    blocks = (tokens + 31) // 32
    layer, head, epoch = 0, job % 14, 37
    print(job, tokens, profile, layer, head, epoch, group, int(reuse), mode, file=out)
    if mode in (3, 8, 9):
        return
    rng = np.random.default_rng(job)
    # Epoch/group seed gives identical resident K and V on reuse.
    kv_rng = np.random.default_rng(epoch + group)
    q = rng.integers(-128, 128, (blocks, 32, 64), dtype=np.int32)
    k = kv_rng.integers(-128, 128, q.shape, dtype=np.int32)
    v = kv_rng.integers(-128, 128, q.shape, dtype=np.int32)
    if tokens == 32:
        q.fill(-128)
        k[:, :, :32] = -128
        k[:, :, 32:] = np.where(np.arange(32)[:, None] % 2, 127, -128)
    for mat in q, k, v:
        mat.reshape(-1, 64)[tokens:] = 0
    # Profiles 0 and 2 with equal reps yield mandatory-only and all-KEEP
    # respectively. An alternating K fixture exercises optional holes.
    qr = [Representative((127,) * 64, 65536) for _ in range(blocks)]
    kr = [Representative(((127 if group != 2 or i % 2 == 0 else -127),) * 64,
                         65536) for i in range(blocks)]
    if scenario == "capacity":
        # Q16–Q19 occupy exactly 17+18+19+10 slots. Other rows use D4 only.
        qr = [Representative(tuple(127 if lane == (i - 16 if i >= 16 else 5 if i == 15 else 4) else 0
                                   for lane in range(64)), 65536) for i in range(blocks)]
        selected = {0, 1, 3, 5, 7, 9, 11, 13, 18, 19}
        kr = [Representative(tuple(
            (-127 if key in {0, 15 + lane, 16 + lane} else 127) if lane < 3
            else ((-127 if key in {0, 18, 19} or key not in selected else 127)
                  if lane == 3 else (127 if lane != 5 or key in {2, 4} else -127))
            for lane in range(64)), 65536) for key in range(blocks)]
    if scenario == "split":
        qr = [Representative((127, 0) + (0,) * 62, 65536) for _ in range(blocks)]
        qr[-1] = Representative((0, 127) + (0,) * 62, 65536)
        kr = [Representative((127, -127 if key in {0, blocks - 2, blocks - 1} else 127)
                             + (0,) * 62, 65536) for key in range(blocks)]
    if scenario == "random":
        qr = [Representative(tuple(int(x) for x in row), 65536)
              for row in rng.integers(-127, 128, (blocks, 64))]
        kr = [Representative(tuple(int(x) for x in row), 65536)
              for row in kv_rng.integers(-127, 128, (blocks, 64))]
    for reps in ([qr, kr] if not reuse else [qr]):
        for rep in reps:
            print(f"{pack_codes(rep.codes):0128x} {rep.scale:05x}", file=out)
    for mat in ([q, k, v] if not reuse else [q]):
        for block in mat:
            for half in range(2):
                half_block = block[:, half*32:(half+1)*32]
                for row in half_block.T if mat is k else half_block:
                    print(pack(row, 8), file=out)
    if mode in (1, 5, 6, 11):
        return
    lam, delta = decode(coeff[address(profile, layer, head)])
    mask = predict(qr, kr, lam, delta)
    if group == 2 and blocks >= 5:
        assert any(any(not row[k] and row[k-1] and row[k+1] for k in range(1,i))
                   for i,row in enumerate(mask))
    counts = [sum(row) for row in mask]
    if scenario == "capacity":
        assert counts[15:20] == [5, 17, 18, 19, 10]
        if capacity == 64:
            assert any(sum(counts[row] for row in batch) == 64 and len(batch) > 4
                       for batch in batches(counts, capacity))
    if scenario == "split":
        assert counts[-1] == 64
    layout = {}
    for batch, rows in enumerate(batches(counts, capacity)):
        offset = 0
        for row in rows:
            layout[row] = (batch, offset, int(row == rows.stop - 1))
            offset += counts[row]
    for i, row in enumerate(mask):
        keys = [j for j, keep in enumerate(row) if keep]
        qk = q[i] @ k[keys].transpose(0, 2, 1)
        a8, scale = f3(qk, i, keys, tokens)
        av = (a8 @ v[keys]).sum(axis=0)
        assert np.all(scale[:min(tokens-32*i, 32)] > 0)
        batch, offset, last = layout[i]
        print(f"{sum(1 << j for j in keys):016x} {len(keys)} {batch} {offset} {last}", file=out)
        for n, key in enumerate(keys):
            for r in range(32):
                print(key, pack(qk[n, r], 32), pack(a8[n, r], 8), file=out)
        for row_data in av[:min(tokens-32*i, 32)]:
            for half in range(2):
                print(pack(row_data[half*32:(half+1)*32], 32), file=out)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--large", action="store_true")
    parser.add_argument("--dense", action="store_true")
    parser.add_argument("--directed", action="store_true")
    parser.add_argument("--recovery", action="store_true")
    parser.add_argument("--workspace", type=int, default=64)
    args = parser.parse_args()
    coeff = [int(word, 16) for word in (ROOT / "sim/coefficients_test.mem").read_text().split()]
    jobs = [(32, 2), (33, 0), (64, 2), (65, 0), (127, 2), (128, 2),
            (128, 0, 2, True), (128, 0, 1, True),
            (128, 0, 3, True, 3), (128, 0, 4, True),
            (128, 0, 9, True), (128, 0, 0, True),
            (32, 0, 5), (32, 0, 6), (32, 0, 7), (32, 0, 8),
            (160, 0, 0, False, 2), (160, 0, 0, True, 2), (193, 1, 0, False, 1, "random")]
    if args.large:
        jobs += [(512, 0), (1024, 0), (2048, 0)]
    if args.dense:
        jobs += [(2048, 2)]
    if args.directed:
        jobs = [(640, 0, 0, False, 1, "capacity"), (2048, 0, 0, False, 1, "split")]
    if args.recovery:
        jobs = [(32, 0), (32, 0, 9, True), (32, 0, 4, True),
                (32, 0, 5, True), (32, 0, 6, True), (32, 0, 11, True),
                (32, 0, 10, True), (32, 0, 7, True), (32, 0, 0, True)]
    with args.output.open("w", encoding="ascii") as out:
        print(len(jobs), file=out)
        for j, job in enumerate(jobs, 1):
            make_job(out, coeff, args.workspace, j, *job)


if __name__ == "__main__":
    main()
