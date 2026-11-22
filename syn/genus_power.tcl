# Post-synthesis power from real switching activity (the VCD of one row).
# Run from syn/ after genus.tcl and after  bash tb/run_gate.sh syn  (from the repo root):
#   genus -files genus_power.tcl -log logs/genus_power
# Writes reports/mxattn_top_power_vcd.rpt. genus.tcl's reports/mxattn_top_power.rpt
# is the same netlist with default (statistical) activity; the report quotes both.

source lab_paths.tcl
set TOP mxattn_top
set VCD outputs/${TOP}_syn.vcd

set_db init_lib_search_path $LIB_DIR
read_libs $LIB_FILES
read_netlist outputs/${TOP}_netlist.v
read_sdc constraints.sdc

# the bench instantiates the chip as tb_mxattn_top.dut; tools differ on / or .
if {[catch {read_vcd -static -vcd_scope tb_mxattn_top/dut $VCD} msg]} {
    puts "read_vcd with / failed ($msg), trying ."
    read_vcd -static -vcd_scope tb_mxattn_top.dut $VCD
}
report_power > reports/${TOP}_power_vcd.rpt
puts "Done: reports/${TOP}_power_vcd.rpt"
