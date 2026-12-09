"""Coefficient ROM address and field decoding reference."""

def address(profile: int, layer: int, head: int) -> int:
    if not 0 <= profile < 3 or not 0 <= layer < 24 or not 0 <= head < 14:
        raise ValueError("coefficient address out of range")
    return profile * 336 + layer * 14 + head


def decode(word: int):
    word &= (1 << 39) - 1
    lam = (word >> 24) & 0x7FFF
    delta = word & 0xFFFFFF
    if delta & (1 << 23):
        delta -= 1 << 24
    return lam, delta
