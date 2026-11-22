#!/usr/bin/env bash
# Unit tests for the Softermax engine: model tests, exhaustive exp2q and
# divider checks, then row-level tests of the whole engine.
# Run from the repo root:  bash tb/run_softermax.sh [seed]
set -euo pipefail

SEED="${1:-1}"
mkdir -p build

python3 model/test_softermax.py
python3 model/gen_softermax_vectors.py --seed "$SEED"

iverilog -g2005 -Wall -s tb_softermax_units -o build/tb_softermax_units.vvp \
    tb/tb_softermax_units.v rtl/exp2q.v rtl/recip_div.v
vvp -n build/tb_softermax_units.vvp

iverilog -g2005 -Wall -I vectors -s tb_softermax_engine -o build/tb_softermax_engine.vvp \
    tb/tb_softermax_engine.v rtl/softermax_engine.v rtl/exp2q.v rtl/recip_div.v
vvp -n build/tb_softermax_engine.vvp +seed="$SEED"
