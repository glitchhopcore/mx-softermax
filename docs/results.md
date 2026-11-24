# `mxattn_top` — 65 nm ASIC Implementation & Verification Results

This document summarizes the RTL-to-GDSII synthesis, gate-level verification, physical implementation (PnR), and VCD-annotated power results for `mxattn_top` (OCP Microscaling MXINT8 dot-product unit + 2-pass fixed-point Softermax engine) in TSMC 65 nm GP (`tcbn65gplus_200a`).

## 1. Technology, Toolchain, and Constraints

| Parameter | Value |
| --- | --- |
| **Target Top Module** | `mxattn_top` (8 RTL modules: `mxattn_top`, `ctrl_fsm`, `score_buf`, `mx_dot_unit`, `score_conv`, `softermax_engine`, `exp2q`, `recip_div`) |
| **Process / Standard Cells** | TSMC 65 nm GP (`tcbn65gplus_200a`, 9-metal `tcbn65gplus_9lmT2.lef`) |
| **Timing & Power Corner** | Typical (`tcbn65gplustc_ccs.lib`, `VDD = 1.0 V`) |
| **Target Clock** | `200 MHz` (`5.0 ns` period, `0.25 ns` clock uncertainty, `1.5 ns` I/O delay) |
| **Synthesis** | Cadence Genus `23.17-s085_1` |
| **Place & Route / Signoff** | Cadence Innovus `23.17-s090_1` |
| **Gate-Level Simulation** | Cadence Xcelium (`xrun 24.09-s013`) with SDF back-annotation |

## 2. Functional & Gate-Level Verification

All verification stages match the bit-accurate Python golden model (`model/mx_dot.py`, `model/softermax.py`) with zero mismatches and zero SDF timing-check warnings.

| Verification Stage | Scope / Vectors | Result | Timing-Check Warnings |
| --- | --- | --- | --- |
| **Python Golden Model (`test_mx_dot.py`)** | 8 unit test suites | **8 / 8 PASS** | N/A |
| **Python Golden Model (`test_softermax.py`)** | 7 unit test suites (`3,003` rows) | **7 / 7 PASS** (max error `0.502` steps) | N/A |
| **Post-Synthesis SDF Sim (`mx_dot_unit`)** | `9,997` beats, `3,280` bubble cycles | **1,184 / 1,184 PASS** (bit-exact) | `0` |
| **Post-Synthesis SDF Sim (`mxattn_top`)** | Full check (`bash tb/run_gate.sh syn`) | **574 / 574 PASS** (outputs & flags) | `0` |
| **Post-PnR SDF Sim (`mxattn_top`)** | Full check (`bash tb/run_gate.sh pnr`) | **574 / 574 PASS** (outputs & flags) | `0` |
| **Post-PnR VCD Row Dump** | Row 2 (`cycles 1596–1826`, `145` outputs) | **145 / 145 PASS** | `0` |

### Testbench Waveforms (row 2: 16 keys, cycles 1596–1826)

The VCD runs dump one complete row: 8 query beats, 128 key beats with random input gaps, the Softermax finalize, and 16 probabilities. The testbench is cycle-identical on RTL and on both netlists, so all views share the same timestamps. Signals are the chip's pins (`docs/waves.gtkw`; for Xcelium netlist VCDs, `tb/vcd_ports.py` makes a pins-only copy GTKWave can read).

