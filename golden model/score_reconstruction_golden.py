"""Bit-accurate S24 score reconstruction reference."""

def round_even_div_pow2(value: int, shift: int) -> int:
    sign = -1 if value < 0 else 1
    magnitude = abs(value)
    quotient, remainder = divmod(magnitude, 1 << shift)
    halfway = 1 << (shift - 1)
    if remainder > halfway or (remainder == halfway and (quotient & 1)):
        quotient += 1
    return sign * quotient


def reconstruct_score(dot: int, scale_q: int, scale_k: int) -> int:
    if not -(1 << 31) <= dot < (1 << 31):
        raise ValueError("dot must be signed INT32")
    if not 0 <= scale_q < (1 << 20) or not 0 <= scale_k < (1 << 20):
        raise ValueError("scales must be unsigned U20")
    value = round_even_div_pow2(dot * scale_q * scale_k, 23)
    return min((1 << 23) - 1, max(-(1 << 23), value))
