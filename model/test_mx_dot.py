"""
Sanity tests for model/mx_dot.py.  Run:  python3 model/test_mx_dot.py

Checks the fixed-point model against an exact Fraction reference that is
computed straight from the dequantized values (so it also checks the 267 constant).
"""

import random
import sys
from fractions import Fraction

sys.path.insert(0, __file__.rsplit("/", 1)[0])
import mx_dot as m  # noqa: E402

RNG = random.Random(2026)


def rand_elems():
    return [RNG.randint(-128, 127) for _ in range(m.HEAD_DIM)]


def test_hand_example():
    # q = k = all 1.0 (element 64, scale 127): q.k = 64, /8 = 8.0 -> Q6.2 code 32
    r = m.mx_score([127, 127], [64] * 64, [127, 127], [64] * 64)
    assert (r["score"], r["sat"], r["nan"]) == (32, False, False), r
    # one block negative: 32 - 32 -> 0
    r = m.mx_score([127, 127], [64] * 64, [127, 127], [64] * 32 + [-64] * 32)
    assert r["score"] == 0, r


def test_exact_rne_when_no_right_shift():
    """Both blocks shift left (E_b >= 251): hardware must equal exact RNE."""
    checked = 0
    for _ in range(20000):
        qs = [RNG.randint(125, 132) for _ in range(2)]
        ks = [RNG.randint(125, 132) for _ in range(2)]
        if min(qs[0] + ks[0], qs[1] + ks[1]) < m.SHIFT_OFFSET:
            continue
        q, k = rand_elems(), rand_elems()
        exact = m.exact_score_lsb(qs, q, ks, k)
        want = m.rne_fraction(exact)
        r = m.mx_score(qs, q, ks, k)
        if m.SCORE_MIN <= want <= m.SCORE_MAX:
            assert r["score"] == want and not r["sat"], (qs, ks, r, exact)
        else:
            assert r["sat"] and r["score"] == (m.SCORE_MAX if want > 0 else m.SCORE_MIN)
        checked += 1
    assert checked > 5000


def test_error_bound_any_scale():
    """Any scales: unsaturated score is within 0.5 LSB (+2^-15 from floor shifts)."""
    bound = Fraction(1, 2) + Fraction(1, 1 << 15)
    for _ in range(20000):
        qs = [RNG.randint(0, 254) for _ in range(2)]
        ks = [RNG.randint(0, 254) for _ in range(2)]
        q, k = rand_elems(), rand_elems()
        r = m.mx_score(qs, q, ks, k)
        if not r["sat"]:
            exact = m.exact_score_lsb(qs, q, ks, k)
            assert abs(r["score"] - exact) <= bound, (qs, ks, r, float(exact))


def test_ties_round_to_even():
    """E_b = 264 -> score = P/8 LSB. P = 4 + 8j gives exact .5 ties."""
    for k0 in range(-124, 125, 8):          # k0 = -124, ..., -4, 4, ..., 124
        q = [1] + [0] * 63
        k = [k0] + [0] * 63
        r = m.mx_score([132, 132], q, [132, 132], k)
        exact = Fraction(k0, 8)
        assert exact.denominator == 2                      # really a tie
        assert r["score"] == m.rne_fraction(exact) and r["score"] % 2 == 0, (k0, r)


def test_sticky_breaks_tie():
    """Block 0 is an exact tie; a tiny block 1 (fully shifted out) must tip it."""
    for k0 in range(-124, 125, 8):
        for p1 in (1, -1):
            q = [1] + [0] * 31 + [1] + [0] * 31
            k = [k0] + [0] * 31 + [p1] + [0] * 31
            qs, ks = [132, 127], [132, 100]
            r = m.mx_score(qs, q, ks, k)
            exact = m.exact_score_lsb(qs, q, ks, k)
            assert r["score"] == m.rne_fraction(exact), (k0, p1, r, exact)


def test_nan():
    q, k = rand_elems(), rand_elems()
    for qs, ks in [([255, 127], [127, 127]), ([127, 127], [127, 255])]:
        r = m.mx_score(qs, q, ks, k)
        assert r["nan"] and r["score"] == 0 and not r["sat"]


def test_extremes_fit_21_bits():
    for v in (127, -128):
        p = m.block_partial([v] * 32, [v] * 32)
        assert p == 32 * v * v
    m.block_partial([-128] * 32, [127] * 32)


def test_quantizer_roundtrip():
    for _ in range(2000):
        x = [RNG.gauss(0, RNG.choice([1e-3, 1, 50])) for _ in range(m.HEAD_DIM)]
        s, e = m.quantize_vector(x)
        y = m.dequantize(s, e)
        for b in range(2):
            unit = 2.0 ** (s[b] - m.E8M0_BIAS - m.INT8_FRAC_BITS)
            for i in range(b * 32, (b + 1) * 32):
                if abs(e[i]) < 127:
                    assert abs(x[i] - y[i]) <= unit / 2 + 1e-12


if __name__ == "__main__":
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    for t in tests:
        t()
        print(f"PASS  {t.__name__}")
    print(f"\nAll {len(tests)} model tests passed.")
