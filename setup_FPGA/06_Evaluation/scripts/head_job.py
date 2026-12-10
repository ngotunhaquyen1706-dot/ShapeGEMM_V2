"""Functional bring-up path for one head using a physical transport adapter."""
import axi
import transport
from attention import f3_row, output_row
from preprocess import prepare


def flatten(rows):
    return [lane for row in rows for lane in row]


def operand_rows(codes):
    return [flatten(codes[i:i + 32]) for i in range(0, len(codes), 32)]


def f3_frame(qk_records, sq, sk, sa):
    frame = bytearray()
    tiles = []
    for query, key, row, header, data in qk_records:
        if key is None:
            continue
        tiles.append((key, row, header, data))
        if not axi.field(header, 60, 1):
            continue
        quantized = [None] * len(tiles)
        for local_row in range(32):
            token = query * 32 + local_row
            keys, dots = [], []
            for key, _, _, data in tiles[local_row::32]:
                keys.extend(range(key * 32, (key + 1) * 32))
                dots.extend(data)
            codes, sa[token] = f3_row(token, keys, dots, sq, sk)
            for index in range(len(keys) // 32):
                quantized[index * 32 + local_row] = codes[index * 32:(index + 1) * 32]
        for (_, _, header, _), codes in zip(tiles, quantized):
            frame += axi.a8_record(header, codes)
        tiles.clear()
    if tiles or any(scale is None for scale in sa):
        raise ValueError("incomplete query rows")
    return frame


def run_head(io, tag, layer, head, profile_slot, q, k, v, balance, timeout):
    """The caller provisions a verified committed coefficient table."""
    qr, kr, sq, sk, sv, q8, k_blocks, v8 = prepare(q, k, v, balance)
    reps = bytearray()
    for is_key, representatives in ((False, qr), (True, kr)):
        for index, (scale, lanes) in enumerate(representatives):
            reps += axi.representative(is_key, index, scale, lanes)
    q_blocks = operand_rows(q8)
    preload = [
        reps,
        axi.operands(1, q_blocks[:4]),
        axi.operands(2, map(flatten, k_blocks)),
        axi.operands(3, operand_rows(v8)),
    ]
    sa = [None] * len(q)
    av = transport.execute(
        io, tag, len(q), layer, head, profile_slot, preload, axi.operands(1, q_blocks[4:]),
        lambda qk: f3_frame(qk, sq, sk, sa), timeout,
    )
    output = []
    for token in range(len(q)):
        channels = av[token * 2][2] + av[token * 2 + 1][2]
        output.append(output_row(channels, sa[token], sv))
    return output

