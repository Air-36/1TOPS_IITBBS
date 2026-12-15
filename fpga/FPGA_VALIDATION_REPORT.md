# 1TOPS SoC: FPGA validation report

**Checklist item:** 9.9, "FPGA validation report (optional): board used, tests run and results".
**Report date:** 2026-12-08.
**Hardware results:** bench session of 2026-11-14 (Basys 3 + Raspberry Pi 4). **Simulation results:** re-run on 2026-12-08 on the current RTL.

## 1. Summary

| What | Board | Result | Date | RTL |
|---|---|---|---|---|
| SPI stream boot, mode 0 (`boot_e2e` self-check) | Basys 3 + Pi 4 | **PASS**: `0x600DB007`, boot error word 0, 248/248 bytes sent | 2026-11-14 | bitstream of 2026-11-14 (§3.3) |
| SPI stream boot, mode 1 (through the second-stage ROM) | Basys 3 + Pi 4 | **PASS**, 5 of 5 runs in a row, 620/620 bytes each | 2026-11-14 | same |
| Negative control (Pi armed, no reset pressed) | Basys 3 + Pi 4 | nothing ran, as expected (`SENT=0`) | 2026-11-14 | same |
| User program over SPI (`factorial`, n = 5) | Basys 3 + Pi 4 | **PASS**: result `0x78` (120) | 2026-11-14 | same |
| Debugger on hardware (banner, `A`/`R`/`W`, boot error read-back) | Basys 3 | **PASS** (used throughout the tests above) | 2026-11-14 | same |
| Pi 4 SPI slave timing margin | Pi 4 | worst reaction 79 ns against a 2,000 ns budget (`margin=OK`) | 2026-11-14 | — |
| Board-top simulation (Icarus) | Basys 3 top | **14/14 checks PASS** | 2026-12-08 | current working tree |
| Board-top simulation (Icarus) | ZCU102 top | **17/17 checks PASS** | 2026-12-08 | current working tree |
| Pi slave host tests | — | **33/33 + 9/9 PASS** | 2026-12-08 | — |
| SoC SPI master RTL vs timed Pi slave model | — | **PASS**, 2 configurations, plus 2 expected-failure controls behave as expected | 2026-12-08 | current working tree |
| Implementation, Basys 3 | xc7a35t | timing of the bench bitstream not on record (report overwritten); the latest build, 2026-12-04, **fails** by 0.353 ns at 50 MHz (§4) | 2026-12-04 | RTL of 2026-12-04 |
| Implementation, ZCU102 | xczu9eg | timing met, WNS +6.396 ns | 2026-11-14 | 2026-11-14 |
| ZCU102 on the bench | ZCU102 | **not yet run** | — | — |

**Main limitation:** the hardware was validated with the RTL of 2026-11-14. The session-3 RTL changes (`changes_s3.md` R1–R9: trap gating, CSR commit, decoder legality, misaligned-target traps, LSU re-issue, bus unit rewrite, unmapped read value, multiplier removal) have been verified in simulation only. The bench tests must be repeated with a bitstream built from the frozen RTL (§9).

## 2. Boards and bench setup

