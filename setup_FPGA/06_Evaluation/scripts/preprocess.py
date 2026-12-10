"""Readable host reference for prefill preprocessing and operand preparation."""
import math

from attention import f32


def center(rows):
    means = [f32(sum(channel) / len(rows)) for channel in zip(*rows)]
    return [[f32(value - mean) for value, mean in zip(row, means)] for row in rows]


def quantize(values, scale):
    return [min(127, max(-127, round(f32(value / scale)))) for value in values]


def representatives(rows):
    result = []
    for start in range(0, len(rows), 32):
        pooled = [f32(sum(channel) / 32) for channel in zip(*rows[start:start + 32])]
        scale = f32(max(max(map(abs, pooled)), f32(1e-12)) / 127)
        packed_scale = min(1048575, max(1, round(f32(scale * 65536))))
        result.append((packed_scale, quantize(pooled, scale)))
    return result


def quantize_tensor(rows):
    peak = max(max(map(abs, row)) for row in rows)
    scale = f32(peak / 127) if peak else 1.0
    return scale, [quantize(row, scale) for row in rows]


def prepare(q, k, v, balance):
    n = len(q)
    if n not in (512, 1024, 2048) or len(k) != n or len(v) != n or len(balance) != 64:
        raise ValueError("unsupported head geometry")
    q, k, v = ([[f32(x) for x in row] for row in tensor] for tensor in (q, k, v))
    for tensor in (q, k, v):
        if any(len(row) != 64 or not all(map(math.isfinite, row)) for row in tensor):
            raise ValueError("invalid head data")
    d = [f32(x) for x in balance]
    if any(not math.isfinite(x) or x <= 0 for x in d):
        raise ValueError("invalid balancing factors")

    qr = representatives(q)
    kr = representatives(center(k))
    sq, q8 = quantize_tensor([[f32(x * factor) for x, factor in zip(row, d)] for row in q])
    kc = center([[f32(x / factor) for x, factor in zip(row, d)] for row in k])
    sk, k_blocks = zip(*(quantize_tensor(kc[i:i + 32]) for i in range(0, n, 32)))
    v_columns = list(zip(*v))
    sv = [f32(max(f32(1e-8), f32(max(map(abs, col)) / 127))) for col in v_columns]
    v8 = [list(row) for row in zip(*(quantize(col, scale) for col, scale in zip(v_columns, sv)))]
    return qr, kr, sq, sk, sv, q8, k_blocks, v8

