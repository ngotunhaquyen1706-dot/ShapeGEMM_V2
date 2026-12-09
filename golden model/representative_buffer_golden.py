"""Golden model for representative_buffer storage semantics."""

from dataclasses import dataclass


@dataclass(frozen=True)
class Representative:
    codes: tuple[int, ...]
    scale: int

    def __post_init__(self):
        if len(self.codes) != 64:
            raise ValueError("representative must contain 64 INT8 lanes")
        if any(code < -128 or code > 127 for code in self.codes):
            raise ValueError("code outside signed INT8 range")
        if not 0 <= self.scale < (1 << 20):
            raise ValueError("scale outside unsigned U20 range")


class RepresentativeBufferGolden:
    def __init__(self, groups: int = 64):
        if groups < 1:
            raise ValueError("groups must be positive")
        self.query = [None] * groups
        self.key = [None] * groups

    def reset(self):
        self.query = [None] * len(self.query)
        self.key = [None] * len(self.key)

    def write(self, is_key: bool, address: int, rep: Representative):
        if not 0 <= address < len(self.query):
            return
        (self.key if is_key else self.query)[address] = rep

    def read(self, address: int):
        if not 0 <= address < len(self.query):
            return None, None
        return self.query[address], self.key[address]


def pack_codes(codes: tuple[int, ...]) -> int:
    """Pack lane 0 into least-significant byte, preserving two's complement."""
    if len(codes) != 64 or any(x < -128 or x > 127 for x in codes):
        raise ValueError("expected 64 signed INT8 codes")
    return sum((x & 0xFF) << (8 * lane) for lane, x in enumerate(codes))
