# 1TOPS RISC-V SoC
# Default target frequency: 400 MHz
# Override using the FREQ_MHZ environment variable

set FREQ_MHZ 400.0

if {[info exists ::env(FREQ_MHZ)]} {
    set FREQ_MHZ $::env(FREQ_MHZ)
}

if {![string is double -strict $FREQ_MHZ] || $FREQ_MHZ <= 0} {
    error "FREQ_MHZ must be a positive number"
}

set CLK_PERIOD [expr {1000.0 / $FREQ_MHZ}]
set HALF_PERIOD [expr {$CLK_PERIOD / 2.0}]

puts "INFO: Target frequency = $FREQ_MHZ MHz"
puts "INFO: Clock period = $CLK_PERIOD ns"

# Clock constraints
create_clock -name clk -period $CLK_PERIOD     -waveform [list 0 $HALF_PERIOD] [get_ports clk]

set_clock_transition 0.1 [get_clocks clk]
set_clock_uncertainty -setup 0.1 [get_clocks clk]
set_clock_uncertainty -hold  0.05 [get_clocks clk]
set_clock_latency 0.05 [get_clocks clk]

# Enforce >=150 ps min-delay into SRAM macros to satisfy 100 ps SRAM hold in pre-P&R SDF GLS
set_min_delay 0.15 -from [get_clocks clk] -to [get_cells -hier *u_sram]

# JTAG TAP clock (10 MHz)
create_clock -name tck -period 100.0 -waveform {0 50.0} [get_ports tck]
set_clock_groups -asynchronous -group [get_clocks clk] -group [get_clocks tck]

# Input constraints
set all_in_no_clk [remove_from_collection [all_inputs] [get_ports {clk tck}]]

set_input_delay -max 1.0 -clock clk $all_in_no_clk
set_input_delay -min 0.0 -clock clk $all_in_no_clk

# Output constraints
set_output_delay -max 1.0 -clock clk [all_outputs]
set_output_delay -min 0.0 -clock clk [all_outputs]

# Electrical constraints
set_input_transition 0.1 $all_in_no_clk
set_load 0.01 [all_outputs]

# Functional mode case analysis (do not time scan-shift / ATPG bypass at 400 MHz)
set_case_analysis 0 [get_ports {test_mode scan_enable}]

# Static configuration & DFT pins
set_false_path -from [get_ports {dbg_sel test_mode scan_enable trst_n}]

# Asynchronous / low-speed board I/O pads (1.8V pad delay exceeds 2.5 ns at 400 MHz)
set_false_path -from [get_ports {reset MExtInt UARTSin uart_rx SPIIn ft1248_miso GPIO[*] ft1248_miosio[*]}]
set_false_path -to   [get_ports {UARTSout uart_tx SPIOut SPICS[*] SPICLK ft1248_clk ft1248_ss_n GPIO[*] ft1248_miosio[*]}]

