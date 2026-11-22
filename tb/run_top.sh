#!/usr/bin/env bash
# Generate vectors, then simulate the whole core with Icarus Verilog.
# Run from the repo root:  bash tb/run_top.sh [seed]
# Uses the test stub engine until rtl/softermax_engine.v exists; then it
# switches to the real engine and checks probabilities bit for bit.
set -euo pipefail

SEED="${1:-1}"
mkdir -p build

python3 model/test_softermax.py
python3 model/gen_top_vectors.py --seed "$SEED"

RTL="rtl/mxattn_top.v rtl/ctrl_fsm.v rtl/score_buf.v rtl/mx_dot_unit.v rtl/score_conv.v"
if [ -f rtl/softermax_engine.v ]; then
    ENGINE="rtl/softermax_engine.v rtl/exp2q.v rtl/recip_div.v"; DEFS="-DFULL"; echo "engine: rtl/softermax_engine.v (full check)"
else
    ENGINE="tb/softermax_engine_stub.v"; DEFS=""; echo "engine: test stub (checks data movement, not probabilities)"
fi

iverilog -g2005 -Wall $DEFS -I vectors -s tb_mxattn_top -o build/tb_mxattn_top.vvp \
    tb/tb_mxattn_top.v $RTL $ENGINE
vvp -n build/tb_mxattn_top.vvp +seed="$SEED"
