# 1TOPS SoC on the AMD ZCU102

The same 1TOPS SoC as the Basys 3 build (`fpga/`): RTL from `source/`, the internal boot ROM, the debugger and SPI boot.
Here it runs on the ZCU102 (`xczu9eg-ffvb1156-2-e`).

**Setup:**

```
  Remote server (code + Vivado)                      Lab bench
 ┌───────────────────────────┐   network    ┌─────────────────────────────┐   USB-JTAG (J2)  ┌─────────┐
 │ make build_fpga           │ ───────────▶ │ PC running hw_server        │ ───────────────▶ │ ZCU102  │
 │ make stream_remote ───────┼── :3121 ───▶ │ 10.10.92.226:3121           │   USB-UART (J83) │         │
 └───────────────────────────┘              │ HTerm (debugger console)    │ ◀──────────────▶ │         │
                                            └─────────────────────────────┘                  └─────────┘
                                                                         buttons, switches, LEDs: by hand
```

The board is on the bench: buttons, switches and LEDs are used directly, as on the Basys 3. Only Vivado and the code
are far away. `hw_server` lets the remote Vivado program the board's JTAG. The Zynq ARM side (PS) is **not used**:
this is a PL-only design, like the Basys 3 build.

## 1. Basys 3 → ZCU102 mapping

| Function | Basys 3 | ZCU102 (UG1182 net / pin) | Where on the board |
|---|---|---|---|
| Clock | 100 MHz W5 → MMCM → 100 MHz | `CLK_125` G21/F21 (125 MHz) → MMCM → **100 MHz** | U69 oscillator (fixed) |
| Reset (btnC) | U18 | `CPU_RESET` AM13, active high | **SW20** "CPU_RESET" pushbutton |
| dbg_sel (SW0) | V17 | `GPIO_DIP_SW0` AN14 | **SW13 position 1** (0 = UART, 1 = FT1248). SW13.2 is unused (no boot pin since R12) |
| Debugger UART (HTerm) | USB-UART B18/A18 | CP2108 **channel 2** (PL side): `UART2_TXD_O_FPGA_RXD` E13 (FPGA RX), `UART2_RXD_I_FPGA_TXD` F13 (FPGA TX) | micro-USB **J83** |
| App UART (UARTSin/out) | PMOD JA 1/2 | `PMOD1_0` D20 (in) / `PMOD1_1` E20 (out) | **J87.1 / J87.3** → USB-UART dongle |
| App UART RTS# (out) / CTS# (in, pull-down) | PMOD JA 3/4 | `PMOD1_2` D22 / `PMOD1_3` E22 | **J87.5 / J87.7** (R13) |
| App UART DTR# (out) / DSR# (in, pull-up) | PMOD JA 7/8 | `PMOD1_4` F20 / `PMOD1_5` G20 | **J87.2 / J87.4** (R13) |
| App UART DCD# / RI# (in, pull-up) | PMOD JA 9/10 | `PMOD1_6` J20 / `PMOD1_7` J19 | **J87.6 / J87.8** (R13) |
| SPI boot (to the Pi 4 or Pico) | PMOD JC 1–4 | `PMOD0_0..3` A20/B20/A22/A21 | **J55.1 / .3 / .5 / .7** |
| FT1248 | PMOD JB 1–4 | `PMOD0_4..7` B21/C21/C22/D21 | **J55.2 / .4 / .6 / .8** |
| LEDs | LED0, LED1, LED2, LED3, LED15 | `GPIO_LED_0..7` | **DS37…DS44** (table below) |

**LEDs (`GPIO_LED_n`):**

| LED | Meaning | Basys 3 equivalent |
|---|---|---|
| 0 | Core halted (by the debugger, or auto-halt on a trap) | LED0 |
| 1 | dbg_sel (SW13.1) | LED1 |
| 2 | Debugger UART RX: blinks on each received byte, latches on `]` | LED15 |
| 3 | 16550 OUT1# asserted (`MCR[2]`, R13). OUT2# has no LED on this board; it is ILA `probe2` bit 5 | LED2 (OUT1#); Basys LED3 = OUT2# |
| 4 | Clock OK (MMCM locked) | — |
| 5 | A trap happened since the last reset | — |
| 6 | SPI activity (~200 ms blink while CS is asserted) | — |
| 7 | Heartbeat ~1.5 Hz: the 100 MHz clock is running | — |

