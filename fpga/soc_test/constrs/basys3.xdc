##=============================================================================
## Basys 3 Master Constraints for 1TOPS SoC with Dual-Protocol Debug
## Target Device: xc7a35tcpg236-1
##=============================================================================

## 1. 100 MHz On-Board Oscillator
set_property PACKAGE_PIN W5 [get_ports clk]
set_property IOSTANDARD LVCMOS33 [get_ports clk]
create_clock -add -name sys_clk_pin -period 10.00 -waveform {0 5} [get_ports clk]

## 2. System Reset (Center Pushbutton btnC - Active High converted to rst_n)
set_property PACKAGE_PIN U18 [get_ports reset_btn]
set_property IOSTANDARD LVCMOS33 [get_ports reset_btn]

## 3. Protocol Selection Switch (Slide Switch SW0)
##    SW0 = 0 (Down) -> PMOD JA UART Active
##    SW0 = 1 (Up)   -> PMOD JB FT1248 Active
set_property PACKAGE_PIN V17 [get_ports dbg_sel]
set_property IOSTANDARD LVCMOS33 [get_ports dbg_sel]
set_property PULLDOWN TRUE [get_ports dbg_sel]

## 3.1 (Removed 2026-12-10, R12: the SoC has no boot-mode pin; SW1 / V16 is unused.)

## 4. Uncore Application 16550 UART on PMOD JA (Top Row)
## Pin 1 (J1) = UARTSin (Connect to external USB-UART Dongle TXD)
set_property PACKAGE_PIN J1 [get_ports UARTSin]
set_property IOSTANDARD LVCMOS33 [get_ports UARTSin]
set_property PULLUP TRUE [get_ports UARTSin]

## Pin 2 (L2) = UARTSout (Connect to external USB-UART Dongle RXD)
set_property PACKAGE_PIN L2 [get_ports UARTSout]
set_property IOSTANDARD LVCMOS33 [get_ports UARTSout]

## 4.1 16550 modem pins on the rest of PMOD JA (R13), all active low.
## Unconnected inputs read as before R13: CTS# asserted (pull-down), DSR#/DCD#/RI# inactive (pull-up).
## Pin 3 (J2) = UARTRTSb (out, RTS#)
set_property PACKAGE_PIN J2 [get_ports UARTRTSb]
set_property IOSTANDARD LVCMOS33 [get_ports UARTRTSb]
## Pin 4 (G2) = UARTCTSb (in, CTS#)
set_property PACKAGE_PIN G2 [get_ports UARTCTSb]
set_property IOSTANDARD LVCMOS33 [get_ports UARTCTSb]
set_property PULLDOWN TRUE [get_ports UARTCTSb]
## Pin 7 (H1) = UARTDTRb (out, DTR#)
set_property PACKAGE_PIN H1 [get_ports UARTDTRb]
set_property IOSTANDARD LVCMOS33 [get_ports UARTDTRb]
## Pin 8 (K2) = UARTDSRb (in, DSR#)
set_property PACKAGE_PIN K2 [get_ports UARTDSRb]
set_property IOSTANDARD LVCMOS33 [get_ports UARTDSRb]
set_property PULLUP TRUE [get_ports UARTDSRb]
## Pin 9 (H2) = UARTDCDb (in, DCD#)
set_property PACKAGE_PIN H2 [get_ports UARTDCDb]
set_property IOSTANDARD LVCMOS33 [get_ports UARTDCDb]
set_property PULLUP TRUE [get_ports UARTDCDb]
## Pin 10 (G3) = UARTRIb (in, RI#)
set_property PACKAGE_PIN G3 [get_ports UARTRIb]
set_property IOSTANDARD LVCMOS33 [get_ports UARTRIb]
set_property PULLUP TRUE [get_ports UARTRIb]

## 5. Dedicated FT1248 High-Speed Interface on PMOD JB (Top Row)
## Pin 1 (A14) = SCLK Clock Out
set_property PACKAGE_PIN A14 [get_ports ft1248_clk]
set_property IOSTANDARD LVCMOS33 [get_ports ft1248_clk]
set_property SLEW FAST [get_ports ft1248_clk]

## Pin 2 (A16) = SS# Slave Select Out
set_property PACKAGE_PIN A16 [get_ports ft1248_ss_n]
set_property IOSTANDARD LVCMOS33 [get_ports ft1248_ss_n]
set_property SLEW FAST [get_ports ft1248_ss_n]