| Item | Details |
|---|---|
| FPGA board 1 | Digilent **Basys 3**, AMD Artix-7 **xc7a35tcpg236-1**, 100 MHz oscillator → MMCM → **50 MHz SoC clock** |
| FPGA board 2 | AMD **ZCU102**, Zynq UltraScale+ **xczu9eg-ffvb1156-2-e**, PL only (no PS software): 125 MHz `CLK_125` (or 300 MHz SI570) → `IBUFDS` → `BUFG` → MMCM → **50 MHz SoC clock** |
| Boot partner | **Raspberry Pi 4 Model B**, bare-metal AArch64 program (`software/rpi4_spi_slave/`), bit-banged SPI mode-3 slave on GPIO 24 (CS), 25 (SCLK), 23 (MISO), 22 (MOSI); host link UART0 on GPIO 14/15 at 115200 |
| SPI link | Basys 3 PMOD **JC**: K17 CS_n (registered in the board top), M18 MOSI, N17 MISO (pull-up), P18 SCLK, plus GND. SCLK = 50 MHz / (2 × (99 + 1)) = **250 kHz** |
| Debugger link | Basys 3 USB-UART (Digilent port `if01`), 115200 baud; ADP commands sent by `dbg.py` (complete lines ending in CR) |
| Hosts | build server (Vivado 2024.2, RISC-V gcc, aarch64 gcc); lab PC on the bench (Linux, python3 + pyserial + pyelftools, Vivado `hw_server` for JTAG programming) |
| Board top RTL | `fpga/top/tops_soc_fpga_top.sv` (Basys 3), `fpga/zcu102/top/tops_soc_zcu102_top.sv` (ZCU102); the SoC itself is `source/` unchanged |
| Constraints | `fpga/constrs/basys3.xdc`; `fpga/zcu102/constrs/` (pins from UG1182) |
| Full procedure | `Full-Guide.md` (repo root), Parts A–O; troubleshooting in Part P |

## 3. Design under test and build

### 3.1 What runs on the FPGA
The complete SoC (`riscv_soc_ahb`): the 5-stage RV32I core, AHB-Lite fabric, 32 KB instruction RAM and 32 KB data RAM (block RAM), the boot ROM (SPI stream loader, `software/common/loader.S`), CLINT, PLIC, UART, SPI master, GPIO, SYSCTRL, and the hardware debugger (UART and FT1248 links). The board top adds the clock manager, reset synchronisation, LEDs and the registered SPI chip select.

### 3.2 Build flow
```bash
make -C software rom            # writes the boot ROM table into source/uncore/rom_ahb.sv
make -C fpga build_fpga         # Vivado batch build -> fpga/output/tops_soc_basys3.bit
make -C fpga stream_remote      # programs the board through hw_server on the lab PC
make -C fpga/zcu102 build_fpga  # ZCU102 -> fpga/zcu102/output/tops_soc_zcu102.bit
```
The Basys 3 build script stops with "Timing NOT met" if WNS or WHS is negative, so a bitstream that fails timing is not copied to `fpga/output/` (override only with `ALLOW_TIMING_FAIL=1`).

### 3.3 Bitstreams

| File | Header | Use |
|---|---|---|
| `fpga/output/tops_soc_basys3.bit` | design `tops_soc_fpga_top`, part `7a35tcpg236`, Vivado 2024.2, **2026/11/14** | the bitstream used on the bench |
| `fpga/zcu102/output/tops_soc_zcu102.bit` (+ `.ltx` for the ILA) | 2026-11-14 | built, not yet used on the bench |

## 4. Implementation results

| | Basys 3 (latest report, 2026-12-04) | ZCU102 (2026-11-14) |
|---|---|---|
| LUTs | 4,817 of 20,800 (23.2 %) | 5,926 of 274,080 (2.2 %) |
| Registers | 3,569 of 41,600 (8.6 %) | 5,721 of 548,160 (1.0 %) |
| Block RAM tiles | 17 of 50 (34 %) | 28 of 912 (3.1 %, includes the ILA) |
| DSPs | 3 | 3 |
| I/O | 19 | 25 |
| Clock | MMCM 100 → 50 MHz | MMCM 125 → 50 MHz |
| Setup WNS | **−0.353 ns** (7 failing endpoints, TNS −0.623 ns) | **+6.396 ns** |
| Hold WHS | +0.074 ns | +0.020 ns |

**Basys 3 timing.** The report in `fpga/output/` is from a build of 2026-12-04, made from the RTL of that day (before the session-3 changes). That build failed the timing gate on the 50 MHz SoC clock: worst path `soc/cpu/dp/plem/CSRAdrM_reg[10]` → `soc/uncore/gen_bootrom.bootrom/HREADRom_reg/ENARDEN`, 26 logic levels, 19.83 ns data path (79 % routing) against 20 ns. That is a CSR-address-in-M → trap decision → next fetch address → boot ROM block-RAM enable path. Because the gate stopped that build, the bench bitstream (2026-11-14) is still the one in `fpga/output/`. Its own timing report was overwritten by the later build, so its WNS is not on record; it worked on the bench in every test of §6.

