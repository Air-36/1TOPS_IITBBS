# ============================================================
# 1TOPS RISC-V SoC - Cadence Genus Synthesis
# Technology : TSMC 28nm
# Corner     : SS, 0.81V, 125C
# Frequency  : 400 MHz
# ============================================================

set TOP riscv_soc_chip

set ROOT [file normalize [file join [file dirname [info script]] ..]]
cd $ROOT

# ------------------------------------------------------------
# 1. Create separate output directory for each run
# ------------------------------------------------------------

set RUN_ID [clock format [clock seconds] -format "%Y%m%d_%H%M%S"]
set FREQ_MHZ 400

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

set REPO_ROOT [file normalize [file join $ROOT ../..]]
set RTL_FILES {}
set INC_DIRS {}
array set SEEN_BASENAME {}

proc resolve_flist_path {raw base_dir repo_root} {
    set p1 [file normalize [file join $base_dir $raw]]
    if {[file exists $p1]} {
        return $p1
    }
    set p2 [file normalize [file join $repo_root $raw]]
    if {[file exists $p2]} {
        return $p2
    }
    return $p1
}

proc parse_flist {flist_path repo_root rtl_var inc_var seen_var} {
    upvar 1 $rtl_var rtl_files
    upvar 1 $inc_var inc_dirs
    upvar 1 $seen_var seen_base

    set flist_abs [file normalize $flist_path]
    if {![file exists $flist_abs]} {
        error "Missing filelist: $flist_abs"
    }
    set base_dir [file dirname $flist_abs]
    set fp [open $flist_abs r]

    while {[gets $fp line] >= 0} {
        set line [string trim $line]
        if {$line eq "" || [string match "#*" $line] || [string match "//*" $line]} {
            continue
        }
        if {[regexp {^-f\s+(.+)$} $line -> subfile]} {
            set sub_abs [resolve_flist_path [string trim $subfile] $base_dir $repo_root]
            parse_flist $sub_abs $repo_root rtl_files inc_dirs seen_base
            continue
        }
        if {[string match "+incdir+*" $line]} {
            set raw_dir [string range $line 8 end]
            set inc_abs [resolve_flist_path $raw_dir $base_dir $repo_root]
            if {[lsearch -exact $inc_dirs $inc_abs] < 0} {
                lappend inc_dirs $inc_abs
            }
            continue
        }
        if {[regexp {\.(v|sv)$} $line]} {
            set rtl [resolve_flist_path $line $base_dir $repo_root]
            if {![file exists $rtl]} {
                error "Missing RTL file: $rtl"
            }
            set bname [file tail $rtl]
            if {[info exists seen_base($bname)]} {
                puts "INFO: Skipping overridden RTL file: $rtl (using $seen_base($bname))"
                continue
            }
            set seen_base($bname) $rtl
            lappend rtl_files $rtl
        }
    }
    close $fp
}

parse_flist rtl_files_asic.f $REPO_ROOT RTL_FILES INC_DIRS SEEN_BASENAME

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
# 5b. DFT & IEEE 1149.1 Boundary-Scan Setup
# ------------------------------------------------------------

set_db dft_scan_style muxed_scan
set_db dft_prefix DFT_

define_test_clock -name clk -domain clk [get_ports clk]
define_shift_enable -name scan_en -active high [get_ports scan_enable]
define_test_mode -name test_mode -active high [get_ports test_mode]

# JTAG TAP ports for IEEE 1149.1 Boundary Scan
define_jtag_tap_port -type tck  -tck_period 100 tck
define_jtag_tap_port -type tms  tms
define_jtag_tap_port -type tdi  tdi
define_jtag_tap_port -type tdo  tdo
define_jtag_tap_port -type trst trst_n

# 4 parallel scan chains shared onto GPIO[3:0] (SDI) and GPIO[7:4] (SDO)
define_scan_chain -name chain0 -sdi [get_ports GPIO[0]] -sdo [get_ports GPIO[4]] -shared_in -shared_out
define_scan_chain -name chain1 -sdi [get_ports GPIO[1]] -sdo [get_ports GPIO[5]] -shared_in -shared_out
define_scan_chain -name chain2 -sdi [get_ports GPIO[2]] -sdo [get_ports GPIO[6]] -shared_in -shared_out
define_scan_chain -name chain3 -sdi [get_ports GPIO[3]] -sdo [get_ports GPIO[7]] -shared_in -shared_out

check_dft_rules > $OUT_DIR/reports/dft_rules.rpt

# ------------------------------------------------------------
# 6. Synthesis effort settings
# ------------------------------------------------------------

set_db syn_generic_effort high
set_db syn_map_effort high
set_db syn_opt_effort high

# Clock gating (gates >=8-bit register banks with ICGs; auto-wires scan_en to TE when DFT is enabled)
set_db lp_insert_clock_gating true
set_db design:$TOP .lp_clock_gating_min_flops 8
set_db design:$TOP .lp_clock_gating_test_signal scan_en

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
# 8b. Insert Boundary Scan & Connect Scan Chains
# ------------------------------------------------------------

insert_dft boundary_scan
set_db design:$TOP .dft_min_number_of_scan_chains 4
connect_scan_chains

report_scan_chains > $OUT_DIR/reports/scan_chains.rpt
check_dft_rules    > $OUT_DIR/reports/dft_rules_post_scan.rpt

# ------------------------------------------------------------
# 9. Final optimization
# ------------------------------------------------------------

puts "INFO: Starting final optimization"

syn_opt -incremental

# ------------------------------------------------------------
# 10. Generate final reports
# ------------------------------------------------------------

report_area \
    > $OUT_DIR/reports/area.rpt

report_area -depth 100 \
    > $OUT_DIR/reports/area_hierarchy.rpt

report_power \
    > $OUT_DIR/reports/power.rpt

report_timing -max_paths 10 \
    > $OUT_DIR/reports/timing.rpt

report_timing -to [get_cells -hier *u_sram] -max_paths 10 \
    > $OUT_DIR/reports/timing_sram.rpt

report_qor \
    > $OUT_DIR/reports/qor.rpt

report_gates \
    > $OUT_DIR/reports/gates.rpt

report_clock_gating \
    > $OUT_DIR/reports/clock_gating.rpt

check_design \
    > $OUT_DIR/reports/final_design_check.rpt

# ------------------------------------------------------------
# 11. Export synthesized design
# ------------------------------------------------------------

write_hdl \
    > $OUT_DIR/netlist/soc_synth.v

write_sdc \
    > $OUT_DIR/netlist/soc_synth.sdc

write_sdf \
    > $OUT_DIR/netlist/soc_synth.sdf

write_scandef \
    > $OUT_DIR/netlist/soc_synth.scandef

write_bsdl -directory $OUT_DIR/netlist -file soc_synth.bsdl

puts "INFO: Synthesis flow completed."
puts "INFO: All results saved in $OUT_DIR"

exit
