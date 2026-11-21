"""
Bit-accurate golden model of the MXINT8 dot-product path.

Covers spec sections 7, 8 and 9:
  - MX quantizer (float -> E8M0 scale + 32 INT8 elements), for making test data
  - block dot product  P_b = sum(q_i * k_i)  over 32 elements (exact integer)
  - score converter    align both blocks, add, round-to-nearest-even, saturate to Q6.2

Every step mirrors the RTL exactly, so RTL output must match this bit for bit.
Integers only; floats are used only by the quantizer and the reference functions.
"""

import math
from fractions import Fraction

# ---- constants from the spec -------------------------------------------------
BLOCK = 32                 # elements per MX block
HEAD_DIM = 64              # elements per query/key vector (2 blocks)
LANES = 8                  # elements per beat
E8M0_BIAS = 127
E8M0_NAN = 0xFF            # an E8M0 scale of 0xFF means NaN
INT8_FRAC_BITS = 6         # MXINT8 element value = int8 * 2^-6
SCORE_EXP_OFFSET = 267     # score_LSB = sum P_b * 2^(E_b - 267)   (spec §9, D5)
GUARD_BITS = 16            # extra fraction bits kept before rounding (D6)
SHIFT_OFFSET = SCORE_EXP_OFFSET - GUARD_BITS   # = 251, so sh_b = E_b - 251
P_BITS = 21                # block partial width
T_BITS = 32                # aligned term width
T_MAX = (1 << (T_BITS - 1)) - 1
T_MIN = -(1 << (T_BITS - 1))
SCORE_MIN, SCORE_MAX = -128, 127   # Q6.2 range, LSB = 0.25


# ---- quantizer (test data only, not hardware) --------------------------------
def quantize_block(values):
    """Convert 32 floats to one MXINT8 block: returns (scale, [32 ints]).

    Follows the OCP MX conversion: shared exponent = floor(log2(max|v|)),
    elements = round-half-even(v / 2^shared_exp * 64), clamped to [-127, 127].
    """
    assert len(values) == BLOCK
    amax = max(abs(v) for v in values)
    if amax == 0:
        return 0, [0] * BLOCK
    shared_exp = math.frexp(amax)[1] - 1          # floor(log2(amax))
    shared_exp = max(-E8M0_BIAS, min(E8M0_BIAS, shared_exp))
    unit = 2.0 ** (shared_exp - INT8_FRAC_BITS)   # value of one element step
    elems = [max(-127, min(127, round(v / unit))) for v in values]  # round() is RNE
    return shared_exp + E8M0_BIAS, elems


def quantize_vector(values):
    """64 floats -> ([scale0, scale1], [64 ints])."""
    assert len(values) == HEAD_DIM
    s0, e0 = quantize_block(values[:BLOCK])
    s1, e1 = quantize_block(values[BLOCK:])
    return [s0, s1], e0 + e1


def dequantize(scales, elems):
    """MX vector -> floats (for reference checks)."""
    out = []
    for b in range(2):
        unit = 2.0 ** (scales[b] - E8M0_BIAS - INT8_FRAC_BITS)
        out += [e * unit for e in elems[b * BLOCK:(b + 1) * BLOCK]]
    return out


# ---- hardware steps ------------------------------------------------------------
def block_partial(q_elems, k_elems):
    """Exact 32-element integer dot product (spec §8). Fits in 21 bits signed."""
    p = sum(q * k for q, k in zip(q_elems, k_elems))
    assert -(1 << (P_BITS - 1)) <= p < (1 << (P_BITS - 1))
    return p


def align(p, e):
    """Shift one block partial onto the 2^-16 score grid (spec §9 steps 1-3).

    Returns (T, sticky, sat). Mirrors rtl/score_conv.v exactly.
    """
    sh = e - SHIFT_OFFSET
    if sh >= 0:
        if p == 0:
            return 0, False, False
        if sh > T_BITS - 1:                       # any nonzero p overflows
            return (T_MIN if p < 0 else T_MAX), False, True
        v = p << sh
        if v > T_MAX:
            return T_MAX, False, True
        if v < T_MIN:
            return T_MIN, False, True
        return v, False, False
    n = min(-sh, P_BITS)                          # shifts of 21+ give 0 or -1
    v = p >> n                                    # Python >> on ints is a floor shift
    sticky = (p & ((1 << n) - 1)) != 0            # any bit shifted out
    return v, sticky, False


def round_saturate(x, sticky):
    """RNE from the 2^-16 grid to the 0.25 grid, then saturate (spec §9 steps 5-6).

    Returns (score, sat).
    """
    y = x >> GUARD_BITS
    g = (x >> (GUARD_BITS - 1)) & 1
    r = (x & ((1 << (GUARD_BITS - 1)) - 1)) != 0 or sticky
    z = y + (1 if g and (r or (y & 1)) else 0)
    if z > SCORE_MAX:
        return SCORE_MAX, True
    if z < SCORE_MIN:
        return SCORE_MIN, True
    return z, False


def mx_score(q_scales, q_elems, k_scales, k_elems):
    """Full MXINT8 score for one query/key pair.

    Returns dict(score=int in [-128,127] (Q6.2 code), sat=bool, nan=bool,
                 plus intermediates P0, P1, E0, E1 for debugging).
    """
    nan = E8M0_NAN in (q_scales[0], q_scales[1], k_scales[0], k_scales[1])
    P = [block_partial(q_elems[b * BLOCK:(b + 1) * BLOCK],
                       k_elems[b * BLOCK:(b + 1) * BLOCK]) for b in range(2)]
    E = [q_scales[b] + k_scales[b] for b in range(2)]
    t0, st0, sa0 = align(P[0], E[0])
    t1, st1, sa1 = align(P[1], E[1])
    score, sa2 = round_saturate(t0 + t1, st0 or st1)
    sat = sa0 or sa1 or sa2
    if nan:                                       # NaN row: score forced to 0, sat cleared
        score, sat = 0, False
    return dict(score=score, sat=sat, nan=nan, P0=P[0], P1=P[1], E0=E[0], E1=E[1])


# ---- references (for checking the model, not hardware) -------------------------
def exact_score_lsb(q_scales, q_elems, k_scales, k_elems):
    """Exact score in units of 0.25, as a Fraction, from the dequantized values.

    Computed independently of the 267 constant, so it checks that constant.
    """
    total = Fraction(0)
    for b in range(2):
        uq = Fraction(2) ** (q_scales[b] - E8M0_BIAS - INT8_FRAC_BITS)
        uk = Fraction(2) ** (k_scales[b] - E8M0_BIAS - INT8_FRAC_BITS)
        for i in range(b * BLOCK, (b + 1) * BLOCK):
            total += q_elems[i] * uq * k_elems[i] * uk
    return total / 8 * 4          # divide by sqrt(64), express in 0.25 units


def rne_fraction(f):
    """Round a Fraction to the nearest integer, ties to even."""
    lo = math.floor(f)
    diff = f - lo
    if diff > Fraction(1, 2) or (diff == Fraction(1, 2) and lo % 2 == 1):
        return lo + 1
    return lo