**Figure A — whole row, post-route netlist with SDF delays (7986–9135 ns).** Query load (`load_query` high for 8 beats), key stream with gaps on `in_valid`, `in_ready` low while Softermax finalizes (the next row's first beat waits: back-pressure), then 16 outputs ending in `out_last`.

![Whole row, post-route](figures/wave_a_whole_row_postroute.png)

**Figure B — query load and first keys, RTL (7986–8130 ns).** `load_query` marks the 8 query beats; key beats follow; each low pulse on `in_valid` is a deliberate gap and no beat is lost.

![Query load and first keys](figures/wave_b_query_load_rtl.png)

**Figure C — end of keys to outputs, RTL (8800–9125 ns).** `row_last` on the 128th key beat; `in_ready` drops for the 14-cycle drain and 17-cycle reciprocal, then the 16-cycle output burst.

![End of keys to outputs](figures/wave_c_end_of_keys_to_outputs_rtl.png)

**Figure D — output burst, RTL (9005–9120 ns).** Probabilities in UQ1.7 (128 = 1.0): 8, 16, 7, 7, 4, 7, 10, 8, 8, 8, 8, 2, 8, 10, 8, 8; sum 127/128 (rounding). Equal neighbours draw as one box. `out_last` marks the 16th.

![Output burst](figures/wave_d_output_burst_rtl.png)

## 3. Logic Synthesis Results (Genus, 200 MHz)

| Metric | `mx_dot_unit` | `mxattn_top` (Full Chip) |
| --- | ---: | ---: |
| **Setup WNS** | `+2.507 ns` | `+2.457 ns` |
| **Setup TNS / Violating Paths** | `0.0 ns` / `0` | `0.0 ns` / `0` |
| **Sequential Flops** | `977` | `2,231` |
| **Total Instances** | `3,741` | `7,765` |
| **Standard-Cell Area** | `17,019.72 µm²` | `34,201 µm²` |
| **DRC / Latch Violations** | `0` / `0` | `0` / `0` |
| **Vectorless Power (20% activity)** | `3.035 mW` | `6.479 mW` |
| **VCD-Annotated Power (100% net coverage)** | — | `6.136 mW` |

## 4. Physical Design & Signoff Results (Innovus 23.17)

### Core, Timing, and Signoff Summary

| Metric | Value | Notes |
| --- | --- | --- |
| **Die Size** | `258.2 µm × 256.6 µm` (`66,254 µm²`) | Includes `14 µm` core-to-die margin for M7/M8 power rings |
| **Core Area** | `230.2 µm × 228.6 µm` (`52,623 µm²`) | `1:1` square aspect ratio |
| **Post-Route Logic Area** | `44,339.0 µm²` | `10,257` cells (`41,054` eq. NAND2 gates) |
| **Utilization / Density** | `84.26%` logic (`100.00%` w/ fillers) | `10,352` filler/decap cells added (`0` gaps) |
| **I/O Pins** | `92 / 92` placed on M3 | `78` inputs (Left edge), `14` outputs (Right edge) |
| **Clock Tree (CTS)** | `14 ps` skew (`83–97 ps` insertion delay) | Skew target `37 ps`, `0` clock slew violations |
| **Post-Route Setup Timing** | **WNS `+2.012 ns`**, TNS `0.000` | `0 / 6,425` failing paths; post-route $F_{\max} \approx 334\text{ MHz}$ |
| **Post-Route Hold Timing** | **WNS `+0.053 ns`**, TNS `0.000` | `0 / 6,425` failing paths; `3,093` post-CTS hold violations resolved |
| **Electrical DRVs** | `0` (`max_cap`, `max_tran`, `max_fanout`, `max_length`) | All clean |
| **Verify DRC (`verify_drc`)** | **0 violations** | Clean across all metal layers |
| **Verify Antenna (`verifyProcessAntenna`)** | **0 violations** | `10,000+` nets checked |
| **Verify Connectivity (`verifyConnectivity`)** | **0 problems / 0 warnings** | All signal and PG nets verified |
| **GDSII Streamout** | `mxattn_top.gds` merged cleanly | Merged with `tcbn65gplus.gds` (kept out of Git per `CONTRIBUTING.md`) |

### Post-Route Area Breakdown by Hierarchy

| Hierarchy Block | Equivalent Gates | Leaf Cells | Area (`µm²`) | Share of Logic Area |
| --- | ---: | ---: | ---: | ---: |
| `u_dot` (MX dot-product unit) | `19,633` | `4,923` | `21,203.6` | `47.8%` |
| `u_dot/u_score_conv` *(subset of `u_dot`)* | `3,070` | `1,134` | `3,316.3` | `7.5%` |
| `u_buf` (128-entry score buffer) | `14,718` | `3,257` | `15,895.4` | `35.8%` |
| `u_sm` (2-pass Softermax engine) | `5,667` | `1,749` | `6,121.1` | `13.8%` |
| `u_sm/u_recip` *(subset of `u_sm`)* | `1,120` | `263` | `1,210.3` | `2.7%` |
| **Top-level total (`mxattn_top`)** | **`41,054`** | **`10,257`** | **`44,339.0`** | **`100.0%`** |

### Routed Layout

![Routed layout of mxattn_top](mxattn_top_layout.gif)



## 5. Power Analysis Summary (200 MHz, 1.0 V, Typical Corner)

### Stage-by-Stage Progression

| Stage | Activity Source | Total Power | Internal | Switching | Leakage |
| --- | --- | ---: | ---: | ---: | ---: |
| **Post-Synthesis (Genus)** | Vectorless (20% default) | `6.479 mW` | — | — | — |
| **Post-Synthesis (Genus)** | VCD (`100%` annotated) | `6.136 mW` | — | — | `0.149 mW` (`2.4%`) |
| **Post-PnR (Innovus)** | Vectorless (20% default) | `9.137 mW` | `7.014 mW` (`76.8%`) | `1.862 mW` (`20.4%`) | `0.261 mW` (`2.9%`) |
| **Post-PnR (Innovus)** | **VCD (`100%` annotated)** | **`6.134 mW`** | **`4.912 mW` (`80.1%`)** | **`0.964 mW` (`15.7%`)** | **`0.259 mW` (`4.2%`)** |

### Post-PnR VCD Power Breakdown by Group (`10,739 / 10,739` nets annotated, `399.65 MHz` clock toggle rate)

| Power Group | Internal (`mW`) | Switching (`mW`) | Leakage (`mW`) | Total (`mW`) | Share (%) |
| --- | ---: | ---: | ---: | ---: | ---: |
| **Sequential (Flops)** | `4.229` | `0.084` | `0.069` | `4.383` | `71.44%` |
| **Combinational** | `0.488` | `0.351` | `0.147` | `0.986` | `16.07%` |
| **Clock Tree (CTS)** | `0.195` | `0.529` | `0.003` | `0.726` | `11.84%` |
| **Physical-Only (Fillers/Decap)** | `0.000` | `0.000` | `0.040` | `0.040` | `0.65%` |
| **Total** | **`4.912`** | **`0.964`** | **`0.259`** | **`6.134`** | **`100.00%`** |

**Key takeaway:** Sequential cells (`71.44%`) and the clock tree (`11.84%`) together account for **83.3%** of post-route power, while combinational switching is low (`0.351 mW`) because query registers and `u_buf` entries remain static during most cycles. Fine-grained clock gating on `u_buf` and `q_reg` is the highest-leverage next optimization.

## 6. Flow Notes

- **Innovus 23.17 (PODv2) updates in `pnr/innovus.tcl`:** Switched `ccopt_design` to `clock_opt_design`, unwrapped bus pin names from `dbGet` so all 92 pins place cleanly, added `-ignoreScan true` to `setPlaceMode`, added `refinePlace` before `checkPlace`, and enabled merged GDSII `streamOut` against `tcbn65gplus.gds`.
- **Hold fixing & density:** Placement density rose from `65.57%` pre-CTS to `84.26%` post-route due to delay buffers inserted by `optDesign -postCTS -hold` to eliminate all `3,093` post-CTS hold violations.
- **Parasitic extraction:** Post-route extraction used Innovus internal LEF-based RC extraction (no external `.captbl` or `qrcTechFile` configured in `syn/lab_paths.tcl`).