All pins and I/O standards come from **UG1182 (v1.2), Appendix B "Master Constraints File Listing"**. They are copied
unchanged into `constrs/`, and the top-level port names are the UG1182 net names.

## 1a. Physical hardware pinout and bench wiring

Signal pins are from UG1182 Appendix B (the same lines as `constrs/zcu102_pinmap.xdc`). All PMOD signals are 3.3 V
LVCMOS (bank 47): connect only 3.3 V devices, never 5 V.

### Top-level ports (the ZCU102 equivalent of the Basys 3 table in `fpga/README.md` §3)

| Port | Board location | Package pin | Dir | Function |
|---|---|---|:---:|---|
| `CLK_125_P` / `CLK_125_N` | U69 oscillator (on board) | G21 / F21 | in | 125 MHz differential clock → MMCM → 100 MHz SoC clock |
| `CPU_RESET` | pushbutton **SW20** | AM13 | in | System reset, active high (OR'd with MMCM not locked) |
| `GPIO_DIP_SW0` | DIP **SW13 position 1** | AN14 | in | `dbg_sel`: 0 = debugger on UART, 1 = FT1248 |
| `UART2_TXD_O_FPGA_RXD` | micro-USB **J83**, CP2108 channel 2 | E13 | in | Debugger UART RX (from HTerm), pull-up |
| `UART2_RXD_I_FPGA_TXD` | micro-USB **J83**, CP2108 channel 2 | F13 | out | Debugger UART TX (to HTerm) |
| `PMOD0_0` | **J55 pin 1** | A20 | out | SPI CS# (registered) |
| `PMOD0_1` | **J55 pin 3** | B20 | out | SPI MOSI |
| `PMOD0_2` | **J55 pin 5** | A22 | in | SPI MISO, pull-up |
| `PMOD0_3` | **J55 pin 7** | A21 | out | SPI SCLK (mode 3) |
| `PMOD0_4` | **J55 pin 2** | B21 | out | FT1248 SCLK |
| `PMOD0_5` | **J55 pin 4** | C21 | out | FT1248 SS# |
| `PMOD0_6` | **J55 pin 6** | C22 | in | FT1248 MISO / RXF#, pull-up |
| `PMOD0_7` | **J55 pin 8** | D21 | inout | FT1248 MIOSIO (bidirectional), pull-up |
| `PMOD1_0` | **J87 pin 1** | D20 | in | App UART RX (`UARTSin`), pull-up |
| `PMOD1_1` | **J87 pin 3** | E20 | out | App UART TX (`UARTSout`) |
| `PMOD1_2` | **J87 pin 5** | D22 | out | 16550 RTS# (`MCR[1]`, R13) |
| `PMOD1_3` | **J87 pin 7** | E22 | in | 16550 CTS#, pull-down (asserted when open) |
| `PMOD1_4` | **J87 pin 2** | F20 | out | 16550 DTR# (`MCR[0]`) |
| `PMOD1_5` | **J87 pin 4** | G20 | in | 16550 DSR#, pull-up |
| `PMOD1_6` | **J87 pin 6** | J20 | in | 16550 DCD#, pull-up |
| `PMOD1_7` | **J87 pin 8** | J19 | in | 16550 RI#, pull-up |
| `GPIO_LED_0` | user LED 0 (DS37–DS44 row) | AG14 | out | Core halted |
| `GPIO_LED_1` | user LED 1 (DS37–DS44 row) | AF13 | out | `dbg_sel` (SW13.1) |
| `GPIO_LED_2` | user LED 2 (DS37–DS44 row) | AE13 | out | Debugger UART RX activity, latches on `]` |
| `GPIO_LED_3` | user LED 3 (DS37–DS44 row) | AJ14 | out | 16550 OUT1# asserted |
| `GPIO_LED_4` | user LED 4 (DS37–DS44 row) | AJ15 | out | MMCM locked (clock OK) |
| `GPIO_LED_5` | user LED 5 (DS37–DS44 row) | AH13 | out | Trap seen since reset |
| `GPIO_LED_6` | user LED 6 (DS37–DS44 row) | AH14 | out | SPI activity |
| `GPIO_LED_7` | user LED 7 (DS37–DS44 row) | AL12 | out | Heartbeat ~1.5 Hz |

Unused: SW13 positions 2–8 (position 2 was boot_mode until R12), the other buttons and switches.

### PMOD header layout (J55 = PMOD0, J87 = PMOD1)

Both are 2 × 6 headers: odd pins in one row, even pins in the other. Find pin 1 from the silkscreen.

```
        signals            power
row A:  1   3   5   7   |   9  11       9, 10 = GND (expected)
row B:  2   4   6   8   |  10  12      11, 12 = 3.3 V (expected)
```

> **Before wiring, confirm GND and 3.3 V with a multimeter.** Pins 1–8 are certain: they are the UG1182 signal
> nets used in the XDC. The GND / 3.3 V positions (9, 10 / 11, 12) are the standard ZCU102 PMOD layout, but they
> could not be re-checked against UG1182 Figure 3-28 while writing this. Measure continuity from pin 9 or 10 to a
> known board ground (a GND test point or the USB connector shield), and 3.3 V on 11 or 12 with the board powered.
> A ground wire on a 3.3 V pin shorts the supply.

### What to connect where

**Every link of the SPI-boot setup at a glance** (items 1–3 below give the pins):

| # | Cable / wires | From | To | Needed for SPI boot? |
|---|---|---|---|---|
| A | micro-USB | **ZCU102 J2** (JTAG) | PC running `hw_server` | yes: programming |
| B | micro-USB | **ZCU102 J83** (on-board USB-UART) | PC running HTerm | yes: debugger console |
| C | USB-UART adapter #1 (3.3 V) | **host PC** USB | **Pi 4** header pins 8 / 10 / 6 | yes: `spi_host` loads the boot stream into the Pi |
| D | 5 jumper wires | **ZCU102 J55** pins 1 / 3 / 5 / 7 / GND | **Pi 4** header pins 18 / 15 / 16 / 22 / GND | yes: the SPI boot link |
| E | Pi power | USB-C supply | **Pi 4** | yes |
| F | USB-UART adapter #2 (3.3 V) | **ZCU102 J87** pins 1 / 3 / GND | host PC USB | **no**: the SoC's own UART (item 3) |

Links A, B and C can all go to the same PC: each one is a different COM port / tty.

```
host PC
 ├── micro-USB ───────────────────────────▶ ZCU102 J2    (A: JTAG, programming)
 ├── micro-USB ───────────────────────────▶ ZCU102 J83   (B: HTerm, debugger console)
 └── USB-UART adapter #1 ─────────────────▶ Pi 4 header  (C: spi_host loads the stream)
        TXD → pin 10, RXD ← pin 8, GND → pin 6

ZCU102 J55 pins 1/3/5/7/GND ── 5 wires ──▶ Pi 4 header pins 18/15/16/22/GND   (D: SPI boot)
```

**1. Host PC: two micro-USB cables to the ZCU102 (links A, B)**

| Board connector | To | Purpose |
|---|---|---|
| **J2** (JTAG) | the PC running `hw_server` | Programming, ILA |
| **J83** (USB-UART, CP2108) | the PC running HTerm | Debugger console. Appears as 4 serial ports: use **channel 2** (normally the third). 115200 8N1, no flow control |

**2. Raspberry Pi 4: SPI to the ZCU102 (link D) and its loading UART to the host PC (link C)**

Link D, SPI boot, **ZCU102 J55 ↔ Pi 4 header** (`software/rpi4_spi_slave/README.md`):

| ZCU102 J55 | Signal | Pi 4 header pin | Pi 4 GPIO |
|---|---|---|---|
| 1 | CS# (SoC → Pi) | 18 | GPIO 24 |
| 3 | MOSI (SoC → Pi, unused by the slave) | 15 | GPIO 22 |
| 5 | MISO (Pi → SoC) | 16 | GPIO 23 |
| 7 | SCLK (SoC → Pi) | 22 | GPIO 25 |
| GND (9 or 10) | ground | 20 or 25 | GND |

Link C, loading, **USB-UART adapter #1 ↔ Pi 4 header** (the adapter's USB end goes into the host PC that runs
`spi_host`, see `software/rpi4_spi_slave/host/README.md`):

