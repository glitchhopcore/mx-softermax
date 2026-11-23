# Cadence Innovus: the whole chip (mxattn_top) from the Genus netlist to a routed,
# checked layout at 200 MHz.
#
# Run from the pnr/ folder after synthesis (syn/outputs/mxattn_top_netlist.v must exist):
#   innovus -log logs/innovus          then at the innovus> prompt:   source innovus.tcl
# Leave the window open at the end for the layout screenshot.
#
# Writes
#   reports/   timing (setup and hold), area, gates, power, summary, placement check
#   verify/    DRC, antenna and connectivity reports (the Physical_Verification folder)
#   outputs/   routed netlist + SDF for gate-level simulation, DEF, saved design
# Library paths and cell names come from ../syn/lab_paths.tcl.

source ../syn/lab_paths.tcl
set TOP mxattn_top
file mkdir reports verify outputs logs
catch { setMultiCpuUsage -localCpu 4 }

proc step {name} { puts "\n==================== $name ====================\n" }
proc safely {name body} {           ;# a report that fails must not stop the flow
    if {[catch {uplevel 1 $body} msg]} { puts "WARNING: $name failed: $msg" }
}

# ---------------------------------------------------------------- 1. import
step "import netlist, LEF and timing views"
set init_verilog    ../syn/outputs/${TOP}_netlist.v
set init_top_cell   $TOP
set init_lef_file   $LEF_FILES
set init_mmmc_file  mmmc.tcl
set init_pwr_net    $PWR_NET
set init_gnd_net    $GND_NET
init_design
setDesignMode -process 65

# ---------------------------------------------------------------- 2. floorplan
step "floorplan: square core, ${UTIL} utilization"
floorPlan -site $SITE -r 1.0 $UTIL $CORE_MARGIN $CORE_MARGIN $CORE_MARGIN $CORE_MARGIN

# inputs on the left edge, outputs on the right
set ins {}; set outs {}
foreach t [dbGet top.terms] {
    set pname [lindex [dbGet $t.name] 0]
    if {[lindex [dbGet $t.direction] 0] eq "output"} { lappend outs $pname } else { lappend ins $pname }
}
setPinAssignMode -pinEditInBatch true
editPin -side Left  -layer $PIN_LAYER -spreadType side -fixOverlap 1 -pin $ins
editPin -side Right -layer $PIN_LAYER -spreadType side -fixOverlap 1 -pin $outs
setPinAssignMode -pinEditInBatch false
puts "pins: [llength $ins] inputs on the left, [llength $outs] outputs on the right"

# ---------------------------------------------------------------- 3. power
step "power: rings, stripes, cell rails"
globalNetConnect $PWR_NET -type pgpin -pin $PWR_PIN -inst * -override
globalNetConnect $GND_NET -type pgpin -pin $GND_PIN -inst * -override
globalNetConnect $PWR_NET -type tiehi
globalNetConnect $GND_NET -type tielo
addRing -nets [list $PWR_NET $GND_NET] -type core_rings -follow core -center 1 \
        -layer [list top $RING_H bottom $RING_H left $RING_V right $RING_V] \
        -width 2 -spacing 1
addStripe -nets [list $PWR_NET $GND_NET] -layer $STRIPE_LAYER -direction vertical \
          -width 1.5 -spacing 1 -set_to_set_distance 40 -start_from left -start_offset 20
sroute -connect {corePin} -nets [list $PWR_NET $GND_NET]
if {$TAP_CELL ne ""} { addWellTap -cell $TAP_CELL -cellInterval 30 -prefix WELLTAP }

# ---------------------------------------------------------------- 4. placement
step "placement and pre-CTS optimization"
setPlaceMode -timingDriven true -ignoreScan true
placeDesign
if {$TIE_CELLS ne ""} {
    setTieHiLoMode -cell $TIE_CELLS -maxFanout 8
    addTieHiLo -cell $TIE_CELLS -prefix TIE
}
optDesign -preCTS -outDir reports/opt_preCTS
refinePlace
safely "checkPlace" { checkPlace reports/${TOP}_place.rpt }

