"""
Bit-accurate golden model of the Softermax engine (spec section 10, v1.0).

Input: a row of Q6.2 score codes (ints, -128..127), as mx_dot.py produces them.
Output: one UQ1.7 probability code per score (ints, 0..128; 128 = 1.0).

Every step mirrors the hardware in order and width, so the RTL must match it
bit for bit. Integers only; floats appear only in the reference function.
"""

# ---- constants from the spec -------------------------------------------------
EXP2_LUT = (32768, 38968, 46341, 55109)   # 2^(r/4) for r = 0..3, UQ1.15
ONE_Q15 = 1 << 15                        # 1.0 in UQ1.15
S_BITS = 23                              # running sum S, UQ8.15
OUT_ONE = 128                            # 1.0 in UQ1.7
MAX_KEYS = 128


def exp2q(d):
    """2^(d/4) in UQ1.15 for d <= 0 (d in units of 0.25). Truncated; 0 below 2^-16."""
    assert -256 <= d <= 0, d
    q = d >> 2                 # floor(d / 4), Python >> on ints is a floor shift
    r = d & 3
    if -q >= 16:
        return 0
    return EXP2_LUT[r] >> (-q)


def ceil_div4(s):
    """c = ceil(s / 4) = (s + 3) >>> 2, the score rounded up to a whole number."""
    return (s + 3) >> 2


def pass1(scores):
    """Running integer max m and running sum S (UQ8.15), one score at a time."""
    m = S = None
    for s in scores:
        c = ceil_div4(s)
        if m is None:
            m, S = c, exp2q(s - 4 * c)
        else:
            m_new = max(m, c)
            S = (S >> (m_new - m)) + exp2q(s - 4 * m_new)
            m = m_new
        assert 0 < S < (1 << S_BITS), S
    return m, S


def reciprocal(S):
    """Finalize: leading-one detect, normalize to M (UQ1.15), Rm = floor(2^30 / M).

    Returns (k, M, Rm) with S ~= M * 2^k (M in [1, 2)) and Rm ~= 1/M in UQ1.15.
    """
    p = S.bit_length() - 1          # position of the leading one
    assert 14 <= p <= 22, p
    k = p - 15
    M = S >> k if k >= 0 else S << -k
    assert ONE_Q15 <= M < 2 * ONE_Q15
    Rm = (1 << 30) // M             # 16-step restoring divider in hardware
    return k, M, Rm


def rne_shift(x, sh):
    """Round x / 2^sh to the nearest integer, ties to even (x >= 0, sh >= 1)."""
    y = x >> sh
    g = (x >> (sh - 1)) & 1
    r = (x & ((1 << (sh - 1)) - 1)) != 0
    return y + (1 if g and (r or (y & 1)) else 0)


def pass2(scores, m, k, Rm):
    """One UQ1.7 probability per stored score."""
    out = []
    for s in scores:
        e = exp2q(s - 4 * m)
        P = e * Rm                   # UQ2.30, at most 2^30
        out.append(min(rne_shift(P, 23 + k), OUT_ONE))
    return out


def softermax_row(scores, nan=False):
    """Full engine for one row of 1..128 scores. A NaN row outputs all zeros."""
    assert 1 <= len(scores) <= MAX_KEYS
    m, S = pass1(scores)
    k, _, Rm = reciprocal(S)
    probs = pass2(scores, m, k, Rm)
    if nan:
        probs = [0] * len(scores)
    return dict(probs=probs, m=m, S=S, k=k, Rm=Rm)


# ---- reference (for checking accuracy, not hardware) -------------------------
def float_softmax2(scores):
    """Ideal base-2 softmax of the same Q6.2 scores, in output steps (x 128)."""
    w = [2.0 ** (s / 4) for s in scores]
    tot = sum(w)
    return [OUT_ONE * x / tot for x in w]
