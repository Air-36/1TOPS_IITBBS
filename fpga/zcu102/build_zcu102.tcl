# ==============================================================================
# build_zcu102.tcl
# Vivado build for the 1TOPS SoC on the AMD ZCU102 (xczu9eg-ffvb1156-2-e).
# PL-only design (no Zynq PS block).
#
# RTL sources are read from the repository-root filelist.f. That file may
# recursively include other filelists using -f (for example, the RConvCoTM
# accelerator filelist). The ZCU102 board wrapper is added separately.
#
# Usage (normally via the Makefile in this folder, on the server that has Vivado):
#   make build_fpga
#   or: mkdir -p build && cd build && vivado -mode batch -source ../build_zcu102.tcl
#
# Environment (all optional):
#   FPGA_PART         default xczu9eg-ffvb1156-2-e (makefile.targets, FPGA=zcu102)
#   CLK_SRC           CLK125 (default, 125 MHz LVDS_25 on G21/F21) or SI570 (300 MHz on AL8/AL7)
#   ENABLE_ILA        default 1 (ILA on SPI/UART/PC/status; probes in output/*.ltx)
#   JOBS              default 8
#   ALLOW_TIMING_FAIL default 0 (1 = keep the bitstream even with negative slack)
#   ACCEL_CLAUSEN     default 140: rconvcotm clause columns (top generic ACCEL_MAX_CLAUSEN). 140 needs
#                     ~260 k LUTs and does NOT fit the xczu9eg (274 k LUTs incl. the SoC); a smaller value
#                     builds an accelerator with the same registers / bus behaviour but fewer clauses
#
# Inputs:
#   ../../filelist.f                Master RTL filelist (repository root)
#   constrs/dsp_mapping.xdc         USE_DSP constraint for class_sum_argmax
#
# Outputs (output/): tops_soc_zcu102.bit, tops_soc_zcu102.ltx (ILA),
#                    utilization.rpt, utilization_synth.rpt, timing_summary.rpt
# ==============================================================================

proc env_or {name default} {
  if {[info exists ::env($name)] && $::env($name) ne ""} { return $::env($name) }
  return $default
}

# Resolve a filelist entry. The repository-root-relative form is preferred,
# matching the paths used in the current filelist.f and rconvcotm/Flist/rtl.f.
# A path relative to the containing filelist is accepted as a fallback.
proc resolve_flist_entry {entry repo_root list_dir} {
  set entry [string trim $entry]
  set entry [string trim $entry "\"'"]

  if {$entry eq ""} {
    error "Empty path encountered in RTL filelist"
  }

  if {[file pathtype $entry] eq "absolute"} {
    set candidate [file normalize $entry]
  } else {
    set candidate [file normalize [file join $repo_root $entry]]
    if {![file exists $candidate]} {
      set candidate [file normalize [file join $list_dir $entry]]
    }
  }

  if {![file exists $candidate]} {
    error "Filelist entry does not exist: '$entry' (checked repository root and filelist directory; if inside rconvcotm/, run 'git submodule update --init rconvcotm')"
  }

  return $candidate
}