## Pin 3 (B15) = MISO / RXF# In
set_property PACKAGE_PIN B15 [get_ports ft1248_miso]
set_property IOSTANDARD LVCMOS33 [get_ports ft1248_miso]
set_property PULLUP TRUE [get_ports ft1248_miso]

## Pin 4 (B16) = MIOSIO Bidirectional Data Bus
set_property PACKAGE_PIN B16 [get_ports ft1248_miosio]
set_property IOSTANDARD LVCMOS33 [get_ports ft1248_miosio]
set_property PULLUP TRUE [get_ports ft1248_miosio]
set_property SLEW FAST [get_ports ft1248_miosio]
set_property DRIVE 8 [get_ports ft1248_miosio]

## 5b. SPI Boot Interface on PMOD JC (Top Row) - SoC = SPI master, Pico = SPI slave
##     Standard Digilent PMOD SPI order. Connect PMOD GND (pin 5) to Pico GND.
## Pin 1 (K17) = spi_cs_n  (CS0, active low)   -> Pico SPI CSn
set_property PACKAGE_PIN K17 [get_ports spi_cs_n]
set_property IOSTANDARD LVCMOS33 [get_ports spi_cs_n]

## Pin 2 (M18) = spi_mosi  (SoC -> Pico)       -> Pico SPI RX
set_property PACKAGE_PIN M18 [get_ports spi_mosi]
set_property IOSTANDARD LVCMOS33 [get_ports spi_mosi]

## Pin 3 (N17) = spi_miso  (Pico -> SoC)       <- Pico SPI TX
##     Pull-up: with no Pico attached the loader reads 0xFF bytes -> bad magic -> error 0xE1
set_property PACKAGE_PIN N17 [get_ports spi_miso]
set_property IOSTANDARD LVCMOS33 [get_ports spi_miso]
set_property PULLUP TRUE [get_ports spi_miso]

## Pin 4 (P18) = spi_sclk  (SPI clock, mode 3) -> Pico SPI SCK
set_property PACKAGE_PIN P18 [get_ports spi_sclk]
set_property IOSTANDARD LVCMOS33 [get_ports spi_sclk]

## 6. Dedicated Debugger UART (on On-Board Micro-USB Port B18/A18)
##    Allows interactive HTerm debugging via the onboard Micro-USB cable!
set_property PACKAGE_PIN B18 [get_ports uart_rx]
set_property IOSTANDARD LVCMOS33 [get_ports uart_rx]
set_property PULLUP TRUE [get_ports uart_rx]

set_property PACKAGE_PIN A18 [get_ports uart_tx]
set_property IOSTANDARD LVCMOS33 [get_ports uart_tx]

## 7. Status LEDs (Optional visual feedback)
set_property PACKAGE_PIN U16 [get_ports led_core_halted]
set_property IOSTANDARD LVCMOS33 [get_ports led_core_halted]

set_property PACKAGE_PIN E19 [get_ports led_dbg_sel]
set_property IOSTANDARD LVCMOS33 [get_ports led_dbg_sel]

set_property PACKAGE_PIN L1 [get_ports led_rx_detect]
set_property IOSTANDARD LVCMOS33 [get_ports led_rx_detect]

## LED2 / LED3 = 16550 OUT1# / OUT2# (R13), lit while asserted
set_property PACKAGE_PIN U19 [get_ports led_uart_out1]
set_property IOSTANDARD LVCMOS33 [get_ports led_uart_out1]
set_property PACKAGE_PIN V19 [get_ports led_uart_out2]
set_property IOSTANDARD LVCMOS33 [get_ports led_uart_out2]

## 8. Asynchronous I/O False Paths (Buttons, Switches, LEDs, Serial Lines, FT1248 PMOD)
set_false_path -from [get_ports reset_btn]
set_false_path -from [get_ports dbg_sel]
set_false_path -from [get_ports uart_rx]
set_false_path -from [get_ports UARTSin]
set_false_path -from [get_ports {UARTCTSb UARTDSRb UARTDCDb UARTRIb}]
set_false_path -from [get_ports ft1248_miso]
set_false_path -from [get_ports ft1248_miosio*]
set_false_path -from [get_ports spi_miso]
set_false_path -to   [get_ports spi_*]
set_false_path -to   [get_ports led_*]
set_false_path -to   [get_ports uart_tx]
set_false_path -to   [get_ports UARTSout]
set_false_path -to   [get_ports {UARTRTSb UARTDTRb}]
set_false_path -to   [get_ports ft1248_*]

## 9. Bitstream Generation Configuration (SPI Quad-Mode for Fast Basys 3 Boot)
set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
set_property CONFIG_MODE SPIx4 [current_design]

