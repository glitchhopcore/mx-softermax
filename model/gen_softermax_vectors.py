"""
Generate test vectors for the Softermax engine unit tests.

Run from the repo root:   python3 model/gen_softermax_vectors.py [--seed N]

Writes (generated, not committed):
  vectors/sm_exp2q.hex   2^(d/4) for d = -256 .. 0, one UQ1.15 value per line
  vectors/sm_rows.hex    per row: a line with the row length n, then n Q6.2 scores
  vectors/sm_exp.hex     per row: n expected UQ1.7 probabilities
  vectors/sm_counts.vh   `define SM_N_ROWS / SM_N_LINES / SM_N_EXP

  vectors/sm_fin.hex     per row: the expected internal values at fin_done,
                         {m (8 bits), S (24 bits), k (8 bits), Rm (16 bits)}

Rows cover spec section 14's corner cases (one key, all equal, max first,
max last, max growing on every key, extremes), rows whose pass-2 rounding hits
an exact tie (both to an even and to an odd code), and random rows of 1 to 128.
"""

import argparse
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import softermax as sm    # noqa: E402


def corner_rows():
    rows = [[-128], [-1], [0], [127], [5, 5], [40] * 16, [-128] * 128, [127] * 128]
    rows.append(list(range(-128, 0)))                 # max grows on every key
    rows.append(list(range(-128, 128, 2)))            # 128 keys, max grows by 0.5 each time
    rows.append(list(range(127, -1, -1)))             # max on the first key
    rows.append([127] + [-128] * 127)                 # one huge, the rest tiny
    rows.append([-128] * 127 + [127])                 # max on the last key
    rows.append([-128, 127] * 64)                     # alternating extremes
    rows.append([-3, -2, -1, 0, 1, 2, 3])             # around zero, every rounding case
    return rows


def tie_rows(per_kind=12):
    """Rows where some output is exactly halfway between two codes, so the
    round-to-even rule decides it. Found by a fixed search, same every run."""
    rng = random.Random(5)
    even, odd = [], []
    while len(even) < per_kind or len(odd) < per_kind:
        row = [rng.randint(-128, 127) for _ in range(rng.choice([1, 2, 3, 4, 8, 16, 32]))]
        m, S = sm.pass1(row)
        k, _, Rm = sm.reciprocal(S)
        sh = 23 + k
        for s in row:
            P = sm.exp2q(s - 4 * m) * Rm
            if P & ((1 << sh) - 1) == 1 << (sh - 1):
                (odd if (P >> sh) & 1 else even).append(row)
                break
    return even[:per_kind] + odd[:per_kind]


def random_rows(rng, n_rows):
    rows = []
    for _ in range(n_rows):
        n = rng.choice([1, 2, 16, 64, 128, rng.randint(1, 128)])
        spread = rng.choice([2, 8, 32, 255])
        base = rng.randint(-128, 127)
        rows.append([max(-128, min(127, base + rng.randint(-spread, spread))) for _ in range(n)])
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--rows", type=int, default=200)
    ap.add_argument("--out", default="vectors")
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    rows = corner_rows() + tie_rows() + random_rows(random.Random(args.seed), args.rows)

    with open(os.path.join(args.out, "sm_exp2q.hex"), "w") as f:
        f.writelines(f"{sm.exp2q(d):04x}\n" for d in range(-256, 1))

    n_lines = n_exp = 0
    with open(os.path.join(args.out, "sm_rows.hex"), "w") as fr, \
         open(os.path.join(args.out, "sm_exp.hex"), "w") as fe, \
         open(os.path.join(args.out, "sm_fin.hex"), "w") as ff:
        for row in rows:
            res = sm.softermax_row(row)
            fr.write(f"{len(row):02x}\n")
            fr.writelines(f"{s & 0xFF:02x}\n" for s in row)
            fe.writelines(f"{p:02x}\n" for p in res["probs"])
            ff.write(f"{res['m'] & 0xFF:02x}{res['S']:06x}{res['k'] & 0xFF:02x}{res['Rm']:04x}\n")
            n_lines += 1 + len(row)
            n_exp += len(row)

    with open(os.path.join(args.out, "sm_counts.vh"), "w") as f:
        f.write(f"`define SM_N_ROWS {len(rows)}\n`define SM_N_LINES {n_lines}\n`define SM_N_EXP {n_exp}\n")
    print(f"seed {args.seed}: {len(rows)} rows, {n_exp} probabilities -> {args.out}/")


if __name__ == "__main__":
    main()
