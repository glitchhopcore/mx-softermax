# One timing view for Innovus: typical library, typical RC, the 200 MHz constraints.
# Read by innovus.tcl through init_mmmc_file; paths come from ../syn/lab_paths.tcl.

source ../syn/lab_paths.tcl

set libs {}
foreach f $LIB_FILES { lappend libs [file join $LIB_DIR $f] }
create_library_set -name typ_libs -timing $libs

if {$QRC_FILE ne ""} {
    create_rc_corner -name typ_rc -qx_tech_file $QRC_FILE
} elseif {$CAP_TABLE ne ""} {
    create_rc_corner -name typ_rc -cap_table $CAP_TABLE
} else {
    create_rc_corner -name typ_rc                    ;# RC from the LEF only
}

create_delay_corner     -name typ_dc   -library_set typ_libs -rc_corner typ_rc
create_constraint_mode  -name func     -sdc_files {../syn/constraints.sdc}
create_analysis_view    -name typ_view -constraint_mode func -delay_corner typ_dc
set_analysis_view -setup {typ_view} -hold {typ_view}
