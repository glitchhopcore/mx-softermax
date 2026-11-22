# mx-softermax
65 nm ASIC (RTL-to-GDSII) for Transformer attention scores: an OCP Microscaling (MX) dot-product unit feeding a fixed-point Softermax engine (base-2, one-pass online normalization). Includes a bit-accurate Python model, Verilog RTL, testbenches and synthesis/PnR scripts.
New to the project? Read [how we work on this repo](CONTRIBUTING.md) first.

## Running it

```bash
bash tb/run_mx_dot.sh 1      # dot product + score conversion vs the Python model
bash tb/run_softermax.sh 1   # exp2 and divider exhaustively, Softermax engine bit for bit
bash tb/run_top.sh 1         # whole chip, every output vs the Python model
```
Needs Python 3 and Icarus Verilog. Lab flow (Genus, gate-level simulation, Innovus, packing the submission): [docs/lab_runbook.md](docs/lab_runbook.md). Design: [docs/spec.md](docs/spec.md).

| Folder | What is in it |
|---|---|
| `rtl/` | the chip: `mxattn_top` (top), `ctrl_fsm`, `score_buf`, `mx_dot_unit`, `score_conv`, `softermax_engine`, `exp2q`, `recip_div`; `softermax.v` is the plain-softmax baseline |
| `tb/` | self-checking testbenches and run scripts, including `run_gate.sh` for the netlists |
| `model/` | bit-accurate Python models and vector generators |
| `syn/` | Genus scripts, constraints, `lab_paths.tcl` (the only file with lab paths) |
| `pnr/` | Innovus layout, checks and power scripts |
| `pack.sh` | builds the `Group_XX` submission zip |
