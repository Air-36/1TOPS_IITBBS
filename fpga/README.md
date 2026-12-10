# 1TOPS SoC RISC-V SoC: FPGA Implementation & Subsystem Test Flows

This directory contains the FPGA implementations and verification environments for the **1TOPS SoC RISC-V SoC (`1tops_soc`)** with integrated **Dual-Protocol Hardware Debugger (UART + FT1248)**, **Hardware Core Step Controller**, **Reconfigurable Clock Dividers**, and **Multi-Board Support** (Digilent Basys 3 and AMD Zynq UltraScale+ ZCU102).

---

## 1. Directory Structure

```
fpga/
├── soc_test/               # [Basys 3] Main branch SoC flow (SoC & Hardware Debugger test)
│   ├── constrs/basys3.xdc  # Physical constraints for Basys 3 (retaining main branch baseline)
│   ├── top/tops_soc_fpga_top.sv # Top-level wrapper (retaining main branch baseline)
│   ├── build_fpga.tcl      # Project generator
│   └── run_build.sh        # Build script
│
├── bootrom_test/           # [Basys 3] BootROM & External SPI Boot flow (bootrom-flow branch)
│   ├── constrs/basys3.xdc  # Physical constraints with PMOD JC SPI boot pin mappings
│   ├── top/tops_soc_fpga_top.sv # Top-level wrapper with SPI boot interface (Pico slave)
│   ├── build_fpga.tcl      # Project generator
│   └── run_build.sh        # Build script
│
├── zcu102/                 # [ZCU102] AMD Zynq UltraScale+ PL-only flow with ILA & hw_server
│   ├── constrs/            # UG1182 constraints (pinmap, clocks, timing)
│   ├── top/                # tops_soc_zcu102_top.sv wrapper
│   ├── build_zcu102.tcl    # Vivado project builder
│   ├── Makefile            # Build & remote bitstream stream targets
│   └── README.md           # In-depth ZCU102 user manual
│
├── constrs/basys3.xdc      # Top-level constraints
├── top/tops_soc_fpga_top.sv# Top-level FPGA wrapper
├── build_fpga.tcl          # Root automated Vivado build script
├── run_build.sh            # Root build runner
├── sim_step_and_clkdiv.sh  # Automated Vivado XSIM simulation script
├── test_step_and_clkdiv.py # Automated Python test runner
└── README.md               # This documentation
```

> **Note on RTL Sourcing**: All synthesizable circuitry, CPU core logic, uncore peripherals, and debugger infrastructure are sourced **strictly from `1tops_soc/source/`** (`../source/components/`, `../source/debugger/`, `../source/main/`, `../source/uncore/`).

---

## 2. Key FPGA-Tuned & Subsystem Architecture Modifications

### A. True Block RAM Inference (`src/generic/mem/ram1p1rwbe.sv`)
- **ASIC vs FPGA Challenge**: The original generic memory used combinational read (`assign dout = RAM[addrd]`), which forces FPGA synthesis to map the 16 KB memory into thousands of slice flip-flops and LUTRAMs, exceeding the Artix-7 35T capacity.
- **FPGA Tuning**: In `fpga/src/generic/mem/ram1p1rwbe.sv`, the memory is tagged with `(* ram_style = "block" *)` and uses synchronous read registers (`dout_reg <= RAM[addr]`) with byte-write enables (`bwe`).
- **Result**: Vivado synthesizes instruction RAM (`ram_i`) and data RAM (`ram_d`) directly into dedicated hardware **`RAMB36E1` Block RAM primitives** (taking only 4 BRAM tiles out of the 50 available on Basys 3).

