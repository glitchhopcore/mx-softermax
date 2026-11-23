# Lab library paths and names, shared by syn/genus.tcl, syn/genus_power.tcl,
# pnr/innovus.tcl and pnr/power_vcd.tcl. This is the only file to edit.
#
# Where to find each value: copy it from your assignment-3/4 scripts, or look
# in the lab's 65 nm library folder (usually lib/ or liberty/, lef/, and
# verilog/ next to each other; the tech LEF is often in a techfile/ or tf/ folder).

# ---- timing libraries (Genus and Innovus) -----------------------------------
set LIB_DIR    /vlsi/pdk/course_pdk/tsmc_gp_65_stdio/tcbn65gplus_200a/TSMCHOME/digital/Front_End/timing_power_noise/CCS/tcbn65gplus_200a
set LIB_FILES  {tcbn65gplustc_ccs.lib}

# ---- physical libraries (Innovus only) --------------------------------------
# tech LEF first, then the standard-cell LEF
set LEF_FILES  {/vlsi/pdk/course_pdk/tsmc_gp_65_stdio/tcbn65gplus_200a/TSMCHOME/digital/Back_End/lef/tcbn65gplus_200a/lef/tcbn65gplus_9lmT2.lef}
set CAP_TABLE  ""                                 			;# .captbl file, or leave "" ...
set QRC_FILE   ""                                 			;# ... and give the qrcTechFile instead (either one, or neither)
set SITE       core                               			;# placement site name: grep SITE in the cell LEF

# ---- power nets and cell power pins -----------------------------------------
set PWR_NET    VDD
set GND_NET    VSS
set PWR_PIN    VDD                                			;# power pin name on the cells (grep PIN in the cell LEF)
set GND_PIN    VSS

# ---- metal layers: names as in the tech LEF (M1..M9, or ME1..ME9, ...) -----
set RING_H     M7                                 			;# horizontal ring sides
set RING_V     M8                                 			;# vertical ring sides
set STRIPE_LAYER M8                               			;# vertical power stripes
set PIN_LAYER  M3                                 			;# signal pins on the left and right edges

# ---- special cells (leave "" if your library has none) ---------------------
set FILLER_CELLS {FILL1 FILL2 DCAP4 DCAP8 DCAP16 DCAP32 DCAP64}   	;# filler cell names (grep FILL in the cell LEF)
set TAP_CELL   ""                                 			;# well-tap cell, if the library needs them (e.g. TAPCELL)
set TIE_CELLS  ""                                 			;# {TIEHI TIELO} cell names, if any
set ANT_CELL   "ANTENNA"                                 		;# antenna diode cell, if any (e.g. ANTENNA)
set GDS_MAP    ""                                 			;# stream-out map file, only needed for a GDS

# ---- floorplan ---------------------------------------------------------------
set UTIL        0.65                              			;# target core utilization
set CORE_MARGIN 14                                			;# um between core and die edge (room for the rings)
