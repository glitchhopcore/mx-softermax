#!/usr/bin/env bash
# Gate-level simulation of the whole core on a lab netlist.
#
#   bash tb/run_gate.sh syn    the Genus netlist   syn/outputs/mxattn_top_netlist.v (+ .sdf)
#   bash tb/run_gate.sh pnr    the routed netlist  pnr/outputs/mxattn_top_routed.v  (+ .sdf)
#
# Two simulations per stage, both with the cell and wire delays from the SDF:
#   1. full check  every output of every row against the Python model -> <stage>/outputs/gate_full.log
#   2. VCD         one 16-key row, for power and the report waveforms  -> <stage>/outputs/mxattn_top_<stage>.vcd
#
# Before running, point CELL_V at your lab's standard-cell Verilog model
# (the .v file with one module per cell, next to the .lib and .lef):
#   export CELL_V=/path/to/65nm/stdcell/verilog/<cells>.v
# Optional: SIM=xrun|iverilog (default: xrun if installed), SDF=0 (zero-delay
# run, to tell a timing problem from a logic problem), SEED=N.
set -euo pipefail

STAGE="${1:?usage: bash tb/run_gate.sh syn|pnr}"
: "${CELL_V:?set CELL_V to the standard-cell Verilog model file (see the top of this script)}"
SEED="${SEED:-1}"
USE_SDF="${SDF:-1}"
if [ -z "${SIM:-}" ]; then
    if command -v xrun >/dev/null 2>&1; then SIM=xrun; else SIM=iverilog; fi
fi

case "$STAGE" in
    syn) NET=syn/outputs/mxattn_top_netlist.v; SDFF=syn/outputs/mxattn_top.sdf;        OUT=syn/outputs ;;
    pnr) NET=pnr/outputs/mxattn_top_routed.v;  SDFF=pnr/outputs/mxattn_top_routed.sdf; OUT=pnr/outputs ;;
    *)   echo "usage: bash tb/run_gate.sh syn|pnr"; exit 1 ;;
esac
for f in "$NET" "$CELL_V"; do [ -f "$f" ] || { echo "missing: $f"; exit 1; }; done
if [ "$USE_SDF" = 1 ] && [ ! -f "$SDFF" ]; then echo "missing: $SDFF (or run with SDF=0)"; exit 1; fi

python3 model/gen_top_vectors.py --seed "$SEED" >/dev/null
VCDF="$OUT/mxattn_top_${STAGE}.vcd"
echo "stage $STAGE  netlist $NET  simulator $SIM  SDF $([ "$USE_SDF" = 1 ] && echo "$SDFF" || echo off)"

run() {   # $1 = log file, rest = extra defines
    local log="$1"; shift
    local defs=(+define+FULL)
    [ "$USE_SDF" = 1 ] && defs+=("+define+SDF=\"$SDFF\"")
    for d in "$@"; do defs+=("$d"); done
    if [ "$SIM" = xrun ]; then
        xrun -q -64bit -timescale 1ns/1ps -access +r -incdir vectors "${defs[@]}" \
             -top tb_mxattn_top tb/tb_mxattn_top.v "$NET" -v "$CELL_V" \
             +seed="$SEED" -l "$log" >/dev/null || true
    else
        local idefs=()
        for d in "${defs[@]}"; do idefs+=("-D${d#+define+}"); done
        mkdir -p build
        iverilog -g2005 -gspecify "${idefs[@]}" -I vectors -s tb_mxattn_top -o build/tb_gate.vvp \
                 tb/tb_mxattn_top.v "$NET" -l "$CELL_V"
        vvp -n build/tb_gate.vvp +seed="$SEED" > "$log" 2>&1 || true
    fi
    grep -E "^(PASS|FAIL|VCD)" "$log" || echo "no PASS/FAIL line: read $log"
    local tv; tv=$(grep -ci "timing violation\|setup.*violation\|hold.*violation" "$log" || true)
    echo "timing-check warnings: $tv"
}

echo "== 1. full check"
run "$OUT/gate_full.log"
echo "== 2. VCD of one row"
run "$OUT/gate_vcd.log" "+define+VCD=\"$VCDF\""
ls -la "$VCDF"
