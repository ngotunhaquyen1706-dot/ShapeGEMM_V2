"""Generate synthetic integration vectors with the existing Python golden models."""

import argparse
from pathlib import Path
from random import Random
import sys

SIM = Path(__file__).resolve().parent
sys.path.insert(0, str(SIM.parent / "model"))
from coefficient_ram_golden import address, decode

from dot_product_golden import dot_product
from predictor_top_golden import run
from representative_buffer_golden import Representative, pack_codes
from score_reconstruction_golden import reconstruct_score
from threshold_golden import threshold_num


def input_reps(count, job):
    rng = Random(423 if job == 1 else 419 + job)
    if job == 0:
        query = [Representative((3,) * 64, 16384 + q) for q in range(count)]
        key = [Representative((7,) * 64, 65536 * (1 + k)) for k in range(count)]
    elif job in (2, 3):
        query = key = [Representative((0,) * 64, 65536)] * count
    else:
        query, key = ([Representative(tuple(rng.randint(-127, 127) for _ in range(64)),
                                     rng.randrange(1, 1 << 20))
                       for _ in range(count)] for _ in range(2))
    return query, key


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, default=SIM / "predictor_vectors.dat")
    parser.add_argument("--extended", action="store_true")
    args = parser.parse_args()
    table = [int(line, 16) for line in (SIM / "coefficients_test.mem").read_text().splitlines()]
    jobs = [(225, 0, 0, 0), (2048, 1, 2, 3), (97, 2, 23, 13),
            (129, 0, 0, 0), (33, 1, 0, 1), (1, 0, 1, 1), (65, 2, 1, 0),
            (129, 2, 1, 0), (129, 2, 1, 1)]
    reuse_job = len(jobs) - 1
    if args.extended:
        jobs += [(512, 1, 2, 3), (1024, 1, 2, 3)]
    previous_key = None
    with args.output.open("w", encoding="ascii") as out:
        print(len(jobs), file=out)
        for job, (tokens, profile, layer, head) in enumerate(jobs):
            count = (tokens + 31) // 32
            lam, delta = decode(table[address(profile, layer, head)])
            query, key = input_reps(count, job)
            # The last two jobs represent heads in the same KV group.
            reuse_key = job == reuse_job
            if reuse_key:
                key = previous_key
            print(tokens, profile, layer, head, int(reuse_key), file=out)
            for rep in (query if reuse_key else query + key):
                print(f"{pack_codes(rep.codes):0128x} {rep.scale:05x}", file=out)
            previous_key = key
            rows = run(query, key, lam, delta)
            if job == 1:
                for q in (5, 7, 63):
                    assert any(not rows[q][k] for k in range(1, q - 1))
                    assert any(rows[q][k] for k in range(1, q - 1))
            if job == 2:
                assert sum(rows[-1]) == count
            if job == 3:
                assert sum(rows[-1]) == 3
            for q in range(count):
                row = sum(bit << k for k, bit in enumerate(rows[q]))
                print(f"{row:016x}", sum(rows[q]), file=out)
                if q < 3:
                    continue
                dots = [dot_product(query[q].codes, key[k].codes) for k in range(q + 1)]
                scores = [reconstruct_score(d, query[q].scale, key[k].scale)
                          for k, d in enumerate(dots)]
                mandatory = [0, q - 1, q]
                threshold = threshold_num([scores[k] for k in mandatory], lam, delta)
                print(threshold, file=out)
                for k in mandatory + list(range(1, q - 1)):
                    print(k, dots[k], scores[k], file=out)


if __name__ == "__main__":
    main()
