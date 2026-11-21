"""
Generate test vectors for the MXINT8 dot-product RTL (tb/tb_mx_dot_unit.v).

Run from the repo root:   python3 model/gen_mx_dot_vectors.py [--seed N]

Writes (all generated, not committed to git):
  vectors/mx_dot_stim.hex   one line per beat: {is_query[72], scale[71:64], data[63:0]}
  vectors/mx_dot_exp.hex    one line per key:  {nan[9], sat[8], score[7:0]}
  vectors/mx_dot_counts.vh  `define MX_N_BEATS / MX_N_KEYS for the testbench
"""

import argparse
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mx_dot as m  # noqa: E402


def beats_for_vector(scales, elems, is_query, rng):
    """Split one 64-element MX vector into 8 beats (spec §6 beat ordering)."""
    beats = []
    for b in range(8):
        data = 0
        for i in range(m.LANES):
            data |= (elems[b * m.LANES + i] & 0xFF) << (8 * i)
        if b == 0:
            scale = scales[0]
        elif b == 4:
            scale = scales[1]
        else:
            scale = rng.randint(0, 255)          # junk: RTL must ignore it
        beats.append((int(is_query) << 72) | (scale << 64) | data)
    return beats


def make_rows(rng):
    """Return a list of (group, query, [keys]); each vector is (scales, elems)."""
    rows = []

    def rand_vec(lo, hi):
        return [rng.randint(lo, hi) for _ in range(2)], [rng.randint(-128, 127) for _ in range(64)]

    def gauss_vec():
        sigma = rng.choice([0.05, 0.5, 1.0, 3.0])
        return m.quantize_vector([rng.gauss(0, sigma) for _ in range(64)])

    # 1. realistic: quantized Gaussian data, including one full 128-key row
    for n_keys in [128] + [16] * 15:
        rows.append(("gauss", gauss_vec(), [gauss_vec() for _ in range(n_keys)]))
    # 2. raw int8 with typical scales (exercises rounding and saturation)
    for _ in range(20):
        rows.append(("typical", rand_vec(122, 132), [rand_vec(122, 132) for _ in range(16)]))
    # 3. raw int8 with any scale (big left/right shifts, overflow, underflow)
    for _ in range(20):
        rows.append(("any_scale", rand_vec(0, 254), [rand_vec(0, 254) for _ in range(16)]))
    # 4. extremes: all +127, all -128, zeros, mixed signs
    ext = [[127] * 64, [-128] * 64, [0] * 64, [127] * 32 + [-128] * 32]
    for qe in ext:
        keys = [([s0, s1], ke) for ke in ext for s0, s1 in [(127, 127), (131, 120), (0, 254), (254, 254)]]
        rows.append(("extreme", ([127, 127], qe), keys))
    # 5. exact .5 ties: score = k0 / 8 LSB with k0 = 4 (mod 8)
    tie_q = ([132, 132], [1] + [0] * 63)
    tie_keys = [([132, 132], [k0] + [0] * 63) for k0 in range(-124, 125, 8)]
    rows.append(("ties", tie_q, tie_keys))
    # 6. NaN scales in the query, and in single keys
    rows.append(("nan", ([255, 127], rand_vec(127, 127)[1]), [rand_vec(127, 127) for _ in range(4)]))
    rows.append(("nan", rand_vec(126, 128), [([127, 255], rand_vec(0, 0)[1]), rand_vec(126, 128),
                                             ([255, 127], rand_vec(0, 0)[1]), rand_vec(126, 128)]))
    # 7. sticky breaks a tie: block 0 is an exact .5 tie, block 1 is a tiny
    #    value shifted out completely (T1 = 0 or -1, sticky = 1)
    st_q = ([132, 127], [1] + [0] * 31 + [1] + [0] * 31)
    st_keys = [([132, 100], [k0] + [0] * 31 + [p1] + [0] * 31)
               for k0 in range(-124, 125, 8) for p1 in (1, -1)]
    rows.append(("sticky", st_q, st_keys))
    # 8. aborted row: 5 beats of a key, then a new query must start cleanly
    rows.append(("abort", None, 5))
    rows.append(("after_abort", rand_vec(122, 132), [rand_vec(122, 132) for _ in range(8)]))
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--out", default="vectors")
    args = ap.parse_args()
    rng = random.Random(args.seed)
    os.makedirs(args.out, exist_ok=True)

    stim, exp = [], []
    stats = {"keys": 0, "sat": 0, "nan": 0}
    for group, query, keys in make_rows(rng):
        if group == "abort":                      # partial key: no score expected
            junk = ([127, 127], [rng.randint(-128, 127) for _ in range(64)])
            stim += beats_for_vector(*junk, False, rng)[:keys]
            continue
        qs, qe = query
        stim += beats_for_vector(qs, qe, True, rng)
        for ks, ke in keys:
            stim += beats_for_vector(ks, ke, False, rng)
            r = m.mx_score(qs, qe, ks, ke)
            exp.append((int(r["nan"]) << 9) | (int(r["sat"]) << 8) | (r["score"] & 0xFF))
            stats["keys"] += 1
            stats["sat"] += r["sat"]
            stats["nan"] += r["nan"]

    with open(os.path.join(args.out, "mx_dot_stim.hex"), "w") as f:
        f.writelines(f"{w:019x}\n" for w in stim)
    with open(os.path.join(args.out, "mx_dot_exp.hex"), "w") as f:
        f.writelines(f"{w:03x}\n" for w in exp)
    with open(os.path.join(args.out, "mx_dot_counts.vh"), "w") as f:
        f.write(f"`define MX_N_BEATS {len(stim)}\n`define MX_N_KEYS {len(exp)}\n")

    print(f"seed {args.seed}: {len(stim)} beats, {stats['keys']} keys "
          f"({stats['sat']} saturated, {stats['nan']} NaN) -> {args.out}/")


if __name__ == "__main__":
    main()
