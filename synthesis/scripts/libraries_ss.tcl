# ============================================================
# 1TOPS SoC - Worst-case synthesis libraries
# Process     : TSMC 28nm SSG
# Voltage     : 0.81 V
# Temperature : 125 C
# ============================================================

set HOME_DIR $::env(HOME)

# Standard-cell Liberty
set STD_LIB "$HOME_DIR/tsmc_nldm/TSMCHOME/digital/Front_End/timing_power_noise/NLDM/tcbn28hpcplusbwp30p140_180a/tcbn28hpcplusbwp30p140ssg0p81v125c.lib"

# 32 KB SRAM Liberty
set SRAM_LIB "$HOME_DIR/sram_32kb/ts1n28hpcphvtb8192x32m8swbaso_180a/NLDM/ts1n28hpcphvtb8192x32m8swbaso_180a_ssg0p81v125c.lib"

# 4 KB Boot ROM Liberty
set ROM_LIB "$HOME_DIR/rom_4kb_soc/ts3n28hpcpa1024x32m16fbs_130a/NLDM/ts3n28hpcpa1024x32m16fbs_130a_ssg0p81v125c.lib"

# Allow users to override library paths without editing this script
if {[info exists ::env(STD_LIB)]} {
    set STD_LIB $::env(STD_LIB)
}

if {[info exists ::env(SRAM_LIB)]} {
    set SRAM_LIB $::env(SRAM_LIB)
}

if {[info exists ::env(ROM_LIB)]} {
    set ROM_LIB $::env(ROM_LIB)
}

set LIB_FILES [list $STD_LIB $SRAM_LIB $ROM_LIB]

# Verify that every library exists and is readable
foreach lib $LIB_FILES {
    if {![file isfile $lib] || ![file readable $lib]} {
        error "ERROR: Library missing or unreadable: $lib"
    }
    puts "INFO: Library verified: $lib"
}

puts "INFO: All SS corner libraries verified."
