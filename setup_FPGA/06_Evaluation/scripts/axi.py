"""ShapeGEMM V2.1 wire format. DMA ownership is supplied by the board driver."""
import struct

COMMAND, STATUS, JOB, MODEL, STATUS_JOB, CYCLES, VERSION, COEFF_CTRL, COEFF_STATUS = range(0, 36, 4)
CONFIG, START, AV_START, ABORT, RESET, CLEAR = (1 << i for i in range(6))


def coefficient_word(lam, delta):
    lam = struct.unpack("<f", struct.pack("<f", lam))[0]
    delta = struct.unpack("<f", struct.pack("<f", delta))[0]
    return (min(32767, max(0, round(lam * 16384))) << 24) | (
        min(8388607, max(-8388608, round(delta * 4096))) & 0xffffff
    )


def coefficient_frame(words):
    if len(words) != 1008 or any(not 0 <= word < 1 << 39 for word in words):
        raise ValueError("coefficient RAM requires exactly 1008 valid 39-bit words")
    return struct.pack("<1008Q", *words)


def descriptor(tag, tokens, layer, head, profile):
    if not (0 <= tag < 65536 and tokens in (512, 1024, 2048) and
            0 <= layer < 24 and 0 <= head < 14 and 0 <= profile < 3):
        raise ValueError("invalid descriptor")
    return tag | tokens << 16 | (head // 7) << 28, layer << 16 | head << 21 | profile << 25


def representative(key, block, scale, codes):
    if not (0 <= block < 64 and 1 <= scale < 1 << 20 and len(codes) == 64):
        raise ValueError("invalid representative")
    header = (int(key) << 3) | (block << 4) | (scale << 12)
    payload = struct.pack("<64b", *codes)
    return b"".join(struct.pack("<Q", header | segment << 10) +
                    payload[segment * 16:segment * 16 + 16] for segment in range(4))


def operands(kind, blocks):
    if kind not in (1, 2, 3):
        raise ValueError("invalid operand kind")
    result = bytearray()
    header = struct.pack("<Q", kind)
    for block in blocks:
        if len(block) != 32 * 64:
            raise ValueError("invalid operand block")
        for half in (0, 32):
            for index in range(32):
                if kind == 2:
                    row = block[half + index::64]
                else:
                    start = index * 64 + half
                    row = block[start:start + 32]
                result += header
                result += struct.pack("<32b", *row)
    return result


def field(header, shift, width):
    return (header >> shift) & ((1 << width) - 1)


def read_qk(data, tag, blocks):
    """Yield (Q block, key block, row, header, lanes). Validate KEEP coverage."""
    offset = 0
    for query in range(blocks):
        header, mask = struct.unpack_from("<QQ", data, offset)
        offset += 16
        mandatory = (1 << (query + 1)) - 1 if query < 3 else 1 | 1 << (query - 1) | 1 << query
        if (header & ((1 << 24) - 1) != tag << 2 | query << 18 or header >> 31 or
                header >> 24 != mask.bit_count() or mask >> (query + 1) or
                mask & mandatory != mandatory):
            raise ValueError("invalid KEEP record")
        yield query, None, None, header, mask
        keys = [key for key in range(query + 1) if mask & (1 << key)]
        for rank, key in enumerate(keys):
            for row in range(32):
                header, *lanes = struct.unpack_from("<Q32i", data, offset)
                offset += 136
                if (header & ((1 << 36) - 1) !=
                        1 | tag << 2 | query << 18 | key << 24 | rank << 30 or
                        field(header, 54, 5) != row or header >> 62 or
                        bool(field(header, 60, 1)) != (row == 31 and rank == len(keys) - 1)):
                    raise ValueError("invalid QK record")
                yield query, key, row, header, lanes
    if offset != len(data):
        raise ValueError("QK frame length mismatch")


def a8_record(qk_header, values):
    if len(values) != 32 or any(not 0 <= v <= 127 for v in values):
        raise ValueError("invalid A8 lanes")
    header = 4 | (field(qk_header, 2, 46) << 3) | (field(qk_header, 54, 5) << 49)
    return struct.pack("<Q32B", header, *values)


def read_av(data, tag, tokens):
    if len(data) != tokens * 2 * 136:
        raise ValueError("AV frame length mismatch")
    for token in range(tokens):
        query, row = divmod(token, 32)
        for half in range(2):
            header, *lanes = struct.unpack_from("<Q32i", data, (token * 2 + half) * 136)
            last = half and (row == 31 or token == tokens - 1)
            if header != (2 | tag << 2 | query << 18 | row << 24 | half << 29 | last << 30):
                raise ValueError("invalid AV record")
            yield token, half, lanes

