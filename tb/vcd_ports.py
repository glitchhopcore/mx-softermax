#!/usr/bin/env python3
"""
Keep only the chip's pins (in scope tb_mxattn_top.dut) from a VCD and drop
every other signal.

Why: Xcelium writes some gate-level netlist signals in a form GTKWave can't
parse ("$VAR parse error ... u_score_conv.align_76_22"). The waveform
screenshots only need the pins, so drop everything below the top level.
The original VCD is untouched (it is still the one used for power).

    python3 tb/vcd_ports.py pnr/outputs/mxattn_top_pnr.vcd build/pnr_pins.vcd
    gtkwave build/pnr_pins.vcd docs/waves.gtkw
"""
import re
import sys

KEEP = ["tb_mxattn_top", "dut"]          # the scope whose own $var lines are kept
PINS = {"clk", "rst_n", "in_valid", "in_ready", "in_data", "scale_in", "load_query",
        "row_last", "fmt_sel", "out_valid", "out_prob", "out_last",
        "flag_nan", "flag_sat", "flag_len"}
SCALAR = re.compile(r"[01xzXZ]")


def main(src, dst):
    keep_ids = set()
    scope = []
    n_in = n_out = 0
    with open(src, "r", errors="replace") as fi, open(dst, "w") as fo:
        # ---- header: copy scope structure down to the kept scope, its $vars only
        for line in fi:
            s = line.strip()
            if s.startswith("$enddefinitions"):
                fo.write(line)
                break
            if s.startswith("$scope"):
                t = s.split()
                scope.append(t[2] if len(t) > 2 else "?")
                if scope == KEEP[:len(scope)]:
                    fo.write(line)
                continue
            if s.startswith("$upscope"):
                if scope == KEEP[:len(scope)]:
                    fo.write(line)
                scope.pop()
                continue
            if s.startswith("$var"):
                n_in += 1
                t = s.split()
                base = t[4].lstrip("\\").split("[")[0] if len(t) > 4 else ""
                if scope == KEEP and base in PINS:
                    keep_ids.add(t[3])
                    fo.write(line)
                    n_out += 1
                continue
            if not scope:                    # $date, $version, $timescale, comments
                fo.write(line)
        # ---- value changes: keep times, keywords, and changes of kept signals
        in_comment = False
        pending_vec = None
        out = []
        for line in fi:
            for tok in line.split():
                if in_comment:
                    if tok == "$end":
                        in_comment = False
                    continue
                if tok == "$comment":
                    in_comment = True
                    continue
                if pending_vec is not None:
                    if tok in keep_ids:
                        out.append(pending_vec + " " + tok)
                    pending_vec = None
                    continue
                c = tok[0]
                if c == "#" and tok[1:].isdigit():
                    out.append(tok)
                elif c == "$":
                    out.append(tok)
                elif c in "bBrR":
                    pending_vec = tok
                elif SCALAR.match(c):
                    if tok[1:] in keep_ids:
                        out.append(tok)
            if len(out) > 4096:
                fo.write("\n".join(out) + "\n")
                out = []
        if out:
            fo.write("\n".join(out) + "\n")
    print(f"kept {n_out} of {n_in} signals (the pins in {'.'.join(KEEP)}) -> {dst}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
