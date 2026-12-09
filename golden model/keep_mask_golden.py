"""Storage reference for the 64 by 64 KEEP bitmap."""

class KeepMask:
    def __init__(self):
        self.rows = [0] * 64

    def reset(self):
        self.rows = [0] * 64

    def write(self, query: int, key: int, keep: bool):
        if not (0 <= query < 64 and 0 <= key < 64):
            raise ValueError("mask address out of range")
        bit = 1 << key
        self.rows[query] = (self.rows[query] | bit) if keep else (self.rows[query] & ~bit)

    def read(self, query: int, key: int) -> bool:
        if not (0 <= query < 64 and 0 <= key < 64):
            raise ValueError("mask address out of range")
        return bool((self.rows[query] >> key) & 1)
