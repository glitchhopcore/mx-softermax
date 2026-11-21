#!/usr/bin/env bash
# Generate vectors, then simulate mx_dot_unit with Icarus Verilog.
# Run from the repo root:  bash tb/run_mx_dot.sh [seed]
set -euo pipefail

SEED="${1:-1}"
mkdir -p build

python3 model/test_mx_dot.py
python3 model/gen_mx_dot_vectors.py --seed "$SEED"

iverilog -g2005 -Wall -I vectors -s tb_mx_dot_unit -o build/tb_mx_dot_unit.vvp \
    tb/tb_mx_dot_unit.v rtl/mx_dot_unit.v rtl/score_conv.v
vvp -n build/tb_mx_dot_unit.vvp