# ---------------------------------------------------------------- 5. clock tree
step "clock tree synthesis"
create_ccopt_clock_tree_spec
clock_opt_design
optDesign -postCTS       -outDir reports/opt_postCTS
optDesign -postCTS -hold -outDir reports/opt_postCTS

# ---------------------------------------------------------------- 6. routing
step "routing and post-route optimization"
setNanoRouteMode -routeWithTimingDriven true
setNanoRouteMode -drouteFixAntenna true
if {$ANT_CELL ne ""} {
    setNanoRouteMode -routeInsertAntennaDiode true -routeAntennaCellName $ANT_CELL
}
routeDesign -globalDetail
setAnalysisMode -analysisType onChipVariation -cppr both
optDesign -postRoute       -outDir reports/opt_postRoute
optDesign -postRoute -hold -outDir reports/opt_postRoute

# ---------------------------------------------------------------- 7. fillers
step "filler cells"
if {$FILLER_CELLS ne ""} { addFiller -cell $FILLER_CELLS -prefix FILLER }

# ---------------------------------------------------------------- 8. checks
step "physical verification: DRC, antenna, connectivity"
if {[catch { verify_drc -limit 10000 -report verify/${TOP}_drc.rpt } msg]} {
    puts "verify_drc not available ($msg), using verifyGeometry"
    verifyGeometry -report verify/${TOP}_drc.rpt
}
verifyProcessAntenna -report verify/${TOP}_antenna.rpt
verifyConnectivity -type all -error 10000 -report verify/${TOP}_connectivity.rpt

# ---------------------------------------------------------------- 9. reports
step "reports"
timeDesign -postRoute       -outDir reports/timing -prefix postRoute
timeDesign -postRoute -hold -outDir reports/timing -prefix postRoute
safely "setup paths" { report_timing -max_paths 10 > reports/${TOP}_timing_setup.rpt }
safely "hold paths"  { report_timing -early -max_paths 10 > reports/${TOP}_timing_hold.rpt }
safely "area"        { report_area > reports/${TOP}_area.rpt }
safely "gate count"  { reportGateCount -level 3 -outfile reports/${TOP}_gates.rpt }
safely "summary"     { summaryReport -noHtml -outfile reports/${TOP}_summary.rpt }
safely "power"       { report_power -outfile reports/${TOP}_power.rpt }

# ---------------------------------------------------------------- 10. outputs
step "outputs"
saveNetlist outputs/${TOP}_routed.v                          ;# for gate-level simulation
safely "PG netlist" { saveNetlist -includePowerGround outputs/${TOP}_routed_pg.v }
write_sdf outputs/${TOP}_routed.sdf
safely "DEF"        { defOut -floorplan -netlist -routing outputs/${TOP}.def }
if {$GDS_MAP ne ""} {
    safely "GDS" { streamOut outputs/${TOP}.gds -mapFile $GDS_MAP -libName DesignLib -units 2000 -mode ALL }
}
setStreamOutMode -snapToMGrid true
safely "GDS" { streamOut outputs/${TOP}.gds -structureName $TOP -mode ALL -outputMacros -merge /vlsi/pdk/course_pdk/tsmc_gp_65_stdio/tcbn65gplus_200a/TSMCHOME/digital/Back_End/gds/tcbn65gplus_140a/tcbn65gplus.gds }
saveDesign outputs/${TOP}_final.enc

safely "screenshot" { fit; dumpToGIF reports/${TOP}_layout.gif }

step "done"
puts "Check: reports/timing/ (setup and hold slack >= 0), verify/ (0 violations),"
puts "       reports/${TOP}_summary.rpt (area, density). Then from the repo root:"
puts "       bash tb/run_gate.sh pnr"
