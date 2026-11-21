"""
Generate test vectors for the whole core (tb/tb_mxattn_top.v).

Run from the repo root:   python3 model/gen_top_vectors.py [--seed N]

Writes (all generated, not committed to git):
  vectors/top_stim.hex      one line per beat: {load_query[73], row_last[72], scale[71:64], data[63:0]}
  vectors/top_exp_full.hex  one line per output: {nan, sat, len, last, prob[7:0]}, real Softermax
  vectors/top_exp_stub.hex  same, for the test stub engine (prob = the stored score byte)
  vectors/top_counts.vh     `define TOP_N_BEATS / TOP_N_OUT for the testbench

The expected outputs chain the two golden models: mx_dot.py makes the scores,
softermax.py turns them into probabilities. Row-level rules follow spec section 11.
"""

import argparse
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mx_dot as md       # noqa: E402
import softermax as sm    # noqa: E402

LANES = 8


def vector_beats(scales, elems, load_query, rng):
    """8 beats of one 64-element vector, as (load_query, row_last, scale, data)."""
    beats = []
    for b in range(8):
        data = 0
        for i in range(LANES):
            data |= (elems[b * LANES + i] & 0xFF) << (8 * i)
        scale = scales[0] if b == 0 else scales[1] if b == 4 else rng.randint(0, 255)
        beats.append([int(load_query), 0, scale, data])
    return beats


class Builder:
    def __init__(self, rng):
        self.rng = rng
        self.beats = []
        self.out_full = []
        self.out_stub = []
        self.rows = 0

    def rand_vec(self, lo=122, hi=132):
        r = self.rng
        return [r.randint(lo, hi) for _ in range(2)], [r.randint(-128, 127) for _ in range(64)]

    def gauss_vec(self):
        r = self.rng
        sigma = r.choice([0.05, 0.5, 1.0, 3.0])
        return md.quantize_vector([r.gauss(0, sigma) for _ in range(64)])

    def row(self, query, keys, last_beat=7, abort_after=None, flag_len=False):
        """Add one row. keys: list of (scales, elems).
        last_beat: beat of the final key that carries row_last (7 = normal).
        abort_after: send only this many beats of the last key, then no row_last
                     (the next row's query aborts this one)."""
        self.beats += vector_beats(*query, True, self.rng)
        complete = []
        for i, key in enumerate(keys):
            kb = vector_beats(*key, False, self.rng)
            final = i == len(keys) - 1
            if final and abort_after is not None:
                self.beats += kb[:abort_after]
                return                                  # row discarded: no outputs
            if final and last_beat != 7:
                kb = kb[:last_beat + 1]
                kb[-1][1] = 1
                self.beats += kb
                flag_len = True                         # partial key dropped
                break
            if final:
                kb[-1][1] = 1
            self.beats += kb
            complete.append(key)
        results = [md.mx_score(query[0], query[1], k[0], k[1]) for k in complete]
        if len(results) > sm.MAX_KEYS:
            flag_len = True
            results = results[:sm.MAX_KEYS]
        if not results:
            return                                      # no complete key: no outputs
        scores = [r["score"] for r in results]
        nan = any(r["nan"] for r in results)
        sat = any(r["sat"] for r in results)
        probs = sm.softermax_row(scores, nan)["probs"]
        n = len(scores)
        for i in range(n):
            head = (int(nan) << 11) | (int(sat) << 10) | (int(flag_len) << 9) | (int(i == n - 1) << 8)
            self.out_full.append(head | probs[i])
            self.out_stub.append(head | (0 if nan else scores[i] & 0xFF))
        self.rows += 1


def build(rng):
    b = Builder(rng)
    g = b.gauss_vec
    # a clean 128-key row first: the testbench measures its latency
    b.row(g(), [g() for _ in range(128)])
    # rows of 1, 16, 64 keys and random lengths, realistic data
    for n in (1, 16, 64, 2, 37, 100):
        b.row(g(), [g() for _ in range(n)])
    # raw int8 with typical and with extreme scales (rounding, saturation)
    for _ in range(4):
        b.row(b.rand_vec(), [b.rand_vec() for _ in range(16)])
    b.row(b.rand_vec(130, 140), [b.rand_vec(130, 140) for _ in range(8)])     # saturates
    # NaN: one key with a 0xFF scale poisons the whole row
    keys = [g() for _ in range(6)]
    keys[3] = ([127, 255], keys[3][1])
    b.row(g(), keys)
    # more than 128 keys: the extra 3 are dropped, flag_len
    b.row(g(), [g() for _ in range(131)])
    # key beats while idle are dropped
    b.beats += vector_beats(*g(), False, rng)[:5]
    b.row(g(), [g() for _ in range(4)])
    # aborted row: a new query arrives in the middle of a key
    b.row(g(), [g() for _ in range(5)], abort_after=3)
    b.row(g(), [g() for _ in range(10)], flag_len=True)
    # row_last on beat 3 of the last key: that partial key is dropped
    b.row(g(), [g() for _ in range(4)], last_beat=3)
    # row_last with no complete key: no outputs at all
    b.row(g(), [g()], last_beat=1)
    # and the core recovers
    b.row(g(), [g() for _ in range(3)])
    return b


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--out", default="vectors")
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    b = build(random.Random(args.seed))

    with open(os.path.join(args.out, "top_stim.hex"), "w") as f:
        for lq, last, scale, data in b.beats:
            f.write(f"{(lq << 73) | (last << 72) | (scale << 64) | data:019x}\n")
    for name, out in (("top_exp_full.hex", b.out_full), ("top_exp_stub.hex", b.out_stub)):
        with open(os.path.join(args.out, name), "w") as f:
            f.writelines(f"{w:03x}\n" for w in out)
    with open(os.path.join(args.out, "top_counts.vh"), "w") as f:
        f.write(f"`define TOP_N_BEATS {len(b.beats)}\n`define TOP_N_OUT {len(b.out_full)}\n")
    print(f"seed {args.seed}: {len(b.beats)} beats, {b.rows} rows with output, "
          f"{len(b.out_full)} probabilities -> {args.out}/")


if __name__ == "__main__":
    main()