The FPGA clock (50 MHz) is not the ASIC target (100 MHz, G1 1.15); FPGA timing shows long paths early but is not the sign-off timing.

## 5. Board-top simulation (current RTL, 2026-12-08)

The board tops were simulated with Icarus Verilog on the current working tree (session-3 RTL included). The testbench plays the board and the terminal: it drives the clock (MMCM bypassed), the reset button, the switches and the USB-UART line, and checks LEDs and PMOD pins.

**Basys 3** (`fpga/sim/run_sim.sh`, `tb_basys3_top.sv`): `RESULT: ALL PASS (0 failures)`, 14 checks:

| # | Check |
|---|---|
| 1 | debugger banner `0x50c1ab04` and prompt on the USB-UART; SPI CS_n idle high after the boot ROM gave up |
| 2 | LED15 shows UART RX activity; ADP write/read of DMEM 0x8001_0000 (`R 0x1234abcd`); DMEM really written (backdoor) |
| 3 | `C 0202` halts the core (LED0 on); `C 0102` resumes (LED0 off) |
| 4 | btnC → banner again |
| 5 | the boot ROM drives CS_n/SCLK on PMOD JC (CS low 7,530 cycles, 66 SCLK edges); CS released after the bad magic; the debugger reads error `0xE1` at 0x8001_7FFC (no partner) |
| 6 | SW0 `dbg_sel` → LED1, SoC `dbg_sel = 1` |
| 7 | PMOD JA1 reaches the SoC UART input; the UART output drives PMOD JA2 |

**ZCU102** (`make -C fpga/zcu102 sim`, `tb_zcu102_top.sv`): `RESULT: ALL PASS (0 failures)`, 17 checks: the same set mapped to the ZCU102 pins (CP2108 UART on F13, PMOD0, PMOD1, SW13, SW20 `CPU_RESET`), plus LED4 (clock locked), LED6 (SPI activity), the `boot_mode` strap latched in SYSCTRL (SW13.2 → LED3), and the heartbeat (LED7).

> **R12 (2026-12-10):** the `boot_mode` pin and the SYSCTRL strap latch were removed. On Basys 3, SW1 / V16 is unused. On ZCU102, SW13.2 / AP14 is unused and LED3 is tied off. Check 5 of `tb_zcu102_top.sv` now checks "LED3 off" instead of the strap; the Basys 3 bench no longer drives SW1. Both board simulations must be re-run on the R12 RTL; the 17/17 results above predate R12.