### B. Hardware-Controlled Core Single-Step Execution (`src/debugger/core_step_controller.sv`)
- **Non-Intrusive Core Freeze & Single-Stepping**:
  - Halts the CPU pipeline stages via `ExternalStall` in `hazard.sv`.
  - Supports **Instruction Step (`C 0204`)**: Releases stall until `InstrRetired` pulses from Writeback (`InstrValidM & ~StallW & ~FlushW`), then re-freezes the core immediately.
  - Supports **Clock-Cycle Step (`C 020c`)**: Releases stall for **exactly 1 clock cycle**, advancing the pipeline by one tick.
  - Features an internal 65,536-cycle watchdog safety timer to prevent permanent deadlocks.

### C. Reconfigurable In-Flight Clock Dividers (`socdebug_uart.v` & `socdebug_ft1248_control.v`)
- **Isolated Hardware Registers**: Divided clock rates for both UART and FT1248 interfaces can be queried and modified at runtime via commands `B` and `D`.
- **Glitch-Free Latching**: The UART baud divider only updates when both RX and TX engines are idle (`rx_state == RX_IDLE && tx_state == TX_IDLE && !s_axis_tvalid`), ensuring framing bits and echoes are never corrupted mid-flight.

### D. Direct Auto-Prompt on Boot
- On power-on or board reset (`btnC`), the controller sends ` 0x50c1ab04\r\n` and **directly auto-enters ADP command mode with prompt `]`**. No escape character (`0x1B`) is required.

### E. Subword-Accurate HWSTRB Byte Decoding (`source/main/soc/riscv_soc_ahb.v`)
- Dynamic decoding of `dbg_HWSTRB` prevents subword binary upload (`U`) corruption:
  - Word (`HSIZE = 2'b10`): `4'b1111`
  - Halfword (`HSIZE = 2'b01`): `HADDR[1] ? 4'b1100 : 4'b0011`
  - Byte (`HSIZE = 2'b00`): Decoded from `HADDR[1:0]` (`4'b0001`, `4'b0010`, `4'b0100`, or `4'b1000`)

### F. Hardware Auto-Halt on Trap & Post-Mortem Crash Analysis (`source/debugger/core_debug_ahb.v`)
- **Dedicated AHB Slave Aperture (`0x0B00_0000` – `0x0B00_0FFF`)**:
  - Exposes General Purpose Registers (`x0`–`x31`) via a non-intrusive auxiliary combinational read port on `reg_file.v`.
  - Exposes all 5 pipeline stage Program Counters (`PCF`, `PCD`, `PCE`, `PCM`, `PCW`), instruction opcodes, and hazard flags.
  - Exposes privileged CSRs (`mstatus`, `mcause`, `mtval`, `mepc`, `mtvec`, `mie`, `mip`, `mscratch`, cycle and instret counters).
- **Instantaneous Hardware Auto-Halt** (off after reset: enable it by writing `DBG_CTRL` at `0x0B00_00D0`, e.g. `A 0B0000D0`, `W 00000003`):
  - Unhandled exceptions (`TrapM = 1` or `IllegalInstrD = 1`) immediately assert `auto_halt_trap`, switching the step controller into `STATE_HALTED` within the same clock cycle to prevent the CPU from entering infinite crash loops or overwriting register state.
- **Sticky Crash Registers**: Synchronously latches `TRAP_CAUSE` (`mcause`), `TRAP_VAL` (`mtval`), and `TRAP_PC` (`PCM`) at the moment of failure.
- **16-Entry Circular Micro-Trace Buffer**: Records the last 16 committed instruction PCs leading up to the crash.
- **Scan-Chain Friendly**: Single clock domain (`HCLK`), standard active-low reset (`HRESETn`), pure synchronous D-FFs with zero latches and zero gated clocks.

### G. System Control Block (reset controller) & SPI Boot ROM
- **No boot pin (R12, 2026-12-10).** `boot_mode` (SW1 / V16) was removed. After every system reset the boot ROM at `0x0000_1000` initialises the SPI master (`0x1004_0000`), reads a "BOOT" stream from the SPI partner on PMOD JC, copies it into RAM and jumps to the entry. The stream content ([test] or [ext boot ROM][test]) decides the flow.
- **Reset controller (`sysctrl_apb.sv`, Base `0x1008_0000`, instantiated at the SoC top).** The pad reset (`reset_btn` OR MMCM not locked) goes only into SYSCTRL. SYSCTRL then drives three resets:
  - the system reset: asynchronous assert, release 2 + 16 clocks after the pad;
  - the core reset: system reset, debugger core reset or soft core reset pulse;
  - the peripheral reset: system reset or `RESET_CTRL[1]`.
