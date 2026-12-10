"""Replay predictor metrics on activations captured from the V2.1 CPU graph."""
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace

import numpy as np


def capture(path, n):
    data = np.memmap(path, dtype="<f4", mode="r")
    expected = 24 * n * (14 + 2 + 2 + 14) * 64
    if data.size != expected:
        raise ValueError(f"invalid trace geometry: {path}")
    for layer in data.reshape(24, -1):
        yield [
            part.reshape(n, heads, 64).transpose(1, 0, 2)
            for part, heads in zip(np.split(layer, np.array([14, 16, 18]) * n * 64), (14, 2, 2, 14))
        ]


def reps(rows):
    means = rows.reshape(-1, 32, 64).mean(axis=1, dtype=np.float64).astype(np.float32)
    scale = np.maximum(np.abs(means).max(axis=1), np.float32(1e-12)) / np.float32(127)
    quantized = np.clip(np.rint(means / scale[:, None]), -127, 127).astype(np.int8)
    packed = np.rint(np.clip(scale.astype(np.float64) * 65536, 1, 1048575)).astype(np.int64)
    return [SimpleNamespace(scale=int(s), codes=[int(c) for c in q]) for s, q in zip(packed, quantized)]


def evaluate(native, sparse, n, table, profile, predictor, golden_dir):
    sys.path.insert(0, str(Path(golden_dir).resolve()))
    from predictor_top_golden import run

    if n not in (512, 1024, 2048):
        raise ValueError("unsupported trace length")
    groups = n // 32
    causal = np.tri(n, dtype=bool)
    causal_tiles = np.tri(groups, dtype=bool)
    payload = []
    expected = []
    metrics = []
    for layer, (dense, pruned) in enumerate(zip(capture(native, n), capture(sparse, n))):
        q, k, v, output = pruned
        for head in range(14):
            kv = head // 7
            lam, delta, *_ = table[profile * 336 + layer * 14 + head]
            centered = k[kv] - k[kv].mean(axis=0, dtype=np.float64).astype(np.float32)
            query, key = reps(q[head]), reps(centered)
            mask = np.asarray(run(query, key, lam, delta))[:, :groups]
            payload.append(f"{groups} {lam} {delta}")
            payload.extend(" ".join(map(str, (rep.scale, *rep.codes))) for rep in query + key)
            expected.append(mask)
            logits = (q[head] @ k[kv].T) * np.float32(0.125)
            logits[~causal] = -np.inf
            logits -= logits.max(axis=1, keepdims=True)
            weights = np.exp(logits)
            allowed = np.repeat(np.repeat(mask, 32, axis=0), 32, axis=1)
            lost = np.where(allowed, 0, weights).sum(axis=1) / weights.sum(axis=1)
            same_input_dense = (weights / weights.sum(axis=1, keepdims=True)) @ v[kv]
            token_l2 = np.linalg.norm(output[head] - same_input_dense, axis=1) / np.maximum(
                np.linalg.norm(same_input_dense, axis=1), 1e-12)
            reference = dense[3][head].astype(np.float64)
            error = output[head] - reference
            base_norm = np.linalg.norm(reference)
            metrics.append({
                "layer": layer, "head": head, "causal_blocks": int(causal_tiles.sum()),
                "dropped_blocks": int((causal_tiles & ~mask).sum()),
                "query_tokens": n, "mass_loss_sum": float(lost.sum(dtype=np.float64)),
                "mean_mass_loss": float(lost.mean()), "severe_gt_050_count": int((lost > 0.5).sum()),
                "relative_l2_sum_same_input_dense": float(token_l2.sum(dtype=np.float64)), "p99_mass_loss": float(np.quantile(lost, .99)),
                "relative_l2_vs_native_attention": float(np.linalg.norm(error) / base_norm) if base_norm else None,
            })
    process = subprocess.run(
        [str(Path(predictor).resolve()), "--mask-stdin"],
        input="\n".join(payload) + "\n", capture_output=True, text=True, check=True,
    )
    rows = process.stdout.splitlines()
    if len(rows) != len(expected):
        raise ValueError("C++ predictor did not return every head")
    for item, mask, row in zip(metrics, expected, rows):
        words = list(map(int, row.split()))
        if len(words) != groups or any(not 0 <= word < 2**groups for word in words):
            raise ValueError("malformed C++ KEEP rows")
        observed = np.asarray([[(word >> j) & 1 for j in range(groups)] for word in words], dtype=bool)
        item["agreement_causal_blocks"] = int(((observed == mask) & causal_tiles).sum())
        item["mask_bit_exact"] = bool(np.array_equal(observed, mask))
    return metrics