| USB-UART adapter #1 | Pi 4 header pin | Pi 4 GPIO |
|---|---|---|
| TXD | 10 | GPIO 15 (Pi RXD) |
| RXD | 8 | GPIO 14 (Pi TXD) |
| GND | 6 | GND |

3.3 V adapter only. Do not connect the adapter's VCC pin, and do not connect the Pi's 3.3 V to J55: each board has
its own supply; only the grounds are shared. A Pico instead of the Pi goes on the same J55 pins (CS → GP17,
MOSI → GP16, MISO ← GP19, SCLK → GP18, plus GND) and is loaded over its own USB cable instead of link C.

**3. Optional: application UART (16550), a 3.3 V USB-UART dongle on J87**

This is a second, separate adapter, not the one that loads the Pi; that one goes from the host PC to the Pi
(`software/rpi4_spi_slave/host/README.md`). It connects the host PC to the SoC's own 16550 UART, which only
matters for programs that print through it. The boot test programs (step_test, factorial, trap_test) don't
print: leave J87 empty for SPI-boot testing.

| ZCU102 J87 | Signal | Dongle pin |
|---|---|---|
| 1 | UARTSin (SoC RX) | TXD |
| 3 | UARTSout (SoC TX) | RXD |
| GND (9 or 10) | ground | GND |
| 5 / 7 / 2 / 4 / 6 / 8 (optional) | RTS# out / CTS# in / DTR# out / DSR# in / DCD# in / RI# in | the dongle's CTS / RTS / DSR / DTR / DCD / RI, if it has them (crossed: our RTS# → its CTS, its RTS → our CTS#) |

