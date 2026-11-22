# Lab runbook: synthesis to submission

Every command for the lab, in order, with what "good" looks like at each step. Run from the repo root unless a step says `cd`. Lab outputs (`syn/outputs`, `pnr/reports`, ...) are git-ignored; only scripts are committed.

Submission: Moodle, **Tue 24 Nov, 11:59 PM**, one zip per group, under 10 MB.

## 0. Before the lab (5 min)

```bash
git pull --no-rebase origin main
bash tb/run_mx_dot.sh 1 && bash tb/run_softermax.sh 1 && bash tb/run_top.sh 1
```
Good: every run ends in `PASS`.

## 1. Fill in the lab paths (10 min)

Edit `syn/lab_paths.tcl`, the only file with lab-specific values. Copy them from your assignment-3/4 scripts, or find them:

| Value | How to find it |
|---|---|
| `LIB_DIR`, `LIB_FILES` | the typical-corner `.lib` you used in assignment 3 |
| `LEF_FILES` | tech LEF first, then the standard-cell LEF (assignment 4) |
| `CAP_TABLE` or `QRC_FILE` | from the assignment-4 MMMC file; leave both `""` if it had neither |
| `SITE` | `grep -m1 "^SITE" <cell>.lef` |
| `PWR_PIN`, `GND_PIN` | `grep -m2 "PIN VDD\|PIN VSS" <cell>.lef` (some libraries use `VDD!`, `VNW`, ...) |
| layer names | `grep "^LAYER" <tech>.lef`: M1..M9 or ME1..ME9 |
| `FILLER_CELLS` | `grep "^MACRO FILL" <cell>.lef` |
| `TAP_CELL`, `TIE_CELLS`, `ANT_CELL` | `grep "^MACRO" <cell>.lef \| grep -i "tap\|tie\|ant"`; leave `""` if none |

Also find the cell Verilog model (one module per cell, for gate-level simulation) and keep it for every terminal:
```bash
export CELL_V=/path/to/65nm/stdcell/verilog/<cells>.v
```

## 2. Synthesis (15 min)

```bash
cd syn
genus -files genus.tcl -log logs/genus_mxattn_top
```
Good:
- `reports/mxattn_top_timing.rpt`: slack is positive (timing met at 5.0 ns).
- `reports/mxattn_top_check.rpt`: no unresolved references, no latches.
- `reports/mxattn_top_area.rpt` and `reports/mxattn_top_power.rpt` exist.

For the report's block breakdown and the baseline comparison, run three more (2 to 5 min each):
```bash
TOP=mx_dot_unit      genus -files genus.tcl -log logs/genus_mx_dot_unit
TOP=softermax_engine genus -files genus.tcl -log logs/genus_softermax_engine
TOP=softermax        genus -files genus.tcl -log logs/genus_softermax     # Rohith's baseline
cd ..
```
If slack is negative, keep the timing report and send me the worst path. The usual fixes are higher effort or retiming that path.

## 3. Gate-level simulation of the synthesized netlist (5 min)

```bash
bash tb/run_gate.sh syn
```
Good: `PASS: 574 / 574` in the full check, then `PASS` on the VCD run, and `syn/outputs/mxattn_top_syn.vcd` (about 2 to 3 MB).
- FAIL with SDF but PASS with `SDF=0 bash tb/run_gate.sh syn`: a timing problem. Send me `syn/outputs/gate_full.log`.
- FAIL in both: a netlist problem. Send me the log.

## 4. Synthesis power from the VCD (5 min)

```bash
cd syn && genus -files genus_power.tcl -log logs/genus_power && cd ..
```
Good: `reports/mxattn_top_power_vcd.rpt`. The report quotes both power numbers: default activity, and the VCD of a real row.

## 5. Layout (30 to 60 min)

