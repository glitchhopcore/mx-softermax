# MX Attention-Score Pipeline — Micro-Architecture Specification

1 Nov 2026 · db

> This file is the team's master copy of the spec. Change it spec-first: update this file, then the Python model and RTL to match, in the same push.

## 1. Document control

This is v1.0. Every decision in Section 15 is frozen; changes go through the maintainer (Person A).

| Field | Value |
| --- | --- |
| Document ID | ATTN-MAS-001 |
| Design | MX-Quantized Attention-Score Pipeline |
| Version | 1.1 (decisions frozen at 1.0) |
| Technology | 65 nm course PDK, standard cells only |
| Owners | Person A: all RTL (dot product, Softermax engine, control, top level), Python models, maintainer · Person B (Rohith): plain-softmax baseline for the report · Person C: report, physical design |

**Revision history**

| Version | Date | Change | Author |
| --- | --- | --- | --- |
| 0.9 | 2026-11-01 | Initial spec-freeze draft from the approved proposal | Team |
| 1.0 | 2026-11-21 | Froze all decisions. Added the Softermax engine interface and the measured latency. D9 is now a 16-step divider; dropped `row_len` (92 signal pins); E4M3 moved to future work; accuracy target set; dot-product details added from the RTL | Person A |
| 1.1 | 2026-11-22 | Softermax engine implemented (`exp2q`, `recip_div`, `softermax_engine`); pipeline depths and latency now measured from the full RTL | Person A |

## 2. Introduction

The core computes one row of Transformer attention probabilities: one 64-element MX query against up to 128 MX keys, scaled scores, then a base-2 softmax. It is taken RTL-to-GDSII in 65 nm.

**In scope:** MXINT8 datapath (core), Softermax engine, top-level control, full ASIC flow.

**Out of scope:** FP8 E4M3 elements (future work), multiple rows in parallel, the multiply by V, on-chip storage beyond one row, training.

**References**