The modem pins are optional: left open, CTS# reads asserted and DSR#/DCD#/RI# inactive.

**4. FT1248 (optional, only with SW13.1 = 1): FT232H module on J55 pins 2/4/6/8**

| ZCU102 J55 | Signal | FT232H (FT1248 mode) |
|---|---|---|
| 2 | FT1248 SCLK (SoC → FT232H) | SCLK |
| 4 | SS# (SoC → FT232H) | SS# |
| 6 | MISO / RXF# (FT232H → SoC) | MISO |
| 8 | MIOSIO[0] (bidirectional) | MIOSIO0 |
| GND (9 or 10) | ground | GND |

Check the FT232H module's documentation for which of its pins carry the FT1248 functions (they depend on the
module and its EEPROM setting).

**5. Board switches before power-on**

| Switch | Setting |
|---|---|
| **SW6** (boot mode) | JTAG (`SW6[4:1]` = on, on, on, on; UG1182 Table 2-4) |
| **SW13.1** | 0 = debugger on the J83 UART (default), 1 = FT1248 on J55 |
| **SW20** | reset (press after arming the SPI partner) |

## 1b. rconvcotm accelerator (in the bitstream since 2026-12-12)

The Tsetlin-machine accelerator (`rconvcotm/`, git submodule from `agstark01/1-TOPS-Accelerator`) sits in the SoC's
external AHB socket. The build adds `rconvcotm/src/*.v` and stops with a clear error if the submodule is not
checked out (`git submodule update --init rconvcotm`). It needs no pins and no extra constraints.

| Item | Value |
|---|---|
| Base address | `0x3000_0000` (the socket window `0x3000_0000`–`0x30FF_FFFF`; the registers repeat inside it) |
| `+0x00`–`+0x7C` (write) | DATA: stream words (model parameters, clauses, weights, image rows) |
| `+0x80` write / read | CONTROL (bit 0 soft reset, bit 1 clear error, bit 2 result IRQ enable, bit 3 error IRQ enable) / STATUS (bit 0 result pending, bit 1 error, bits 2–5 config done flags) |
| `+0x84` (read) | RESULT: class 0–9; reading it clears the pending result |
| `+0x88` (read) | ID = `0x52436F6E` ("RCon") |
| Interrupt | `irq_merged` → PLIC **source 4** → `MExtInt` |
| Reset | the peripheral reset (`PERIPH_RESETn`: system reset or SYSCTRL `RESET_CTRL[1]`) |
| Access width | 32-bit words only (the wrapper has no byte strobes) |

**Bench check (debugger in HTerm):** `A 30000088`, then `R` → `0x52436F6E`. This proves the accelerator is in the
bitstream and reachable on the bus.

The C test in `rconvcotm/C-code/` targets a Cortex-M0 (CMSDK headers, NVIC, SysTick). To run it on this SoC, its
`tm_hal.h` needs a RISC-V port: `TM_BASE 0x30000000`, a cycle counter from `mcycle`, the PLIC in place of the NVIC,
and output through the debugger or the 16550.

## 2. Files

