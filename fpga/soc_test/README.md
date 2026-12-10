# 1TOPS SoC FPGA Flow: SoC Test (Basys 3)

This directory is a self-contained Digilent Basys 3 build of the **current** 1TOPS SoC (`source/`).
Its top (`top/tops_soc_fpga_top.sv`) and constraints (`constrs/basys3.xdc`) are the same as the main flow in `fpga/top` and `fpga/constrs`.
They were brought up to date on 2026-12-10 (R13). Before that, this copy held the older top without the SPI boot pins, and the boot-mode switch.

## Overview
* **Target Board**: Digilent Basys 3 (`xc7a35tcpg236-1`)
* **Clock**: 100 MHz on-board oscillator (W5) -> SoC clock via MMCM (`MMCME2_BASE`).
* **Reset**: Active-high pushbutton `btnC` (U18), OR'd with "MMCM not locked". Inside the SoC the reset goes to SYSCTRL, which releases the system reset synchronously (R12).
* **Boot**: no boot pin (removed in R12). After every reset the boot ROM reads a "BOOT" stream from the SPI partner on PMOD JC; the stream content decides the flow.
* **Debugger**: UART on the on-board micro-USB (B18/A18, 115200 baud) or 1-bit FT1248 on PMOD JB; `SW0` selects.
* **Application UART**: full PC16550D-compatible UART with modem pins on PMOD JA (R13). The divisor resets to 1; program it for a standard baud rate (115200 at 50 MHz = 27).

## Pinout

| Function | Port | Board resource | Pin | Notes |
|---|---|---|---|---|
| Clock | `clk` | 100 MHz oscillator | W5 | |
| Reset | `reset_btn` | `btnC` | U18 | active high |
| Debugger select | `dbg_sel` | `SW0` | V17 | 0 = UART, 1 = FT1248; change only in reset or with the link idle |
| Debugger UART RX | `uart_rx` | micro-USB (FTDI) | B18 | |
| Debugger UART TX | `uart_tx` | micro-USB (FTDI) | A18 | |
| FT1248 SCLK | `ft1248_clk` | PMOD JB pin 1 | A14 | |
| FT1248 SS# | `ft1248_ss_n` | PMOD JB pin 2 | A16 | |
| FT1248 MISO | `ft1248_miso` | PMOD JB pin 3 | B15 | |
| FT1248 MIOSIO | `ft1248_miosio` | PMOD JB pin 4 | B16 | bidirectional |
| App UART RX | `UARTSin` | PMOD JA pin 1 | J1 | from the dongle's TXD, pull-up |
| App UART TX | `UARTSout` | PMOD JA pin 2 | L2 | to the dongle's RXD |
| App UART RTS# | `UARTRTSb` | PMOD JA pin 3 | J2 | out, `MCR[1]` (R13) |
| App UART CTS# | `UARTCTSb` | PMOD JA pin 4 | G2 | in, pull-down (asserted when open), `MSR[4]` (R13) |
| App UART DTR# | `UARTDTRb` | PMOD JA pin 7 | H1 | out, `MCR[0]` (R13) |
| App UART DSR# | `UARTDSRb` | PMOD JA pin 8 | K2 | in, pull-up, `MSR[5]` (R13) |
| App UART DCD# | `UARTDCDb` | PMOD JA pin 9 | H2 | in, pull-up, `MSR[7]` (R13) |
| App UART RI# | `UARTRIb` | PMOD JA pin 10 | G3 | in, pull-up, `MSR[6]` (R13) |
| SPI CS# | `spi_cs_n` | PMOD JC pin 1 | K17 | registered chip select |
| SPI MOSI | `spi_mosi` | PMOD JC pin 2 | M18 | SoC -> partner |
| SPI MISO | `spi_miso` | PMOD JC pin 3 | N17 | partner -> SoC, pull-up |
| SPI SCLK | `spi_sclk` | PMOD JC pin 4 | P18 | mode 3 |
| Core halted | `led_core_halted` | LED0 | U16 | |
| Debugger select | `led_dbg_sel` | LED1 | E19 | shows SW0 |
| 16550 OUT1# | `led_uart_out1` | LED2 | U19 | lit while OUT1# is asserted (`MCR[2]`, R13) |
| 16550 OUT2# | `led_uart_out2` | LED3 | V19 | lit while OUT2# is asserted (`MCR[3]`, R13) |
| Debugger RX activity | `led_rx_detect` | LED15 | L1 | latched on the `]` prompt |

Unused: `SW1` (V16, was the boot-mode switch until R12), PMOD JB pins 7–10, PMOD JC pins 7–10, PMOD JXADC.

## Directory Structure
```
soc_test/
├── constrs/
│   └── basys3.xdc              # Pin and timing constraints (same as fpga/constrs/basys3.xdc)
├── top/
│   └── tops_soc_fpga_top.sv    # Top-level FPGA wrapper (same as fpga/top/tops_soc_fpga_top.sv)
├── build_fpga.tcl              # Vivado project generation script
├── run_build.sh                # Build runner (creates build/vivado_project)
├── sim_step_and_clkdiv.sh      # Vivado XSIM run of the debugger / step controller testbench
├── test_step_and_clkdiv.py     # Simulation test driver
├── PERIPHERAL_VERIFICATION_GUIDE.md
├── STEP_AND_CLOCK_DIV_VERIFICATION_GUIDE.md
└── README.md
```

## How to Build
```bash
cd fpga/soc_test
./run_build.sh
```
This launches Vivado in batch mode, compiles the RTL from `../../source`, applies `constrs/basys3.xdc`, and creates a fresh project in `build/vivado_project/`.

## How to Simulate
The board top is checked by the main flow's testbench (`fpga/sim/run_sim.sh`, Icarus), since the top is the same file.
The XSIM debugger / step-controller simulation:
```bash
cd fpga/soc_test
./sim_step_and_clkdiv.sh
```

## Boot
1. Build a stream with `software/make_image.py` and load it into the SPI partner (Raspberry Pi Pico running `software/pico_spi_boot`).
2. Connect the partner to PMOD JC pins 1–4 and GND.
3. Press `btnC`. The boot ROM clocks the stream in, copies it into RAM and jumps to the entry.
