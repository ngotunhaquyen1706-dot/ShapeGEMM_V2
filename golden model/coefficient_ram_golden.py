"""Runtime coefficient table layout and MM2S payload reference."""

import struct

WORDS = 3 * 24 * 14


def dma_payload(words):
    """Serialize a complete table in profile/layer/head order, one word per beat."""
    if len(words) != WORDS or any(not 0 <= word < (1 << 39) for word in words):
        raise ValueError("expected 1008 unsigned 39-bit coefficient words")
    return struct.pack(f"<{WORDS}Q", *words)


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