| File | Role | Based on |
|---|---|---|
| `top/tops_soc_zcu102_top.sv` | Board top: clock, reset, LEDs, SoC | Basys `fpga/top/tops_soc_fpga_top.sv`. Its LED/UART-monitor block is copied verbatim (marked in the file). |
| `constrs/zcu102_pinmap.xdc` | Board I/O pins + pulls | UG1182 Appendix B |
| `constrs/zcu102_clk125.xdc`, `zcu102_si570.xdc` | Clock pins + `create_clock`; one is used, per `CLK_SRC` | UG1182 Appendix B |
| `constrs/zcu102_timing.xdc` | Asynchronous-I/O false paths | Basys `basys3.xdc` §8 |
| `build_zcu102.tcl` | Vivado project → bitstream; stops on failed runs or negative slack | Basys `fpga/build_fpga.tcl` |
| `Makefile` | `code`, `rom`, `build_fpga`, `stream_remote`, `sim`, `clean_fpga` | nanosoc `makefile.fpga` |
| `makefile.targets`, `hw_server.tcl` | Part selection and remote programming | nanosoc, **used unchanged** |
| `sim/` | iverilog testbench of the top (`make sim`) | — |

The nanosoc reference files (`makefile.fpga`, `vivado_script/nanosoc_design.tcl`, `fpga_pinmap.xdc`,
`fpga_timing.xdc`) are kept as-is for reference and are not used by this build.

## 3. Build and program (on the remote server)

```bash
cd fpga/zcu102
make code                 # software: boot ROMs + tests (RISC-V toolchain)
make build_fpga           # -> output/tops_soc_zcu102.bit (+ .ltx), timing/utilization reports
make stream_remote        # program the ZCU102 through hw_server 10.10.92.226:3121
```
Options:
- `CLK_SRC=SI570`: use the 300 MHz SI570 clock instead of CLK_125 (see caveat 2).
- `ENABLE_ILA=0`: build without the ILA.
- `JOBS=16`, `ALLOW_TIMING_FAIL=1`.
- `HW_SERVER=host:3121`: use a different hw_server.
- `make rom` is needed only after a change to `software/common/loader.S`: the ROM table in
  `source/uncore/rom_ahb.sv` already holds the generated SPI loader (caveat 1).

## 4. On the bench

1. **Boot-mode switch SW6 = JTAG** (`SW6[4:1]` = on, on, on, on; UG1182 Table 2-4), so the PS doesn't try to boot
   from QSPI/SD while the PL is programmed over JTAG.
2. Connect micro-USB **J2** (JTAG) to the hw_server PC, and micro-USB **J83** (USB-UART) to the PC running HTerm.
   J83 shows up as **four** serial ports (CP2108 channels 0–3). The debugger is on **channel 2**, normally the
   **third** of the four (e.g. `/dev/ttyUSB2`, or the third new COM port). HTerm settings: **115200, 8N1, no flow
   control**, the same as on Basys 3.
3. After `make stream_remote`: **LED4** (clock OK) and **LED7** (heartbeat) come on, and HTerm shows ` 0x50c1ab04`
   then `]`. Press **SW20 CPU_RESET** at any time to get the banner again (the btnC equivalent).
   After every reset the core runs the boot ROM (SPI loader). With no SPI partner attached, MISO is pulled up, the
   loader reads 0xFF bytes and stops with error code **0xE1** in the error word `0x8001_7FFC` (LED6 blinks briefly).
   This is expected; the debugger works regardless (halt, upload, `C 0201`/`C 0101` start at `0x8000_0000`).
4. Use the debugger exactly as on Basys 3 (`source/debugger/COMMANDS.md`), e.g. the factorial / step_test flows.
   Note the data RAM is at **`0x8001_0000`** in this repo.
5. **SPI boot with the Raspberry Pi 4** (bare-metal slave, `software/rpi4_spi_slave/README.md`): wire PMOD0 J55 to
   the Pi header, all 3.3 V, common GND required (UG1182 Figure 3-28 for the J55 GND pins):

   | Signal | ZCU102 | Pi 4 GPIO (header pin) |
   |---|---|---|
   | CS (SoC → Pi) | J55.1 | GPIO 24 (pin 18) |
   | MOSI (SoC → Pi, unused) | J55.3 | GPIO 22 (pin 15) |
   | MISO (Pi → SoC) | J55.5 | GPIO 23 (pin 16) |
   | SCLK (SoC → Pi) | J55.7 | GPIO 25 (pin 22) |
   | GND | J55 GND | pin 20 or 25 |

   Arm the Pi: `python3 software/make_image.py --mode 0 --test <prog>.elf --serial /dev/ttyUSB<n>` (expect `b'OK'`),
   then press **SW20**. Mode 1 (`--mode 1`) also sends the external boot ROM first. A reset does not rewind the Pi:
   arm it again before every boot. The Pico (CS GP17, RX GP16, TX GP19, SCK GP18) works the same way.
   **SPI clock: 500 kHz** at 100 MHz (loader SCKDIV 99); see caveat 1.