# Parse a Vivado/Questa-style filelist containing the syntax used by this repo:
#   +incdir+<directory>[+<directory>...]
#   -f <nested-filelist>
#   <RTL source path>
# Paths in the current repository filelists are repository-root-relative.
# Returns a dict with keys: files and include_dirs.
proc parse_rtl_filelist {flist repo_root {include_stack {}}} {
  set flist [file normalize $flist]

  if {[lsearch -exact $include_stack $flist] >= 0} {
    error "Recursive filelist inclusion detected: $flist"
  }
  lappend include_stack $flist

  if {![file exists $flist]} {
    error "RTL filelist not found: $flist"
  }

  set files {}
  set include_dirs {}
  set list_dir [file dirname $flist]
  set fh [open $flist r]

  while {[gets $fh raw_line] >= 0} {
    set line [string trim $raw_line]

    # Remove the comment styles present in the repository filelists.
    regsub {//.*$} $line "" line
    regsub {#.*$} $line "" line
    set line [string trim $line]

    if {$line eq ""} {
      continue
    }

    # Include directories. Multiple directories may be separated by '+'.
    if {[regexp {^\+incdir\+(.+)$} $line -> inc_text]} {
      foreach inc [split $inc_text "+"] {
        set inc [string trim $inc]
        set inc [string trim $inc "\"'"]
        if {$inc eq ""} {
          continue
        }
        set inc_path [resolve_flist_entry $inc $repo_root $list_dir]
        if {![file isdirectory $inc_path]} {
          close $fh
          error "Include path is not a directory: $inc_path"
        }
        lappend include_dirs $inc_path
      }
      continue
    }

    # Nested filelist. In this repository, nested filelist paths are rooted
    # at the repository root (same convention as RTL source paths).
    if {[regexp {^-f[ \t]+(.+)$} $line -> nested_name]} {
      set nested_path [resolve_flist_entry $nested_name $repo_root $list_dir]
      if {[file isdirectory $nested_path]} {
        close $fh
        error "Nested filelist entry is a directory, not a file: $nested_path"
      }
      set nested_result [parse_rtl_filelist $nested_path $repo_root $include_stack]
      set files [concat $files [dict get $nested_result files]]
      set include_dirs [concat $include_dirs [dict get $nested_result include_dirs]]
      continue
    }

    # Fail explicitly on options this parser does not implement.
    if {[string index $line 0] eq "+" || [string index $line 0] eq "-"} {
      close $fh
      error "Unsupported RTL filelist directive '$line' in $flist"
    }

    set src_path [resolve_flist_entry $line $repo_root $list_dir]
    if {[file isdirectory $src_path]} {
      close $fh
      error "RTL filelist source entry is a directory: $src_path"
    }

    set ext [string tolower [file extension $src_path]]
    if {$ext eq ".v" || $ext eq ".sv"} {
      lappend files $src_path
    } elseif {$ext eq ".vh" || $ext eq ".svh"} {
      lappend include_dirs [file dirname $src_path]
    } else {
      close $fh
      error "Unsupported source extension '$ext' for filelist entry: $src_path"
    }
  }

  close $fh

  return [dict create \
    files [lsort -unique $files] \
    include_dirs [lsort -unique $include_dirs]]
}

# ----------------------------------------------------------------------------
# Project configuration
# ----------------------------------------------------------------------------
set script_dir   [file dirname [file normalize [info script]]]
set repo_root    [file normalize [file join $script_dir ".." ".."]]
set source_dir   [file join $repo_root "source"]
set master_flist [file join $repo_root "filelist.f"]
set top_dir      [file normalize [file join $script_dir "top"]]
set constr_dir   [file normalize [file join $script_dir "constrs"]]
set build_dir    [file normalize [file join $script_dir "build"]]
set out_dir      [file normalize [file join $script_dir "output"]]
set proj_name    "tops_soc_zcu102"
set proj_dir     [file join $build_dir "vivado_project"]
set top_name     "tops_soc_zcu102_top"

set part_num   [env_or FPGA_PART         "xczu9eg-ffvb1156-2-e"]
set clk_src    [string toupper [env_or CLK_SRC "CLK125"]]
set enable_ila [env_or ENABLE_ILA        1]
set jobs       [env_or JOBS              8]
set allow_tf   [env_or ALLOW_TIMING_FAIL 0]
set accel_cl   [env_or ACCEL_CLAUSEN     140]

if {$clk_src ni {CLK125 SI570}} {
  error "CLK_SRC must be CLK125 or SI570 (got $clk_src)"
}
if {![file exists $master_flist]} {
  error "Master RTL filelist not found: $master_flist"
}
if {![file exists [file join $top_dir "tops_soc_zcu102_top.sv"]]} {
  error "ZCU102 top-level wrapper not found: [file join $top_dir tops_soc_zcu102_top.sv]"
}

puts "=========================================================================="
puts "Building 1TOPS SoC for ZCU102"
puts "  Part       : $part_num"
puts "  Clock      : $clk_src -> MMCM -> 100 MHz"
puts "  ILA        : $enable_ila"
puts "  Accel      : rconvcotm, ACCEL_MAX_CLAUSEN = $accel_cl"
puts "  Repository : $repo_root"
puts "  Filelist   : $master_flist"
puts "  Project    : $proj_dir"
puts "=========================================================================="

file mkdir $build_dir
file mkdir $out_dir
if {[llength [get_projects -quiet]] > 0} {
  close_project
}
if {[file exists $proj_dir]} {
  file delete -force $proj_dir
}

# 1. Project
create_project $proj_name $proj_dir -part $part_num -force

# 2. RTL: recursively read the repository master filelist, then add the
#    ZCU102-specific top-level wrapper separately.
set parsed_flist [parse_rtl_filelist $master_flist $repo_root]
set rtl_files [dict get $parsed_flist files]
set inc_dirs [dict get $parsed_flist include_dirs]
lappend inc_dirs $top_dir
set inc_dirs [lsort -unique $inc_dirs]

if {[llength $rtl_files] == 0} {
  error "No Verilog/SystemVerilog RTL files found in $master_flist"
}

puts "RTL source files found: [llength $rtl_files]"
puts "Include directories found: [llength $inc_dirs]"
foreach f $rtl_files {
  puts "  RTL: $f"
}

set_property include_dirs $inc_dirs [get_filesets sources_1]
add_files -norecurse -fileset sources_1 {*}$rtl_files
add_files -norecurse -fileset sources_1 [file join $top_dir "tops_soc_zcu102_top.sv"]

# Explicitly mark SystemVerilog files as SystemVerilog.
set sv_files [get_files -of_objects [get_filesets sources_1] -filter {NAME =~ "*.sv"}]
if {[llength $sv_files] > 0} {
  set_property file_type {SystemVerilog} $sv_files
}

# 3. Verilog defines & top-level generics
set defines {}
if {$clk_src eq "SI570"} {
  lappend defines ZCU102_CLK_SI570
}
if {$enable_ila} {
  lappend defines ZCU102_ILA
}
if {[llength $defines] > 0} {
  set_property verilog_define $defines [get_filesets sources_1]
}
set_property generic "ACCEL_MAX_CLAUSEN=$accel_cl" [get_filesets sources_1]

# 4. Optional ILA (SPI + UART lines, PC, status), viewed from Vivado over hw_server
if {$enable_ila} {
  create_ip -name ila -vendor xilinx.com -library ip -module_name ila_boot
  set_property -dict [list \
    CONFIG.C_NUM_OF_PROBES {3} \
    CONFIG.C_PROBE0_WIDTH {8} \
    CONFIG.C_PROBE1_WIDTH {32} \
    CONFIG.C_PROBE2_WIDTH {8} \
    CONFIG.C_DATA_DEPTH {8192} \
  ] [get_ips ila_boot]
  generate_target all [get_files ila_boot.xci]
}

# 5. Constraints: board pins (UG1182), selected clock, timing, DSP mapping
set pin_xdc    [file join $constr_dir "zcu102_pinmap.xdc"]
set timing_xdc [file join $constr_dir "zcu102_timing.xdc"]
set dsp_xdc    [file join $constr_dir "dsp_mapping.xdc"]

foreach xdc_file [list $pin_xdc $timing_xdc $dsp_xdc] {
  if {![file exists $xdc_file]} {
    error "Required XDC file not found: $xdc_file"
  }
}

if {$clk_src eq "SI570"} {
  set clock_xdc [file join $constr_dir "zcu102_si570.xdc"]
} else {
  set clock_xdc [file join $constr_dir "zcu102_clk125.xdc"]
}
if {![file exists $clock_xdc]} {
  error "Selected clock XDC file not found: $clock_xdc"
}

add_files -fileset constrs_1 -norecurse $pin_xdc
add_files -fileset constrs_1 -norecurse $clock_xdc
add_files -fileset constrs_1 -norecurse $timing_xdc
set dsp_xdc_obj [add_files -fileset constrs_1 -norecurse $dsp_xdc]

# USE_DSP is a synthesis directive; do not re-read this XDC during implementation.
set_property USED_IN_SYNTHESIS true $dsp_xdc_obj
set_property USED_IN_IMPLEMENTATION false $dsp_xdc_obj

set_property top $top_name [get_filesets sources_1]
update_compile_order -fileset sources_1
catch {set_property auto_incremental_checkpoint 0 [get_runs synth_1]}
catch {set_property auto_incremental_checkpoint 0 [get_runs impl_1]}

# 6. Synthesis, implementation, bitstream
proc check_run {run} {
  set progress [get_property PROGRESS [get_runs $run]]
  set status   [get_property STATUS   [get_runs $run]]
  puts "$run: $status ($progress)"
  if {$progress ne "100%" || [string match "*ERROR*" $status] || [string match "*failed*" $status]} {
    error "$run did not complete: $status"
  }
}

launch_runs synth_1 -jobs $jobs
wait_on_run synth_1
check_run synth_1

# Save synthesis utilization before implementation. This report is still
# available even if placement/implementation later fails due to over-utilization.
open_run synth_1
report_utilization -hierarchical -file [file join $out_dir "utilization_synth.rpt"]
close_design

launch_runs impl_1 -to_step write_bitstream -jobs $jobs
wait_on_run impl_1
check_run impl_1

# 7. Reports, timing check, outputs
open_run impl_1
report_timing_summary -file [file join $out_dir "timing_summary.rpt"]
report_utilization    -hierarchical -file [file join $out_dir "utilization.rpt"]
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "Timing: WNS = $wns ns, WHS = $whs ns"
if {($wns ne "" && $wns < 0) || ($whs ne "" && $whs < 0)} {
  if {$allow_tf} {
    puts "WARNING: timing NOT met (WNS $wns, WHS $whs); continuing because ALLOW_TIMING_FAIL=1"
  } else {
    error "Timing NOT met (WNS $wns, WHS $whs). See output/timing_summary.rpt (ALLOW_TIMING_FAIL=1 to override)."
  }
}

set impl_dir [get_property DIRECTORY [get_runs impl_1]]
file copy -force [file join $impl_dir "${top_name}.bit"] [file join $out_dir "${proj_name}.bit"]
if {$enable_ila} {
  write_debug_probes -force [file join $out_dir "${proj_name}.ltx"]
}

puts "=========================================================================="
puts "ZCU102 build complete. Outputs in $out_dir:"
foreach f [lsort [glob -nocomplain -directory $out_dir *]] {
  puts "  [file tail $f]"
}
puts "Program the board through hw_server:  make stream_remote"
puts "=========================================================================="
