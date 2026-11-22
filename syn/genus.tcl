# Cadence Genus synthesis at 200 MHz.
# Run from the syn/ folder:   genus -files genus.tcl -log logs/genus
# Reports go to syn/reports/, the netlist, SDC and SDF to syn/outputs/ (never committed).

# ---- edit these three lines -------------------------------------------------
set TOP       mx_dot_unit                       ;# mx_dot_unit, softermax_engine, mxattn_top, or softermax (baseline)
set LIB_DIR   /path/to/your/65nm/stdcell/lib    ;# your lab's library folder
set LIB_FILES {typical.lib}                     ;# the typical-corner .lib file name
# -----------------------------------------------------------------------------

set SRCS(mx_dot_unit)      {mx_dot_unit.v score_conv.v}
set SRCS(softermax_engine) {softermax_engine.v exp2q.v recip_div.v}
set SRCS(mxattn_top)       {mxattn_top.v ctrl_fsm.v score_buf.v mx_dot_unit.v score_conv.v softermax_engine.v exp2q.v recip_div.v}
set SRCS(softermax)        {softermax.v}        ;# Rohith's plain three-pass softmax: the report's baseline (SystemVerilog)

file mkdir reports outputs logs

set_db init_lib_search_path $LIB_DIR
set_db init_hdl_search_path ../rtl
read_libs $LIB_FILES
if {$TOP eq "softermax"} { read_hdl -sv $SRCS($TOP) } else { read_hdl $SRCS($TOP) }
elaborate $TOP
check_design -unresolved
read_sdc constraints.sdc

set_db syn_generic_effort medium
set_db syn_map_effort     medium
set_db syn_opt_effort     medium
syn_generic
syn_map
syn_opt

report_timing          > reports/${TOP}_timing.rpt
report_qor             > reports/${TOP}_qor.rpt
report_area            > reports/${TOP}_area.rpt
report_gates           > reports/${TOP}_gates.rpt
report_power           > reports/${TOP}_power.rpt
check_design -all      > reports/${TOP}_check.rpt
check_timing_intent    > reports/${TOP}_intent.rpt

write_hdl              > outputs/${TOP}_netlist.v
write_sdc              > outputs/${TOP}.sdc
write_sdf -timescale ns > outputs/${TOP}.sdf

puts "Done. Slack: reports/${TOP}_timing.rpt   Summary: reports/${TOP}_qor.rpt"