6. **ILA (optional):** in Vivado Hardware Manager on the server, connect to `10.10.92.226:3121`, open the target and
   set the probes file to `output/tops_soc_zcu102.ltx`. Probes:
   - `probe0` = {SPI cs_n, mosi, miso, sclk, debugger UART rx/tx, app UART in/out};
   - `probe1` = PC;
   - `probe2` = status {reset, clock locked, 16550 OUT2# (bit 5, R13), dbg_sel, trap seen, halted, TrapM, 0}.

## 5. Caveats

1. **Boot ROM and SPI clock.** `source/uncore/rom_ahb.sv` holds the generated SPI loader
   (`software/common/loader.S` via `gen_bootrom.py`, the same ROM as the Basys 3 build). There are no boot pins
   (R12): the stream content selects the flow (mode 0 = [test], mode 1 = [ext boot ROM][test]). The loader sets
   SCKDIV 99, which is **500 kHz at the 100 MHz SoC clock**. The Pi 4 bit-banged slave was proven on the bench at
   **250 kHz** (SoC at 50 MHz); 500 kHz halves its timing window (1 µs). If a Pi boot fails or
   `host/rpi4_cmd.py … STAT` reports `margin=LOW`, set `SCKDIV_VAL 199` in `loader.S`, `make rom`, and rebuild. That
   changes the shared ROM, so the Basys 3 build gets it too.
2. **CLK_125 I/O standard.** UG1182 constrains CLK_125 (bank 47, an HD bank at 3.3 V) as `LVDS_25`, and we use it
   unchanged. If Vivado reports that LVDS_25 is not allowed in this HD bank (an AMD forum thread reports this), build
   with `CLK_SRC=SI570`. That uses the USER_SI570 oscillator (AL8/AL7, `DIFF_SSTL12`, HP bank 64, **300 MHz at
   power-up**; it is I2C-programmable, so it must not have been reprogrammed). No RTL edits are needed.
3. **The nanosoc `fpga_pinmap.xdc` is not used.** Apart from its PMOD0 lines, its long commented section is the
   **ZCU104's** listing: for example, PMOD1 there is J9…M9, while UG1182 gives D20/E20/D22/E22/F20/G20/J20/J19.
4. **The current design has not been built for the ZCU102 yet.** The bitstream in `output/` (Nov 14) is from the
   old 50 MHz design, before the R10–R14 core fixes and the R12 reset controller: **do not stream it**. Run
   `make build_fpga`, which deletes `output/` first. The SoC clock moved to 100 MHz on Nov 28 (`fb245c4`, with the
   critical-path fixes that let Basys 3 close at 100 MHz). The old ZCU102 run had a worst path of 3.1 ns of data
   delay, a half-cycle path, so 100 MHz should close on this faster part. The build stops on negative slack.

## 6. Verified here (iverilog, no Vivado)

- **`make sim`** (iverilog, the real SoC RTL through `tops_soc_zcu102_top`; 17/17 passed on Nov 14; check 8, the
  R13 modem pins, was added on 2026-12-10, and the testbench was compiled again on 2026-12-11 but not re-run). It
  plays the board and HTerm:
  - banner on the USB-UART;
  - ADP write/read-back of DMEM; LED2 on RX activity;
  - `C 0202`/`C 0102` → LED0;
  - CPU_RESET → banner again;
  - after reset the boot ROM drives SPI on PMOD0, LED6; LED3 stays off (no boot pin since R12);
  - SW13.1 → LED1;
  - app UART on PMOD1;
  - heartbeat;
  - 16550 modem pins on PMOD1 2..7 and LED3 (check 8, R13).
- **The FPGA-only clock path** (`IBUFDS` → `MMCME4_BASE` → `BUFG`) elaborates with port-compatible stand-ins in all
  four configurations (CLK125/SI570 × with/without ILA). MMCM settings: 125 MHz × 8 / 10 = 100.00 MHz (VCO 1000 MHz),
  and 300 MHz × 4 / 12 = 100.01 MHz (VCO 1200 MHz).
- **Every top-level port has exactly one UG1182 pin** and an I/O standard in both clock configurations (30 ports,
  30 pins, no pin used twice; rechecked 2026-12-11).
