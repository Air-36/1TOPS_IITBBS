# ============================================================
# 1TOPS SoC - Best-case (fast) corner synthesis libraries
# Process     : TSMC 28nm FFG
# Voltage     : 0.99 V (core) / 1.98 V (I/O)
# Temperature : 0 C
# ============================================================

# Standard-cell Liberty
set STD_LIB "/pdks/tsmc28/Standard_Cell/core_cell_library/gate_length_30nm/9-track/tcbn28hpcplusbwp30p140_190a/TSMCHOME/digital/Front_End/timing_power_noise/NLDM/tcbn28hpcplusbwp30p140_180a/tcbn28hpcplusbwp30p140ffg0p99v0c.lib"

# 32 KB SRAM Liberty (read only permission; anyone in server can use)
set SRAM_LIB "/home/23EC01043/sram_32kb/ts1n28hpcphvtb8192x32m8swbaso_180a/NLDM/ts1n28hpcphvtb8192x32m8swbaso_180a_ffg0p99v0c.lib"

# 4 KB Boot ROM Liberty (read only permission; anyone in server can use)
set ROM_LIB "/home/23EC01043/rom_4kb_soc/ts3n28hpcpa1024x32m16fbs_130a/NLDM/ts3n28hpcpa1024x32m16fbs_130a_ffg0p99v0c.lib"

# 1.8V Standard I/O Pad Liberty
set IO_LIB "/pdks/tsmc28/Standard_IO/tphn28hpcpgv18_170d/TSMCHOME/digital/Front_End/timing_power_noise/NLDM/tphn28hpcpgv18_170a/tphn28hpcpgv18ffg0p99v1p98v0c.lib"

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

if {[info exists ::env(IO_LIB)]} {
    set IO_LIB $::env(IO_LIB)
}

set LIB_FILES [list $STD_LIB $SRAM_LIB $ROM_LIB $IO_LIB]

# Verify that every library exists and is readable
foreach lib $LIB_FILES {
    if {![file isfile $lib] || ![file readable $lib]} {
        error "ERROR: Library missing or unreadable: $lib"
    }
    puts "INFO: Library verified: $lib"
}

puts "INFO: All FF corner libraries verified."