- **Dynamic Reset Vector & ROM Remapping**:
  - `SYSCTRL_RESET_VEC` (`0x1008_0004`): wired to the core. It is the first fetch after a system reset (default `0x0000_1000`, boot ROM) or a SYSCTRL soft core reset (`RESET_CTRL[0]` = 1, a 16-cycle pulse). A debugger core reset (`C 0201` / `C 0101`) always starts at `0x8000_0000` (IRAM).
  - `SYSCTRL_REMAP_CTRL` (`0x1008_000C`): Aliases `0x0000_0000 - 0x0000_7FFF` to Instruction SRAM, allowing legacy 0x0-based vectors without modifying core datapath.

---

## 3. Physical Hardware Pinout (Basys 3)

| Port Name | Board Location | Direction | Function |
| :--- | :--- | :---: | :--- |
| `clk` | **Pin W5** | Input | 100 MHz on-board oscillator (MMCM produces 50 MHz `clk_soc`) |
| `reset_btn` | **Pin U18 (btnC)** | Input | Center pushbutton (active-high system reset; OR'd with MMCM lock) |
| `dbg_sel` | **Pin V17 (SW0)** | Input | Slide switch: `0` (Down) = UART, `1` (Up) = FT1248 |
| `uart_rx` | **Pin B18 (on-board micro-USB)** | Input | Debugger UART RX (from host PC via the Basys 3 USB-UART) |
| `uart_tx` | **Pin A18 (on-board micro-USB)** | Output | Debugger UART TX (to host PC via the Basys 3 USB-UART) |
| `ft1248_clk` | **PMOD JB Pin 1 (A14)** | Output | FT1248 Serial Clock (SCLK to FT232H) |
| `ft1248_ss_n` | **PMOD JB Pin 2 (A16)** | Output | FT1248 Active-Low Chip Select (SS# to FT232H) |
| `ft1248_miso` | **PMOD JB Pin 3 (B15)** | Input | FT1248 Read Available Status (MISO / RXF# from FT232H) |
| `ft1248_miosio` | **PMOD JB Pin 4 (B16)** | Inout | FT1248 Bidirectional Serial Data Bus |
| `UARTSin` | **PMOD JA Pin 1 (J1)** | Input | Application UART RX (connect to USB-UART dongle TXD) |
| `UARTSout` | **PMOD JA Pin 2 (L2)** | Output | Application UART TX (connect to USB-UART dongle RXD) |
| `UARTRTSb` | **PMOD JA Pin 3 (J2)** | Output | 16550 RTS# (`MCR[1]`), R13 |
| `UARTCTSb` | **PMOD JA Pin 4 (G2)** | Input | 16550 CTS# (`MSR[4]`), pull-down (asserted when open), R13 |
| `UARTDTRb` | **PMOD JA Pin 7 (H1)** | Output | 16550 DTR# (`MCR[0]`), R13 |
| `UARTDSRb` | **PMOD JA Pin 8 (K2)** | Input | 16550 DSR# (`MSR[5]`), pull-up, R13 |
| `UARTDCDb` | **PMOD JA Pin 9 (H2)** | Input | 16550 DCD# (`MSR[7]`), pull-up, R13 |
| `UARTRIb` | **PMOD JA Pin 10 (G3)** | Input | 16550 RI# (`MSR[6]`), pull-up, R13 |
| `led_core_halted` | **Pin U16 (LED 0)** | Output | Status LED (lit when CPU core is halted by debugger) |
| `led_dbg_sel` | **Pin E19 (LED 1)** | Output | Status LED (lit when FT1248 mode is selected) |
| `led_uart_out1` | **Pin U19 (LED 2)** | Output | Lit while 16550 OUT1# is asserted (`MCR[2]`), R13 |
| `led_uart_out2` | **Pin V19 (LED 3)** | Output | Lit while 16550 OUT2# is asserted (`MCR[3]`), R13 |
| `led_rx_detect` | **Pin L1 (LED 15)** | Output | UART RX Activity / Prompt `]` Detector (Blinks ~200ms on any byte, latches ON upon detecting `]`) |

---

## 4. How to Build the Bitstream in Vivado

```bash
cd 1tops_soc/fpga

# Option 1: Open project directly in Vivado GUI
vivado -mode gui -source build_fpga.tcl

# Option 2: Run batch synthesis & implementation
vivado -mode batch -source build_fpga.tcl
```

Once the project opens in Vivado, click **Generate Bitstream** in the Flow Navigator.

---

## 5. Automated Verification Tools

### A. Vivado XSIM RTL Simulation (Single-Command Run)
Runs the self-checking SystemVerilog testbench (`tb/tb_debugger.sv`), executing all 26 test assertions for Part 4 (Step FSM) and Part 5 (Clock Dividers):
```bash
./sim_step_and_clkdiv.sh
```

### B. Automated Python Test Suite (`test_step_and_clkdiv.py`)
Run all tests without hardware using the built-in simulator:
```bash
python3 test_step_and_clkdiv.py --mock
```
Run dedicated Post-Mortem Crash Debugging test:
```bash
python3 test_step_and_clkdiv.py --mock --test postmortem
```
Run against physical hardware on Basys 3:
```bash
python3 test_step_and_clkdiv.py --protocol uart --device /dev/ttyUSB0 --baud 115200
```

---

## 6. Testing via Python CLI (`../source/debugger/sw/dbg_cli.py`)

### A. Core Control & Stepping:
```bash
# Query status (halt, busy, done flags)
python3 ../source/debugger/sw/dbg_cli.py --protocol uart --device /dev/ttyUSB0 status

# Halt CPU pipeline
python3 ../source/debugger/sw/dbg_cli.py --protocol uart --device /dev/ttyUSB0 halt

# Single-step exactly 1 retired instruction
python3 ../source/debugger/sw/dbg_cli.py --protocol uart --device /dev/ttyUSB0 step

# Single-step exactly 1 clock cycle
python3 ../source/debugger/sw/dbg_cli.py --protocol uart --device /dev/ttyUSB0 step_cycle

# Resume free-running execution
python3 ../source/debugger/sw/dbg_cli.py --protocol uart --device /dev/ttyUSB0 resume
```

### B. Memory & Peripheral Access:
```bash
# Read/Write 32-bit memory
python3 ../source/debugger/sw/dbg_cli.py --protocol uart --device /dev/ttyUSB0 read 0x80000000
python3 ../source/debugger/sw/dbg_cli.py --protocol uart --device /dev/ttyUSB0 write 0x80010000 0xdeadbeef

# Read the accelerator socket (empty today: reads 0)
python3 ../source/debugger/sw/dbg_cli.py --protocol uart --device /dev/ttyUSB0 read_accel
```

### C. Clock Divider Configuration:
```bash
# Read current UART and FT1248 clock dividers
python3 ../source/debugger/sw/dbg_cli.py --protocol uart --device /dev/ttyUSB0 get_dividers

# Set UART divider (e.g. 217 for 230,400 baud at 50 MHz)
python3 ../source/debugger/sw/dbg_cli.py --protocol uart --device /dev/ttyUSB0 set_uart_div 217

# Set FT1248 divider (e.g. 8)
python3 ../source/debugger/sw/dbg_cli.py --protocol uart --device /dev/ttyUSB0 set_ft_div 8
```

---

## 7. Interactive Serial Terminal Guide (HTerm)

Configure HTerm with **115200 Baud, 8 Data Bits, 1 Stop Bit, No Parity, Send on Enter = `CR`**:

1. **Boot / Reset Banner & Auto-Prompt**:
   When the FPGA powers on or when center pushbutton `btnC` is pressed, the debugger automatically displays:
   ```text
    0x50c1ab04
   ]
   ```
   LED 15 turns solidly ON.

2. **Core Stepping Commands**:
   - `C 0202` — Halt CPU pipeline (`led_core_halted` turns ON).
   - `C 0204` followed by `C 0104` — Single-step 1 retired instruction.
   - `C 020c` followed by `C 010c` — Single-step 1 clock cycle.
   - `C` — Read status: `C 0x<GPI8><GPO8>0000` (GPI8: Bit 0 = Halted, Bit 1 = Step Busy, Bit 2 = Step Done).
   - `C 0102` — Resume CPU pipeline execution (`led_core_halted` turns OFF).

3. **Clock Divider Commands (`B` & `D`)**:
   - `B` — Query dividers: `B 0x00<FT8><UART16>` (e.g. `B 0x000101b2` for 50 MHz FPGA).
   - `B 00d9` — Reconfigure UART to 230,400 baud.
   - `D` — Query FT1248 divider: `D 0x01`.
   - `D 08` — Reconfigure FT1248 divider to 8.

---

## 8. Common Baud Rate Divider Table (50 MHz FPGA Clock)

$$\text{UART Divider} = \text{round}\left(\frac{50{,}000{,}000}{\text{Baud Rate}}\right)$$

| Desired Baud Rate | Divider (Dec) | Divider Hex (`B <hex>`) | Actual Baud Rate | Error % |
| :--- | :---: | :---: | :---: | :---: |
| **115,200 Baud** *(Default)* | `434` | `0x01B2` | 115,207 | +0.006% |
| **230,400 Baud** | `217` | `0x00D9` | 230,415 | +0.006% |
| **460,800 Baud** | `109` | `0x006D` | 458,716 | -0.45% |
| **921,600 Baud** | `54` | `0x0036` | 925,926 | +0.47% |
| **1,500,000 Baud** | `33` | `0x0021` | 1,515,152 | +1.01% |
| **3,000,000 Baud** | `17` | `0x0011` | 2,941,176 | -1.96% |

---

## 9. Single-Step Verification Walkthrough (`step_test.bin`)

The repository includes a dedicated 64-byte stepping verification binary (`step_test.bin` from `../software/step_test.S`):

1. **Halt CPU**: `C 0202`
2. **Zero DRAM**: `A 80010000` $\rightarrow$ `V 00000000` $\rightarrow$ `F 08`
3. **Upload `step_test.bin`**: `A 80000000` $\rightarrow$ `U 40` $\rightarrow$ send `step_test.bin` in HTerm.
4. **Reset Core** (a debugger core reset always restarts at IMEM `0x8000_0000`; no reset-vector setup needed):
   - Pulse core reset: `C 0201` $\rightarrow$ `C 0101`
5. **Step Instructions**:
   - Send `C 0204` then `C 0104` four times.
   - Read Data RAM: `A 80010000` $\rightarrow$ `R` $\rightarrow$ replies `R 0x11111111`!
   - Send `C 0204` then `C 0104` three more times.
   - Read Data RAM: `A 80010004` $\rightarrow$ `R` $\rightarrow$ replies `R 0x22222222`!
   - Send `C 0204` then `C 0104` three more times.
   - Read Data RAM: `A 80010008` $\rightarrow$ `R` $\rightarrow$ replies `R 0x33333333`!
6. **Resume CPU**: `C 0102`

For detailed information, refer to [STEP_AND_CLOCK_DIV_VERIFICATION_GUIDE.md](file:///home/ganesh/Desktop/shri/1tops_soc/1tops_soc/fpga/STEP_AND_CLOCK_DIV_VERIFICATION_GUIDE.md).
