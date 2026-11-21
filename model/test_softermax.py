"""
Checks for model/softermax.py.  Run:  python3 model/test_softermax.py
"""

import random
import sys

sys.path.insert(0, __file__.rsplit("/", 1)[0])
import softermax as sm  # noqa: E402

RNG = random.Random(2026)


def test_exp2q_every_input():
    """All 257 inputs: within 1 UQ1.15 step of the true 2^(d/4), never above it."""
    for d in range(-256, 1):
        got = sm.exp2q(d)
        true = 32768 * 2.0 ** (d / 4)
        assert got <= true + 0.5 and true - got < 1.0 + 1e-9, (d, got, true)
    assert sm.exp2q(0) == 32768 and sm.exp2q(-4) == 16384 and sm.exp2q(-2) == 23170


def test_reciprocal_every_mantissa():
    """All 32,768 values of M: Rm = floor(2^30 / M), so 0 <= 1/M - Rm < 1 step."""
    for M in range(32768, 65536):
        S = M                       # p = 15, k = 0
        k, M2, Rm = sm.reciprocal(S)
        assert (k, M2) == (0, M)
        assert Rm * M <= (1 << 30) < (Rm + 1) * M
        assert 16384 <= Rm <= 32768


def test_pass1_matches_direct_sum():
    """The one-pass running sum matches the sum computed with the final max, within
    one UQ1.15 step per key (each rescale shift truncates)."""
    for _ in range(2000):
        n = RNG.randint(1, 128)
        scores = [RNG.randint(-128, 127) for _ in range(n)]
        m, S = sm.pass1(scores)
        assert m == max(sm.ceil_div4(s) for s in scores)
        direct = sum(sm.exp2q(s - 4 * m) for s in scores)
        assert abs(direct - S) <= n, (direct, S)


def test_one_key_row_is_exactly_one():
    for s in range(-128, 128):
        assert sm.softermax_row([s])["probs"] == [128]


def test_uniform_row():
    for n in (1, 2, 4, 16, 64, 128):
        probs = sm.softermax_row([40] * n)["probs"]
        assert len(set(probs)) == 1 and abs(probs[0] - 128 / n) <= 0.5, (n, probs[0])


def test_nan_row_is_zero():
    assert sm.softermax_row([10, 20, 30], nan=True)["probs"] == [0, 0, 0]


def test_accuracy_target():
    """Spec section 14: hardware error at most 1 output step against an ideal
    base-2 softmax of the same scores. Prints the measured max and mean."""
    worst = 0.0
    total = count = 0
    cases = []
    for _ in range(3000):
        n = RNG.choice([1, 2, 16, 64, 128, RNG.randint(1, 128)])
        spread = RNG.choice([4, 16, 64, 255])
        base = RNG.randint(-128, 127)
        scores = [max(-128, min(127, base + RNG.randint(-spread, spread))) for _ in range(n)]
        cases.append(scores)
    cases.append(list(range(-128, 0)))                 # strictly increasing: max changes every key
    cases.append(list(range(127, -1, -1)))             # max on the first key
    cases.append([-128] * 127 + [127])                 # max on the last key
    for scores in cases:
        got = sm.softermax_row(scores)["probs"]
        ref = sm.float_softmax2(scores)
        for g, r in zip(got, ref):
            err = abs(g - r)
            worst = max(worst, err)
            total += err
            count += 1
    print(f"      accuracy: max error {worst:.3f} steps, mean {total / count:.3f} steps "
          f"over {len(cases)} rows")
    assert worst <= 1.0, worst


if __name__ == "__main__":
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    for t in tests:
        t()
        print(f"PASS  {t.__name__}")
    print(f"\nAll {len(tests)} Softermax model tests passed.")
