"""Small deterministic checks for each Phase 1 Python reference model."""

from representative_buffer_golden import Representative, RepresentativeBufferGolden
from dot_product_golden import dot_product
from score_reconstruction_golden import reconstruct_score
from d4_golden import classify
from coefficient_ram_golden import WORDS, address, decode, dma_payload
from threshold_golden import threshold_num, keep
from keep_mask_golden import KeepMask
from predictor_controller_golden import predict
from predictor_top_golden import run


def main():
    codes = tuple(range(-32, 32))
    rep = Representative(codes, 65536)
    buf = RepresentativeBufferGolden()
    buf.write(False, 4, rep); buf.write(True, 4, rep)
    assert buf.read(4) == (rep, rep)
    buf.reset(); assert buf.read(4) == (None, None)

    assert dot_product((127,)*64, (-128,)*64) == -1_040_384
    assert reconstruct_score(3, 512, 8192) == 2
    assert reconstruct_score(-3, 512, 8192) == -2
    assert classify(3, 1) == (True, False, True)
    assert classify(3, 2) == (True, True, False)

    assert address(1, 2, 3) == 367
    word = (368 << 24) | ((-133) & 0xFFFFFF)
    assert decode(word) == (368, -133)
    t = threshold_num([2, 1, 3], 8192, 2048)
    assert t == -100_540_416
    assert not keep(-2048, t, True, False)
    assert keep(-2048, t, True, True)

    mask = KeepMask(); mask.write(63, 62, True); mask.write(63, 62, False)
    assert not mask.read(63, 62)
    scores = [[100] * (i+1) for i in range(4)]
    scores[3][1] = 99
    decisions = predict(scores, 0, 0)
    assert decisions[3][0] and not decisions[3][1] and decisions[3][2] and decisions[3][3]

    q = [Representative((127,)*64, 65536) for _ in range(4)]
    k = [Representative((0,)*64 if i == 1 else (127,)*64, 65536) for i in range(4)]
    result = run(q, k, 1, -500)
    assert result[3][0] and not result[3][1] and result[3][2] and result[3][3]
    # DMA beat format and profile boundaries.
    assert [address(i, 0, 0) for i in range(3)] == [0, 336, 672]
    assert address(2, 23, 13) == WORDS - 1
    payload = dma_payload([0] * (WORDS - 1) + [0x7fffffffff])
    assert len(payload) == 8064 and payload[-8:] == bytes.fromhex("ffffffff7f000000")
    for invalid_words in ([0] * (WORDS - 1), [0] * WORDS + [0], [1 << 39] * WORDS):
        try:
            dma_payload(invalid_words)
        except ValueError:
            pass
        else:
            raise AssertionError("malformed coefficient table accepted")

    print("PASS: Python golden models and coefficient DMA layout")


if __name__ == "__main__":
    main()