> **R13 (2026-12-10):** the 16550 modem pins are on board pins (Basys 3: PMOD JA 3/4/7–10, OUT1#/OUT2# on LED2/LED3; ZCU102: PMOD1 2–7 on J87, OUT1# on LED3, OUT2# on the ILA). Both board benches gained a check 8 for them (MCR drives RTS#/DTR#/OUT1#/OUT2#; open and driven inputs reach the 16550's synchronisers). `fpga/soc_test` now uses the same top and XDC as the main flow. No bitstream was built.

> **R17 (2026-12-14):** the application UART is a basic 8N1 TX / RX UART; the R13 modem pins and the OUT1#/OUT2# LEDs are removed again (Basys 3: PMOD JA 3/4/7–10 and LED2/LED3 unused; ZCU102: PMOD1 2–7 unused, LED3 off, ILA `probe2` bit 5 tied 0). Check 8 of both board benches now checks that an MCR write is ignored (reads 0). Both board simulations must be re-run on the R17 RTL.

## 6. Hardware tests and results (Basys 3 + Pi 4, 2026-11-14)

All tests follow `Full-Guide.md` Parts K–M. Before each boot test the result words are cleared through the debugger (RAM keeps its content across btnC, so an old PASS could otherwise be read).

### 6.1 Bring-up checks (Part K)

| Check | Expected | Result |
|---|---|---|
| K.1 Pi banner on its UART | `RPI4-SPI-SLAVE ready: SPI mode 3 slave, CS=GPIO24 SCLK=GPIO25 MISO=GPIO23 ...` | seen |
| K.2 Pi commands | `STAT` → `ARMED=0 SENT=0 REM=0`; `TIME` → `margin=OK` | `worst_reaction_ns=79 budget_ns=2000 margin=OK` |
| K.3 Debugger answers after btnC | `A 80010000` → `A 0x80010000 ]`, `R` → a value | seen |
| K.4 SoC drives SPI with no stream armed (optional step) | `R` at 0x8001_7FFC → `0x000000e1` (E1) | no separate record; the same E1 path is checked in the board simulation (§5, check 5) and was hit on the bench whenever the Pi was not armed (`Full-Guide.md` P, E1a) |

### 6.2 Test 1: `boot_e2e` (Part L)

`boot_e2e.elf` (suite 09's test program) has code and an expected-values table in IRAM and the same table as initialised data in DRAM. It writes `0x600DB007` to 0x8001_4000 only if both chunks arrived intact; otherwise `0xBAD0_00ii`.

| Run | Stream | Expected | Result |
|---|---|---|---|
| Mode 0 | `make_image.py --mode 0`, 248 bytes | `R 0x600db007` at 0x8001_4000; `R 0x00000000` at 0x8001_7FFC; Pi `ARMED=248 SENT=248 REM=0` | **PASS** |
| Mode 1 | `--mode 1 --ext bootrom_ext.elf`, 620 bytes (ext ROM at 0x8000_7C00 + test) | `0x600db007`, error 0, `SENT=620 REM=0` | **PASS** |
| Mode 1 repeatability | 5 runs in a row, each re-armed | every run as above | **PASS, 5/5** |
| Negative control | armed, Enter pressed **without** btnC | both words 0, `ARMED=620 SENT=0 REM=620` | as expected: proves the PASS word comes from a real boot |

### 6.3 Test 2: `factorial` (Part M)

`software/factorial.S` reads n from 0x8001_0000 and writes n! to 0x8001_0004. n is written with the debugger before the reset; the program has no data section, so the boot does not overwrite it.

| n | Expected | Result |
|---|---|---|
| 5 | `0x00000078` (120) | **PASS** (`R 0x00000005`, `R 0x00000078`) |

### 6.4 What the hardware tests cover

| Feature | Covered by |
|---|---|
| Reset → boot ROM at 0x1000 → SPI loader | 6.2 |
| SPI master at 250 kHz, mode 3, registered CS on the board | 6.2 (every byte checked by the program's table) |
| Stream format, chunk copy into both RAMs, jump to entry | 6.2 (IRAM code + DRAM table), 6.3 |
| Second-stage ROM (mode 1) | 6.2 mode 1, 5 runs |
| Boot error reporting (E1) and debugger read-back | 6.1 K.4 (see note there) |
| Core executes loaded code: loads, stores, branches, loops, multiplication by shifts/adds | 6.2, 6.3 |
| Debugger: banner, `A`, `R`, `W` over the USB-UART | all tests |
| Pi partner: arming over its UART, serving a stream, `STAT`, `TIME` | all tests |

Not covered on hardware: interrupts, the application UART, GPIO, the FT1248 debugger link, debugger halt/resume, stepping and trace, and every session-3 RTL change. The repository has bench procedures for several of these (`fpga/PERIPHERAL_VERIFICATION_GUIDE.md`, `fpga/STEP_AND_CLOCK_DIV_VERIFICATION_GUIDE.md`, `software/step_test.S`, `trap_test.S`, `spi_test.S`), but no recorded bench results for them.

## 7. Boot partner validation (simulation and host, 2026-12-08)

| Test | Result |
|---|---|
| `make -C software/rpi4_spi_slave test`: `test_slave_core` (slave algorithm) | 33/33 PASS |
| same: `test_protocol` (serial protocol: length 0 and > 96 KB → `E2` with the old stream kept, timeouts → `E3` and the slave disarmed, `STAT`/`TIME`, two loads back to back, command keywords inside a payload treated as data) | 9/9 PASS |
| `software/rpi4_spi_slave/sim/run_sim.sh`: the real SoC SPI master RTL (`spi_apb.sv`, `spi_controller.sv`, `spi_fifo.sv`) and the loader's APB sequence against a timed model of the Pi slave, two images back to back, registered CS | SCKDIV 99 with Pi poll 200 ns / latency 300 ns: **PASS** (256/256 bytes, 0 errors); poll 1,000 ns / latency 500 ns: **PASS** |
| same, expected-failure controls | SCKDIV 24 (1 MHz SCLK) with the slow Pi: **fails as expected** (too fast for a software slave); `+OLD_RXPOLL` (the old RXDATA polling): **hangs as expected** (a byte is lost: the RXDATA read race, see §8) |

## 8. Issues found during bring-up

| Issue | Found by | Resolution |
|---|---|---|
| **SPI RXDATA read race** in `spi_apb`: a read of RXDATA can pop a byte while reporting "empty" if the byte arrives between the APB setup and access edges | the SPI master vs Pi model simulation (§7) | the loader waits on the RX-watermark interrupt bit, then reads RXDATA once (`loader.S`); an RTL fix in `spi_apb` is recommended |
| SPI clock too fast for a software slave (1 MHz) | Pi timing analysis (`TIME`) and §7 | loader SCKDIV 24 → 99 (250 kHz), 2 µs per bit |
| RAMs capped at 64 words under `SYNTHESIS` (Vivado defines it) | FPGA build | cap moved to `SOC_LINT_SMALL_RAM` (lint only) |
| ZCU102 clock pin straight into the MMCM (placement error) | Vivado | `IBUFDS → BUFG → MMCM` |
| Pi firmware never starts `kernel8.img` without `bcm2711-rpi-4-b.dtb` | Pi firmware log (`uart_2ndstage=1`) | DTB added to the SD card files (`make firmware`) |
| Typing in a terminal did not reach the debugger on this bench | bench | `dbg.py` sends complete CR-terminated commands |
| A SoC reset never rewinds the Pi stream | bench, suite 09 s7 | documented rule: one `make_image.py` per reset |

The full list of bench pitfalls with signatures and fixes is in `Full-Guide.md` Part P.

## 9. Limitations and what has to be repeated

1. **Re-run on the frozen RTL.** After the team review and the RTL freeze (`changes_s3.md` §10.7), build both bitstreams from the tagged RTL and repeat §6 (K.1–K.4, L.1–L.3, M) on the Basys 3. Record the date, the Git tag and the bitstream header here.
2. **Basys 3 timing.** The last build failed by 0.353 ns at 50 MHz. The frozen RTL must pass the timing gate before a bench re-run. If it does not, options are: pipeline the trap/redirect → ROM enable path, or run the FPGA at a lower clock for the board (not a change to the SoC).
3. **ZCU102 bench run.** Built and simulated, not yet run on the board (`Full-Guide.md` Part Q).
4. **More hardware coverage** (optional): interrupts, GPIO, the application UART and debugger stepping, using the existing guides, with results recorded in this report.

## 10. How to reproduce

```bash
# simulation (this report, §5 and §7)
bash fpga/sim/run_sim.sh
make -C fpga/zcu102 sim
make -C software/rpi4_spi_slave test
bash software/rpi4_spi_slave/sim/run_sim.sh
# hardware (§6): Full-Guide.md Parts A-M
```

## 11. Relation to the sign-off checklist

| Item | How this report contributes |
|---|---|
| 9.9 FPGA validation report | this document: boards (§2), tests (§5–§7), results (§1, §6) |
| 6.9, 6.10 boot | hardware confirmation of the mode-0 and mode-1 stream boot (simulation evidence: `testplan/boot_flow.md`) |
| 1.15 / G7 | the FPGA timing failure (§4) is an early warning for the CSR → trap → fetch path at the 100 MHz ASIC target |