1. Stevens et al., "Softermax: Hardware/Software Co-Design of an Efficient Softmax for Transformers," DAC 2021. [arXiv:2103.09301](https://arxiv.org/abs/2103.09301)
2. Milakov and Gimelshein, "Online normalizer calculation for softmax," [arXiv:1805.02867](https://arxiv.org/abs/1805.02867)
3. Rouhani et al., "Microscaling Data Formats for Deep Learning," [arXiv:2310.10537](https://arxiv.org/abs/2310.10537)
4. OCP Microscaling Formats (MX) Specification v1.0
5. OCP 8-bit Floating Point Specification (OFP8), for E4M3

**Conventions**

- Qm.n: signed two's complement, m integer bits including sign, n fraction bits. UQm.n: unsigned.
- Bit 0 is the LSB. Signals are active-high unless suffixed `_n`.
- A beat is one 64-bit transfer, accepted when `in_valid` and `in_ready` are both high on a rising clock edge.
- `>>>` is an arithmetic (sign-preserving, floor) right shift; `>>` is logical.

**Glossary**

| Term | Meaning |
| --- | --- |
| MX block | 32 elements sharing one scale |
| E8M0 | 8-bit power-of-two scale, bias 127; 0xFF = NaN |
| E4M3 | FP8 element: 1 sign, 4 exponent, 3 mantissa bits |
| RNE | Round to nearest, ties to even |
| LOD | Leading-one detector |
| Softermax | Base-2 softmax with integer max and online normalization |

## 3. Feature summary and requirements

Ten requirements define done; R8 (E4M3) is future work, outside v1.0.

| ID | Requirement | Priority |
| --- | --- | --- |
| R1 | Compute s = q·k / 8 for a 64-element MX query and key (two 32-element blocks each), MXINT8 elements | Must |
| R2 | Score exact to the rounding and saturation rules of Section 9, in Q6.2 | Must |
| R3 | Base-2 softmax over 1 to 128 keys per row, one-pass online normalization | Must |
| R4 | One UQ1.7 probability per key, in key order, after the row completes | Must |
| R5 | Accept one 64-bit beat per cycle; one score every 8 cycles | Must |
| R6 | 200 MHz in 65 nm; report achieved Fmax if missed | Must (target) |
| R7 | GDSII with clean DRC and LVS | Must |
| R8 | FP8 E4M3 elements selected by `fmt_sel` | Future work |
| R9 | Status flags for NaN scale, saturation and length or protocol errors | Must |
| R10 | Bit-accurate Python model; RTL and gate-level netlist match it bit for bit | Must |

## 4. Top-level architecture and dataflow

Two engines run in series: an exact integer MX dot-product path, then a two-pass Softermax engine. One Q6.2 score crosses between them every 8 cycles.

```mermaid
flowchart LR
    IN["Input interface<br/>8 elements per beat<br/>scale on beats 0, 4"]
    QR["Query register<br/>64 × 8 bit, 2 scales"]
    MUL["8-lane multiply<br/>int8 × int8, signed<br/>q from query reg"]
    ACC["Adder tree + acc<br/>exact sum, 4 beats<br/>P_b, E_b per block"]
    CONV["Score converter<br/>align, sum, RNE<br/>saturate to Q6.2"]
    P1["Softermax pass 1<br/>integer max m<br/>running sum S"]
    FIN["Finalize<br/>LOD + 16-step divider<br/>Rm ≈ 1/S"]
    P2["Softermax pass 2<br/>recompute 2^(d/4)<br/>× Rm, RNE to UQ1.7"]
    OUT["Output<br/>out_prob, UQ1.7<br/>one per cycle"]
    BUF["Score buffer<br/>128 × 8 bit flops"]

    IN -- load_query --> QR
    QR --> MUL
    IN --> MUL
    MUL --> ACC --> CONV
    CONV -- "score, every 8 cycles" --> P1
    P1 --> FIN --> P2 --> OUT
    P1 -- write s --> BUF
    BUF -- stored scores --> P2
```

*Top-level dataflow · dot-product path and two-pass Softermax*

The dot-product path works every beat. The Softermax engine runs pass 1 once per score, then pass 2 once per key, reusing one exp2 unit. The control FSM (Section 11) sequences both.

## 5. Interface specification

The core has 92 signal pins (78 in, 14 out) on a single clock, plus power and ground pads.

| Signal | Dir | Width | Description |
| --- | --- | --- | --- |
| `clk` | in | 1 | Single clock, rising edge, 200 MHz target |
| `rst_n` | in | 1 | Active-low reset; asynchronous assert, synchronous de-assert through an internal 2-flop synchronizer |
| `in_valid` | in | 1 | Beat valid |
| `in_ready` | out | 1 | Core accepts beats; low during finalize and output (the busy indicator) |
| `in_data` | in | 64 | Eight 8-bit elements; element i in bits [8i+7:8i] |
| `scale_in` | in | 8 | E8M0 shared scale; sampled on beats 0 and 4 of each vector, ignored otherwise |
| `load_query` | in | 1 | High on all 8 beats of the query vector |
| `row_last` | in | 1 | High on beat 7 of the last key of the row |
| `fmt_sel` | in | 1 | Reserved for FP8 E4M3 (future work); hold at 0. Ignored in v1.0 |
| `out_valid` | out | 1 | Probability valid |
| `out_prob` | out | 8 | UQ1.7 probability; 128 = 1.0 |
| `out_last` | out | 1 | Marks the last probability of the row |
| `flag_nan` | out | 1 | A scale of 0xFF was seen in the row; all outputs forced to 0 |
| `flag_sat` | out | 1 | At least one score or aligned term saturated in the row |
| `flag_len` | out | 1 | More than 128 keys, `row_last` with no keys, or a new query in mid-row |

Flags are valid from the first `out_valid` of a row and hold until the next query's first beat.

## 6. Protocol and timing

A row is one query vector (8 beats), then N key vectors (8 beats each). The core then stops accepting input, computes the reciprocal and streams N probabilities.

**Beat ordering within one 64-element vector**

| Beat | Elements | MX block | `scale_in` sampled |
| --- | --- | --- | --- |
| 0 | 0 to 7 | 0 | Yes (block 0 scale) |
| 1 | 8 to 15 | 0 | No |
| 2 | 16 to 23 | 0 | No |
| 3 | 24 to 31 | 0 | No |
| 4 | 32 to 39 | 1 | Yes (block 1 scale) |
| 5 | 40 to 47 | 1 | No |
| 6 | 48 to 55 | 1 | No |
| 7 | 56 to 63 | 1 | No |

**Rules**

1. Bubbles are allowed: `in_valid` may drop between beats, and the beat counter advances only on accepted beats.
2. Query: `load_query` = 1 on all 8 beats. A query starts a new row and clears the previous row's state and flags. The beat counter re-aligns to 0 on the first beat of every query.
3. Keys: `load_query` = 0; each key is 8 consecutive accepted beats. `row_last` = 1 only on beat 7 of the last key.
4. The cycle after the `row_last` beat is accepted, `in_ready` goes low. It stays low until the cycle after `out_last`.
5. Output: `out_valid` is high for N consecutive cycles in key order, with `out_last` on the Nth. There is no output back-pressure; the receiver must accept every cycle.
6. `fmt_sel` is reserved and must be held at 0.

## 7. Number formats and bit widths

Every width from input element to output probability is fixed here; the Python model and RTL must use exactly these.

**Input formats (OCP MX v1.0)**

- MXINT8 element: 8-bit two's complement with an implicit scale of 2^-6, so the range is about [-2, 1.98]. The spec lets -128 (= -2) go unused for symmetry; the hardware still accepts it.
- E8M0 scale: unsigned 8-bit exponent, bias 127. A scale of 0xFF is NaN and makes every element of its block NaN.
- FP8 E4M3 element (future work): bias 7, maximum magnitude 448, no infinities, NaN = S.1111.111.

**Datapath widths**

| Quantity | Format | Bits | Range |
| --- | --- | --- | --- |
| Lane product q × k | signed integer | 16 | -16,256 to 16,384 |
| Beat sum, 8 lanes | signed integer | 19 | exact |
| Block partial P_b, 32 products | signed integer | 21 | exact |
| Block exponent E_b = Eq_b + Ek_b | unsigned | 9 | 0 to 508 |
| Alignment shift sh_b = E_b - 251 | signed | 10 | -251 to 257 |
| Aligned term T_b (LSB = 2^-16 score LSB) | signed | 32 | saturating |
| Aligned sum X | signed | 33 | exact |
| Score s | Q6.2 | 8 | -32 to 31.75, step 0.25 |
| Integer max m | signed integer | 7 | -32 to 32 |
| Exponent argument d = s - 4m (units of 0.25) | signed | 9 | -256 to 0 |
| Numerator e = 2^(d/4) | UQ1.15 | 16 | 0 to 1.0 |
| Running sum S | UQ8.15 | 23 | about 0.59 to 128 |
| Sum exponent k | signed | 4 | -1 to 7 |
| Reciprocal mantissa Rm | UQ1.15 | 16 | 0.5 to 1.0 |
| Product e × Rm | UQ2.30 | 32 | exact |
| Probability p | UQ1.7 | 8 | 0 to 1.0 (128 = 1.0) |
| Score buffer entry | Q6.2 | 8 | 128 entries, 1,024 bits |

The integer max needs 7 bits because the ceiling of a Q6.2 score reaches +32. The output is unsigned so a one-key row can output exactly 1.0.

## 8. MX dot-product unit

Eight lanes multiply query and key elements each beat. An adder tree and a 4-beat accumulator then give one exact 21-bit partial per block, plus that block's exponent sum.

1. Query register: 64 × 8-bit elements plus two 8-bit scales (528 flops), written during the query beats.
2. Lanes: on key beat b, lane i computes q[8b + i] × k_i (int8 × int8 signed, 16-bit result).
3. Adder tree: 8 products to 1 in 3 levels, 19 bits.
4. Accumulator: cleared at beats 0 and 4. After beat 3 it holds P_0; after beat 7 it holds P_1. No rounding anywhere.
5. Exponent: E_b = Eq_b + Ek_b (9 bits). E_b is NaN if either scale is 0xFF.
6. Pipeline: input register, multiply, adder tree, accumulate, then the two score-converter stages. A score appears 6 cycles after its key's last beat is accepted. Throughput is one beat per cycle.
7. The beat counter re-aligns to 0 on the first beat of every query, so a key aborted part-way never misaligns the next row. `clr` flushes all work in flight.

**Future work, E4M3 (not in v1.0):** each lane would decode sign, exponent and mantissa, multiplies the 4-bit mantissas (hidden bit included) into 8 bits, then shifts the product by its exponent sum onto a fixed block grid before the tree. Bits below the grid would be truncated. It would use the reserved `fmt_sel` pin, so the interface would not change.

## 9. Score converter

The ×1/8, the MXINT8 implicit scales and both block scales fold into one shift per block. Both blocks are summed on a 32-bit grid with 16 guard bits, then rounded (RNE) and saturated to Q6.2.

In units of the score LSB (0.25), the exact score is:

```math
s_{\mathrm{LSB}} = \sum_{b=0}^{1} P_b \cdot 2^{\,E_b - 267}
```

The constant 267 = 254 (two E8M0 biases) + 12 (two implicit 2^-6) + 3 (÷8) - 2 (LSB of 0.25).

**Algorithm**

1. sh_b = E_b - 251 (the exponent above plus 16 guard bits).
2. If sh_b ≥ 0: T_b = P_b << sh_b, saturated to 32-bit signed; set `flag_sat` if clipped.
3. If sh_b < 0: T_b = P_b >>> (-sh_b), an arithmetic floor shift. sticky_b = OR of the bits shifted out. A shift of 21 or more gives 0 or -1.
4. X = T_0 + T_1 (33 bits); sticky = sticky_0 OR sticky_1.
5. RNE: Y = X >>> 16, g = X[15], r = OR(X[14:0]) OR sticky. Z = Y + (g AND (r OR Y[0])).
6. Saturate Z to [-128, 127], giving the Q6.2 score; set `flag_sat` if clipped.
7. If E_0 or E_1 is NaN, the score is output as 0, marked NaN, with its saturation flag cleared. The whole row's outputs then become 0 (D7).

Rounding is exact RNE whenever both sh_b ≥ 0. Shared exponents near 127 to 128 give sh_b of +3 to +5, so typical data rounds exactly. Smaller scales round the floored sum; the Python model implements these exact steps, so RTL must match bit for bit.

Pipeline: stage 1 shifts, stage 2 adds, rounds and saturates. One score arrives every 8 cycles, so timing here has slack.

## 10. Softermax engine

Pass 1 keeps a running integer max and running sum as each score arrives. Pass 2 recomputes each numerator from the stored score and multiplies it by one shared reciprocal.

**Shared exp2 unit.** For d ≤ 0 in units of 0.25: q = d >>> 2 and r = d AND 3. Then exp2q(d) = LUT[r] >> (-q), truncated, and 0 if -q ≥ 16.

| r | 2^(r/4) | LUT code, UQ1.15 |
| --- | --- | --- |
| 0 | 1.000000 | 32768 |
| 1 | 1.189207 | 38968 |
| 2 | 1.414214 | 46341 |
| 3 | 1.681793 | 55109 |

**Pass 1, once per score (every 8 cycles; the RTL takes 2: stage A computes c, m', the shift and the exponent argument, stage B updates S)**

1. Write s into score buffer entry i (8 bits).
2. c = ceil(s / 4) = (s + 3) >>> 2 (7-bit signed).
3. First key: m = c, S = exp2q(s - 4m).
4. Later keys: m' = max(m, c); S = (S >> (m' - m)) + exp2q(s - 4m'); m = m'.

Because m is an integer, rescaling S when the max grows is a pure right shift. That is the reason the max is rounded up to an integer.

**Finalize (`fin_done` 17 cycles after `fin_start`: 1 to normalize, 16 divider steps)**

1. Leading-one detect S (23 bits), position p from 14 to 22; k = p - 15.
2. M = S normalized to UQ1.15, taking 16 bits from the leading one, truncated. M is 32,768 to 65,535 (1.0 to just under 2.0).
3. Rm = floor(2^30 / M), from a 16-step restoring (shift-subtract) divider that produces one quotient bit per cycle. Rm is UQ1.15, 16,384 to 32,768 (0.5 to 1.0), and exact apart from truncation: 0 ≤ 1/M - Rm < 2^-15.

Python reference: `Rm = (1 << 30) // M`.

**Pass 2, one probability per cycle**

1. e_i = exp2q(s_i - 4m) (UQ1.15), reusing the pass 1 unit.
2. P = e_i × Rm (UQ2.30, 32 bits).
3. p_i = RNE(P >> (23 + k)), saturated to 128, in UQ1.7.
4. If `flag_nan` is set, p_i = 0.

Pipeline: exp2, then the 16 × 16 multiply, then shift-round-saturate: 3 stages, so each output appears 3 cycles after its `p_valid`. Storage is 128 × 8 = 1,024 flops (decision D4). Modules: `rtl/exp2q.v` (shared by both passes), `rtl/recip_div.v`, `rtl/softermax_engine.v`.

**Engine interface (`rtl/softermax_engine.v`).** The ports are fixed by `rtl/mxattn_top.v`. `tb/softermax_engine_stub.v` has the same ports and timing; it stood in before the engine existed and is kept as a reference.

| Port | Dir | Width | Meaning |
| --- | --- | --- | --- |
| `clk`, `rst_n` | in | 1, 1 | Clock; synchronized active-low reset |
| `clear` | in | 1 | One-cycle pulse at the start of each row: forget m and S |
| `s_valid`, `s` | in | 1, 8 | Pass 1: one Q6.2 score; consecutive scores are at least 8 cycles apart |
| `fin_start` | in | 1 | One-cycle pulse, at least 8 cycles after the last `s_valid`: compute k and Rm |
| `fin_done` | out | 1 | One-cycle pulse when k and Rm are ready |
| `p_valid`, `p_s` | in | 1, 8 | Pass 2: the stored scores in key order, one per cycle, no gaps |
| `o_valid`, `o_prob` | out | 1, 8 | One UQ1.7 result per `p_valid`, in the same order, fixed latency, no gaps |

The engine does not handle NaN: the top level forces every output to 0 when `flag_nan` is set. Golden model: `model/softermax.py`.

## 11. Control and exception handling

A five-state FSM runs each row in a straight line and returns to IDLE. Every error still finishes the row, sets a flag and never hangs the core.

**States, in order**

1. IDLE (`in_ready` = 1): waits for a query beat, then goes to LOAD_Q.
2. LOAD_Q (`in_ready` = 1): captures 8 query beats and 2 scales, clears m, S, key count and flags. After beat 7, goes to KEYS.
3. KEYS (`in_ready` = 1): streams keys and runs pass 1 per score. On the `row_last` beat, goes to FINALIZE.
4. FINALIZE (`in_ready` = 0): drains the pipeline and computes the reciprocal, then goes to OUTPUT.
5. OUTPUT (`in_ready` = 0): N cycles of `out_valid`, `out_last` on the last, then IDLE.

**Exceptions**

| Condition | Response | Flag |
| --- | --- | --- |
| Scale 0xFF on any query or key block | Row runs to completion; all outputs 0 | `flag_nan` |
| A score or aligned term clipped | Saturated value used; row continues | `flag_sat` |
| More than 128 keys | Keys after the 128th are dropped; row ends at `row_last` | `flag_len` |
| `row_last` with no keys | No outputs; back to IDLE | `flag_len` |
| `load_query` during KEYS | Current row discarded; new row starts | `flag_len` |
| `fmt_sel` = 1 | Ignored (reserved for future E4M3 support) | none |

After reset, all state and flags are 0 and `in_ready` = 1.

## 12. Performance and latency

At 200 MHz the core produces one score every 8 cycles (25 million scores/s, 1.6 GMAC/s). A 128-key row takes 1,196 cycles, or 6.0 µs (measured in simulation of the full RTL).

| Phase | Cycles | N = 128 |
| --- | --- | --- |
| Query load | 8 | 8 |
| Keys | 8N | 1,024 |
| Drain, reciprocal, pass-2 pipeline | 14 to drain, 18 to normalize and divide, 4 for the buffer read and pass-2 pipeline | 36 |
| Output | N | 128 |
| Total | 8 + 9N + 36 | 1,196 (measured) |

Input stalls during finalize and output, about 14% of a 128-key row. Overlapping the next query load with output is a possible later optimization, not in v1.0.

## 13. Implementation constraints and PPA targets

The design is small (about 2,000 flops), so with 92 signal pins the die is likely pad-limited; check this at floorplan.

| Item | Target |
| --- | --- |
| Technology | 65 nm course PDK, standard cells only; no SRAM macros, all storage in flops |
| Clock | Single domain, 200 MHz (5.0 ns); report achieved Fmax if missed |
| SDC | Input and output delay 1.5 ns (30%); clock uncertainty 0.25 ns. Lab defaults override these if they differ (Person C checks) |
| Reset | Asynchronous assert, synchronous de-assert, 2-flop synchronizer |
| I/O | 92 signal pads plus power and ground pads |
| Storage | 2,238 flops in generic synthesis: query 528, score buffer 1,024, the rest pipeline and state (Softermax engine 181) |
| Power | From VCD or SAIF activity of a 128-key row at 200 MHz, typical corner |
| Sign-off | STA clean at target, DRC and LVS clean, gate-level simulation passes |
| Reported results | Layout area, Fmax, power, numerical accuracy; synthesis-level comparison with a naive three-pass softmax |

## 14. Verification plan

Every block is checked bit-exact against the Python model. The full core is then checked on the same vectors at RTL and at gate level.

| Level | DUT | Stimulus | Pass criterion |
| --- | --- | --- | --- |
| Unit | Dot product + score converter | Random MX vectors; crafted exponent extremes | Bit-exact scores and flags |
| Unit | exp2q | All d from -256 to 0 (exhaustive) | Bit-exact |
| Unit | Reciprocal divider | All 32,768 values of M (exhaustive) | Bit-exact against floor(2^30 / M) |
| Unit | Softermax | Rows of 1 to 128 scores; crafted orders; exact rounding ties to even and to odd codes | Bit-exact outputs, plus m, S, k and Rm at `fin_done` |
| Top | Full core | Rows of 1/16/64/128, random and GPT-2 Q/K; protocol tests | Bit-exact outputs and flags |
| Gate | Netlist with SDF | Top-level regression subset | Same outputs as RTL |
| Accuracy | Python model | 10,000 random rows plus GPT-2 rows | Hardware error at most 1 output step (1/128) against a float base-2 softmax of the same Q6.2 scores. End-to-end error against exact scores is reported, with no target, because rounding scores to 0.25 dominates it |

**Corner cases every regression includes**

- All scores equal (uniform output)
- Max on the first key; max on the last key
- Strictly increasing scores (the max changes on every key)
- Saturating scores and tiny scales (sh_b far below 0)
- One-key row (output exactly 128)
- Bubbles on `in_valid`, NaN scale, more than 128 keys, `row_last` with no keys, `load_query` mid-row

## 15. Decision log

D3 and D4 change the approved proposal, and D9 changed at the v1.0 freeze; the others pin down details the proposal left open. All are frozen.

| ID | Decision | Rationale | Status |
| --- | --- | --- | --- |
| D1 | Output is UQ1.7 unsigned; 128 = 1.0 | A one-key row must output exactly 1.0, which signed Q1.7 cannot hold | Frozen |
| D2 | Integer max m is 7-bit signed | The ceiling of a Q6.2 score reaches +32 | Frozen |
| D3 | Running sum is UQ8.15 (23 bits), not the proposal's Q10.6 | Q10.6 drops every term below 2^-6; 127 such keys would make the sum about 3× too small | Frozen |
| D4 | Buffer stores 8-bit scores; pass 2 recomputes numerators on the shared exp2 unit | 1,024 flops instead of about 2,800 (the proposal's 128 × 22 bits), and one truncation instead of two | Frozen |
| D5 | ×1/8, implicit scales and score LSB fold into one exponent offset (267) | No separate multiplier or shifter | Frozen |
| D6 | Blocks combine on a 32-bit grid with 16 guard bits, floor plus sticky, then RNE and saturation | Exact RNE for typical scales; deterministic and modelable otherwise | Frozen |
| D7 | Scale 0xFF forces the row's outputs to 0 and sets `flag_nan` | OCP MX treats a 0xFF scale as NaN for the whole block | Frozen |
| D8 | No output back-pressure | Simpler; output is a burst of at most 128 cycles | Frozen |
| D9 | Reciprocal Rm = floor(2^30 / M) from a 16-step shift-subtract divider, once per row (was a 16-segment PWL) | Exact to 2^-15 instead of 2^-10, smaller, no generated constants; costs about 16 cycles per row (about 1.5%) | Frozen |
| D10 | Accuracy reference is a float base-2 softmax | Matches Softermax; base-e equivalence is out of scope | Frozen |
| D11 | No `row_len` pin; `row_last` alone ends a row | Saves 8 pins and one error case; `flag_len` still catches more than 128 keys and protocol errors | Frozen |
| D12 | FP8 E4M3 is future work; `fmt_sel` is reserved and ignored | Protects the schedule; the reserved pin keeps the extension possible | Frozen |

**Still to check:** Person C confirms the SDC values and reset style against the lab defaults.

**Resolved at v1.0:** `row_len` dropped (D11); E4M3 moved to future work (D12); accuracy target set (Section 14); block owners named (Section 1).