```bash
cd pnr
innovus -log logs/innovus
```
Then at the `innovus>` prompt:
```tcl
source innovus.tcl
```
Good:
- `reports/timing/`: setup WNS ≥ 0 and hold WNS ≥ 0 (the `*.summary` files).
- `verify/mxattn_top_drc.rpt`: no violations.
- `verify/mxattn_top_antenna.rpt`: no violations.
- `verify/mxattn_top_connectivity.rpt`: no problems found.
- `reports/mxattn_top_summary.rpt`: chip area and density.

Screenshot: the layout is in the window at the end. Save it as `pnr/reports/mxattn_top_layout.png`; the report needs it. The script also tries to save `pnr/reports/mxattn_top_layout.gif`.

| If it stops at | Likely cause | Fix |
|---|---|---|
| `init_design` | a LEF or `.lib` path | fix `lab_paths.tcl` |
| `floorPlan` | site name | `SITE` |
| `addRing` / `addStripe` | layer names | the layer lines in `lab_paths.tcl` |
| `routeDesign` congestion | the core is too full | `UTIL 0.55`, run again |
| DRC violations after routing | a few leftover shorts or spacing errors | at the prompt: `ecoRoute -fix_drc`, then the three `verify...` lines again |
| antenna violations | long wires | set `ANT_CELL` if the library has a diode, run again |

## 6. Gate-level simulation of the routed netlist (5 min)

```bash
cd ..
bash tb/run_gate.sh pnr
```
Good: the same two `PASS` lines, plus `pnr/outputs/mxattn_top_pnr.vcd`.

## 7. Layout power from the VCD (5 min)

```bash
cd pnr && innovus -log logs/power
```
```tcl
source power_vcd.tcl
```
Good: `reports/mxattn_top_power_vcd.rpt`.

## 8. Waveform screenshots for the report

Open a VCD in SimVision, or with `gtkwave syn/outputs/mxattn_top_syn.vcd`. Add `clk`, `in_valid`, `in_ready`, `load_query`, `row_last`, `in_data`, `out_valid`, `out_prob` and `out_last`, then take two shots:
1. Keys streaming in: the 8-beat bursts.
2. The output burst: 16 probabilities with `out_last` on the last one.

For a clean RTL shot with readable internal names:
```bash
iverilog -g2005 -DFULL -DVCD=\"build/rtl.vcd\" -I vectors -s tb_mxattn_top -o build/rtl.vvp tb/tb_mxattn_top.v \
  rtl/mxattn_top.v rtl/ctrl_fsm.v rtl/score_buf.v rtl/mx_dot_unit.v rtl/score_conv.v rtl/softermax_engine.v rtl/exp2q.v rtl/recip_div.v
vvp -n build/rtl.vvp && gtkwave build/rtl.vcd
```

## 9. Numbers for the report

| Number | Where |
|---|---|
| Cell area, cell count, flops | `syn/reports/mxattn_top_area.rpt`, `_gates.rpt`; post-layout in `pnr/reports/mxattn_top_summary.rpt` |
| Chip (die) area, density | `pnr/reports/mxattn_top_summary.rpt` |
| Clock | 200 MHz target; the maximum is 1 / (5.0 ns − WNS) from the post-route setup summary |
| Power | `syn/reports/mxattn_top_power*.rpt`, `pnr/reports/mxattn_top_power*.rpt` (total, leakage, dynamic) |
| Latency, throughput | 1,196 cycles (6.0 µs) per 128-key row; one score every 8 cycles (from `bash tb/run_top.sh`, the `+nobubbles` line) |
| Block breakdown | `syn/reports/mx_dot_unit_area.rpt`, `softermax_engine_area.rpt`, or the hierarchy in `mxattn_top_area.rpt` |
| Baseline comparison | `syn/reports/softermax_area.rpt` and `_power.rpt` against `softermax_engine_*` |
| DRC, antenna, connectivity | `pnr/verify/` |

## 10. Pack and submit

```bash
bash pack.sh <group number> <path to the report PDF>
```
Good: `Everything is in place.` and a zip size under 10,240 KB. Upload `build/Group_XX.zip` to Moodle.
