# Boot flow testplan (Phase 5 items 6.9–6.11, plus 6.14)

**Scope:** the SPI stream boot: the internal boot ROM (`software/bootrom_int/bootrom_int.S` + `software/common/loader.S`, built into the case table of `source/uncore/rom_ahb.sv` by `make -C software rom`), the optional second-stage ROM (`software/bootrom_ext/`, mode 1), the stream format made by `software/make_image.py`, the SoC SPI master (`spi_apb.sv`, `spi_controller.sv`, `spi_fifo.sv`), the reset/boot behaviour of SYSCTRL, and the boot partner (Raspberry Pi 4 bare-metal slave, `software/rpi4_spi_slave/`).

**Benches:**
- `rtl_verification/final_tests/09_spi_boot_e2e/` (suite 09): full SoC + SPI partner model, 18 scenarios;
- `rtl_verification/final_tests/05_peripherals/tb/tb_sysctrl_boot.sv` (suite 05 `test_boot_sysctrl`);
- `SoC_verification/soc_full_core` UVM tests 24 and 25 (`soc_full_boot_test`);
- `software/rpi4_spi_slave/` host unit tests and `sim/tb_spi_pi_slave.sv`;
- FPGA and bench: see `fpga/FPGA_VALIDATION_REPORT.md`.

**Regression steps:** `soc_spi_boot_*` (suite 09, one step per scenario), `soc_sysctrl_boot_strap_rom_and_spi_boot_soft_reset` (suite 05), `soc_fw_spi_boot_rom_loads_*` (UVM). Pi side (since 2026-12-15): `soc_board_spi_master_rtl_vs_pi4_slave_timing_model` (iverilog) and `soc_board_pi4_slave_firmware_core_and_protocol_host_tests`; the Pi on the bench is still manual (G6-3).

## 1. Behaviour under test (from `loader.S`)

| # | Rule |
|---|---|
| R1 | After a system or SYSCTRL soft core reset the core starts at the ROM, 0x0000_1000. After a debugger core reset it starts at 0x8000_0000 and the ROM is not used. |
| R2 | The ROM sets up SPI: SCKDIV 99, mode 3, CS 0, 8-bit MSB first, drains the RX FIFO. |
| R3 | It holds CS low and reads a stream: magic `"BOOT"` (0x544F_4F42, little-endian), then chunks `{addr, size, data}`, then the end marker `{entry, 0}`; then releases CS and jumps to `entry`. |
| R4 | Each chunk must lie entirely in IRAM (0x8000_0000–0x8000_7FFF) or DRAM (0x8001_0000–0x8001_7FFF), size ≤ 32 KB; otherwise error `0xE2`. |
| R5 | A wrong magic gives error `0xE1`. Errors are written to 0x8001_7FFC; CS is released; the core spins; `a0` (magic) and `s0`/`s1` (address/size) stay readable through the debugger. |
| R6 | There is no boot-mode pin (removed in R12). The stream decides the mode (mode 0: `[test]`; mode 1: `[ext ROM][test]`, the ext ROM at 0x8000_7C00 loads the test image). |
| R7 | A SoC reset never rewinds the partner: a reset during or after a boot reads whatever the partner sends next. |
| R8 | The loader waits on the SPI RX-watermark interrupt bit before reading RXDATA once (work-around for the RXDATA read race found with the Pi model). |

## 2. Test items

