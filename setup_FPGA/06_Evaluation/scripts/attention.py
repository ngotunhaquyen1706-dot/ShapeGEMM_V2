"""Offline bring-up arithmetic. Frozen replay parity must be verified separately."""
import math
from collections.abc import Sequence
from struct import pack, unpack


def f32(value):
    return unpack("<f", pack("<f", value))[0]


def p5_score(dot, q_scale, k_scale):
    if abs(dot) > 64 * 127**2 or not all(1 <= s < 2**20 for s in (q_scale, k_scale)):
        raise ValueError("P5 input outside contract")
    value = dot * q_scale * k_scale
    divisor = 1 << 23
    quotient, remainder = divmod(abs(value), divisor)
    if 2 * remainder > divisor or (2 * remainder == divisor and quotient % 2):
        quotient += 1
    signed = -quotient if value < 0 else quotient
    return min(8388607, max(-8388608, signed))


def threshold(mandatory, lam, delta):
    a, b, c = mandatory
    total = a + b + c
    return 16384 * total + lam * (3 * max(a, b, c) - total) - 49152 * delta


def f3_row(query_token: int, keys: Sequence[int], qk: Sequence[int], q_scale, k_scales):
    if len(keys) != len(qk) or len(set(keys)) != len(keys):
        raise ValueError("invalid retained row")
    valid = []
    for i, (key, dot) in enumerate(zip(keys, qk)):
        if key < 0 or key // 32 >= len(k_scales):
            raise ValueError("key outside context")
        if key <= query_token:
            logit = f32(f32(f32(dot * q_scale) * k_scales[key // 32]) * 0.125)
            if not math.isfinite(logit):
                raise ValueError("nonfinite valid logit")
            valid.append((i, logit))
    codes = [0] * len(keys)
    if not valid:
        return codes, f32(1e-8)
    row_max = max(logit for _, logit in valid)
    for i, logit in valid:
        codes[i] = round(f32(127 * f32(math.exp(f32(logit - row_max)))))
    return codes, f32(1 / sum(codes))


def output_row(av, sa, sv):
    if len(av) != 64 or len(sv) != 64:
        raise ValueError("expected 64 output channels")
    return [f32(f32(f32(dot) * sa) * scale) for dot, scale in zip(av, sv)]

