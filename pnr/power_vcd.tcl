# Post-route power from real switching activity (the VCD of one row).
# Run from pnr/ after innovus.tcl and after  bash tb/run_gate.sh pnr  (from the repo root):
#   innovus -log logs/power          then:   source power_vcd.tcl
# Writes reports/mxattn_top_power_vcd.rpt. innovus.tcl's reports/mxattn_top_power.rpt
# uses default activity; the report quotes both.

source ../syn/lab_paths.tcl
set TOP mxattn_top
set VCD outputs/${TOP}_pnr.vcd

restoreDesign outputs/${TOP}_final.enc.dat $TOP

# the bench instantiates the chip as tb_mxattn_top.dut; tools differ on / or .
if {[catch {read_activity_file -format VCD -scope tb_mxattn_top/dut $VCD} msg]} {
    puts "read_activity_file with / failed ($msg), trying ."
    read_activity_file -format VCD -scope tb_mxattn_top.dut $VCD
}
report_power -outfile reports/${TOP}_power_vcd.rpt
puts "Done: reports/${TOP}_power_vcd.rpt"