| ID | Feature | Test | Check | Checklist |
|---|---|---|---|---|
| B-E2E-1 | Mode-0 boot | suite 09 `s1` | PASS word `0x600DB007` at 0x8001_4000; whole stream consumed; one CS window; first fetch 0x1000; CS released; **independent oracle**: every RAM byte equals the stream, nothing written outside the chunks | 6.9 |
| B-E2E-2 | Mode-1 boot through the ext ROM | `s2` | as s1, execution passes 0x8000_7C00 | 6.10 |
| B-E2E-3 | No partner (MISO high) | `s3` | E1 at 0x8001_7FFC, `a0 = 0xFFFF_FFFF`, both read back through the debugger (`A`/`R`) | 6.9 (R5) |
| B-E2E-4 | Chunk outside RAM: gap 0x8000_8000, below IRAM, above DRAM, crossing the IRAM end, crossing the DRAM end, oversize | `s4_gap`, `s4_below`, `s4_above`, `s4_iram_end`, `s4_dram_end`, `s4_oversize` | E2; `s0`/`s1` = rejected address/size; program never ran | 6.9 (R4) |
| B-E2E-5 | Boot, then debugger core reset (`C 0201`/`C 0101`) | `s5` | first fetch 0x8000_0000; **no SPI activity**; program re-runs from RAM and passes | R1 |
| B-E2E-6 | Boot, then SYSCTRL soft core reset | `s6` | first fetch 0x1000; boots again from the reloaded partner | R1, 6.11 |
| B-E2E-7 | System reset without reloading; reset in mid-load | `s7` | (a) E1 with magic 0xFFFF_FFFF; (b) E1 with the mid-stream bytes as magic | R7 |
| B-E2E-8 | Mode-1 boot with the timed Pi 4 partner (poll 200 ns, latency 300 ns) | `s8a` | as s2 | R8 |
| B-E2E-9 | Mode-0 boot with a 5× slower Pi 4 (poll 1000 ns, latency 500 ns) | `s8b` | as s1 | R8 |
| B-E2E-10 | Repeated system resets at random points of the boot, then a clean boot | `s9` (regression default `S9_RESETS=6`, `S9_SEED=1`; also passed locally with 8 resets, seed 7) | clean final boot with the full RAM oracle | 6.14 |
| B-E2E-11 | Debugger core reset, then a SYSCTRL soft core reset written by the debugger | `s10a` | DbgBoot set by the debugger reset (first fetch 0x8000_0000, no SPI) and cleared by the soft reset; halted after the soft reset, `BootCycle` holds PC = 0x1000; then a full s1 boot with the oracle; RESET_CTRL DBG flag sticky until W1C | R1 |
| B-E2E-12 | Debugger core reset starts a debugger-uploaded program that soft-resets the core itself (store to RESET_CTRL) | `s10b` | first fetch after the debugger reset 0x8000_0000 (`BootCycle` holds it while halted); one store to RESET_CTRL; then a full s1 boot from 0x1000 with the oracle; DbgBoot = 0 | R1 |
| B-E2E-13 | Soft core reset while the debugger still holds the core in reset | `s10c` | DbgBoot stays 1 (debugger priority); one core reset; restarts at 0x8000_0000; no ROM fetch, no SPI | R1 |
| B-ROM-1 | The ROM table in `rom_ahb.sv` is the SPI loader | `check_rom` (prerequisite of every suite 09 run) | marker word present, else the suite stops with "run make -C software rom" | — |
| B-SYS-1 | No partner (R12): the system reset is released 2 + 16 clocks after the pad, then the core and peripheral resets; PC in ROM; CS went low; E1; `a0 = 0xFFFF_FFFF`; core stays in ROM | suite 05 `test_boot_sysctrl` test 1 | `[TB ERROR]`-free, `REGRESSION SUMMARY: 26 PASSED` | 6.9 |
| B-SYS-2 | Partner with a 1-chunk stream built in the testbench: CS low, whole stream read (after CS release), IMEM equals the program words, program ran (writes 42 to `0x8001_4000`), error word untouched | test 3 | as above | 6.10 |
| B-SYS-3 | SYSCTRL reset controller (R12): SYS_ID, RESET_VEC default, POR flag; soft core reset pulse with RESET_VEC = IRAM reruns the program; peripheral reset holds the peripherals; remap | test 2 | as above | 6.2, 6.11 |
| B-SOC-1/2 | Mode-0 and mode-1 stream boot in the UVM full-SoC environment (VIPs, protocol and liveness checkers active) | UVM 24, 25 (`soc_full_boot_test`) | `cpu_exec_monitor` sees `0x600DB007` | 6.9, 6.10 |
| B-PI-1 | Pi slave protocol and core algorithm (host build, no Pi) | `make -C software/rpi4_spi_slave test` (`test/test_protocol.c`, `test/test_slave_core.c`) | unit assertions | — |
| B-PI-2 | Real SoC SPI master RTL against a timed model of the Pi software slave, two images back to back, registered CS as on the FPGA | `software/rpi4_spi_slave/sim/tb_spi_pi_slave.sv` (`+SCKDIV +POLL +LAT`, `+OLD_RXPOLL` shows the RXDATA race) | stream received intact | R8 |
| B-FPGA-1 | Boot on hardware (Basys 3 + Pi 4, mode 0 and mode 1) | bench procedure | see FPGA report | 9.9 |

**Remap (6.11):** the SoC supports a ROM-to-RAM remap (SYSCTRL `REMAP_CTRL`, 0x0000_0000 aliases IRAM). The SPI boot flow loads SRAM from the partner and jumps to RAM; it does not use the remap. The remap itself is verified in Phase 4 (X-SOC-7, `soc_sysctrl_remap_test`) and Phase 5 (F-SYS-1).

## 3. How to run

```bash
make -C software rom                                   # only after a loader change
make -C rtl_verification/final_tests/09_spi_boot_e2e streams     # builds mode0.bin, mode1.bin and the bad streams
make -C rtl_verification/final_tests/09_spi_boot_e2e test_all    # 18 scenarios
make -C rtl_verification/final_tests/09_spi_boot_e2e s9 S9_RESETS=8 S9_SEED=7
make -C rtl_verification/final_tests/05_peripherals test_boot_sysctrl
cd SoC_verification && ONLY="24 25" bash run_regression.sh
make -C software/rpi4_spi_slave test
```

## 4. Status (2026-12-08)

- `suite09_spi_boot`: PASS, 15/15 (`regression_logs/20261207_211356/suite09_spi_boot.log`).
- Suite 05 `test_boot_sysctrl`: PASS (18 checks) after the port to the stream ROM (`changes_s3.md` §9.4).
- UVM 24, 25: PASS.
- Mutation check (local Icarus, 2026-11-14, before the round-3 RTL): 10 deliberate loader/RTL mutations, all 10 caught by suite 09.

## 5. Gaps found while writing this plan

| # | Gap | Proposed action |
|---|---|---|
| G6-1 | Checklist 6.9 says "reaches main()" and 6.10 says "boot mode pin = 1: code fetched from the SPI flash model". The boot pin was removed in R12; both modes come from the SPI partner. | Re-word the evidence for 6.9/6.10 to the stream boot (mode-0 and mode-1 streams), and state in the boot spec that there is no boot pin (`changes_s3.md` §14). |
| G6-2 | No boot test uses a plain SPI NOR flash (the loader sends no `0x03` read command). | Only needed if the team decides the ROM must also boot from a bare flash (`changes_s3.md` §10.4.6 item 1); then add a flash-model scenario to suite 09. |
| G6-3 | The Pi-side tests (B-PI-1, B-PI-2) are not part of `make regress`. | Add a `boot_partner` step (host tests + `tb_spi_pi_slave` run). |
| G6-4 | No stream-corruption scenario inside the data (a flipped data bit is not detected by design: no checksum). | Document the limitation in the boot spec (`changes_s3.md` §10.4.6 item 3). |
