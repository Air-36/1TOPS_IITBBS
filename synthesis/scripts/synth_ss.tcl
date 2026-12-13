# ============================================================
# 1TOPS RISC-V SoC - Cadence Genus Synthesis
# Technology : TSMC 28nm
# Corner     : SS, 0.81V, 125C
# Frequency  : 100 MHz
# ============================================================

set TOP riscv_soc_ahb

set ROOT [file normalize [file join [file dirname [info script]] ..]]
cd $ROOT

# ------------------------------------------------------------
# 1. Create separate output directory for each run
# ------------------------------------------------------------

set RUN_ID [clock format [clock seconds] -format "%Y%m%d_%H%M%S"]
set FREQ_MHZ 100

if {[info exists ::env(FREQ_MHZ)]} {
    set FREQ_MHZ $::env(FREQ_MHZ)
}

if {![regexp {^[0-9]+([.][0-9]+)?$} $FREQ_MHZ] || $FREQ_MHZ <= 0} {
    error "FREQ_MHZ must be a positive number"
}

set OUT_DIR "$ROOT/runs/ss_${FREQ_MHZ}MHz_$RUN_ID"

file mkdir $OUT_DIR
file mkdir $OUT_DIR/reports
file mkdir $OUT_DIR/netlist

puts "INFO: Output directory: $OUT_DIR"

# ------------------------------------------------------------
# 2. Load SS technology and memory libraries
# ------------------------------------------------------------

source scripts/libraries_ss.tcl

set_db library $LIB_FILES

# ------------------------------------------------------------
# 3. Read RTL file list
# ------------------------------------------------------------

set RTL_FILES {}
set INC_DIRS {}

set fp [open rtl_files_asic.f r]

while {[gets $fp line] >= 0} {

    set line [string trim $line]

    if {$line eq ""} {
        continue
    }

    if {[string match "#*" $line] ||
        [string match "//*" $line]} {
        continue
    }

    if {[string match "+incdir+*" $line]} {
        lappend INC_DIRS \
            [file normalize [string range $line 8 end]]
        continue
    }

    if {[regexp {\.(v|sv)$} $line]} {

        set rtl [file normalize $line]

        if {![file exists $rtl]} {
            error "Missing RTL file: $rtl"
        }

        lappend RTL_FILES $rtl
    }
}

close $fp

set_db init_hdl_search_path $INC_DIRS

puts "INFO: RTL file count = [llength $RTL_FILES]"

read_hdl -sv -define SYNTHESIS $RTL_FILES

# ------------------------------------------------------------
# 4. Elaborate the complete SoC
# ------------------------------------------------------------

elaborate $TOP

check_design -unresolved \
    > $OUT_DIR/reports/elaboration_check.rpt

# ------------------------------------------------------------
# 5. Apply timing constraints
# ------------------------------------------------------------

read_sdc constraints/soc.sdc

# ------------------------------------------------------------
# 6. Synthesis effort settings
# ------------------------------------------------------------

set_db syn_generic_effort high
set_db syn_map_effort high
set_db syn_opt_effort high

# ------------------------------------------------------------
# 7. Generic synthesis
# ------------------------------------------------------------

puts "INFO: Starting generic synthesis"

syn_generic

report_area \
    > $OUT_DIR/reports/generic_area.rpt

# ------------------------------------------------------------
# 8. Technology mapping
# ------------------------------------------------------------

puts "INFO: Starting technology mapping"

syn_map

report_area \
    > $OUT_DIR/reports/mapped_area.rpt

# ------------------------------------------------------------
# 9. Final optimization
# ------------------------------------------------------------

puts "INFO: Starting final optimization"

syn_opt

# ------------------------------------------------------------
# 10. Generate final reports
# ------------------------------------------------------------

report_area \
    > $OUT_DIR/reports/area.rpt

report_area -depth 100 \
    > $OUT_DIR/reports/area_hierarchy.rpt

report_power \
    > $OUT_DIR/reports/power.rpt

report_timing \
    > $OUT_DIR/reports/timing.rpt

report_qor \
    > $OUT_DIR/reports/qor.rpt

report_gates \
    > $OUT_DIR/reports/gates.rpt

check_design \
    > $OUT_DIR/reports/final_design_check.rpt

# ------------------------------------------------------------
# 11. Export synthesized design
# ------------------------------------------------------------

write_hdl \
    > $OUT_DIR/netlist/soc_synth.v

write_sdc \
    > $OUT_DIR/netlist/soc_synth.sdc

puts "INFO: Synthesis flow completed."
puts "INFO: All results saved in $OUT_DIR"

exit
