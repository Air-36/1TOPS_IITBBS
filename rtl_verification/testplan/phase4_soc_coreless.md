# Phase 4: SoC without the core (G6, items 6.1–6.8, 6.14, 6.18)

**Scope:** the uncore (AHB fabric, AHB-to-APB bridge, memories, peripherals, SYSCTRL, address decode) with the CPU replaced by a bus master VIP, plus each peripheral and fabric block on its own. The checklist allows this phase to run in parallel with Phases 1–3.
**Benches:**
- `rtl_verification/final_tests/04_bus_fabric/` (suite 04): block-level CRV of the 2-master AHB mux and the AHB-to-APB bridge;
- `SoC_verification/unit_tests/` (UVM "Level 1"): one bench per peripheral, APB VIP + peripheral VIP;
- `SoC_verification/soc_coreless/` (UVM "Level 2"): `riscv_soc_ahb` uncore with an AHB-Lite master VIP in place of the core.

**Regression steps:** `suite04_bus_fabric`; `uvm_soc` tests 1–15 and 27–32 (numbering of `SoC_verification/run_regression.sh`).

## 1. Environment (checklist 6.1)

| Part | Files | Role |
|---|---|---|
| AHB-Lite master VIP | `vip/ahb_lite_vip/` | emulates the CPU's bus accesses (single transfers, all sizes, random sequences). The checklist text says "AXI master"; this SoC is AHB-Lite, so the AHB master VIP takes that role. |
| APB VIP | `vip/apb_vip/` | drives each peripheral directly in the Level 1 benches |
| GPIO VIP | `vip/gpio_vip/` | drives GPIO inputs (sequences) and monitors outputs |
| IRQ VIP | `vip/irq_vip/` | monitors the interrupt lines (CLINT timer/software, PLIC external) |
| UART VIP | `vip/uart_vip/` | **monitor only**: decodes characters on the UART TX line |
| RAL model | `soc_coreless/env/soc_ral_model.sv` | register map of every peripheral |
| Scoreboard | `soc_coreless/env/soc_scoreboard.sv` | memory/register reference model for the random traffic |
| Functional coverage | `soc_coreless/env/soc_coverage.sv`, `soc_reg_field_cov.sv` | see §4 |
| Liveness checker | `common/soc_liveness_checker.sv`, instantiated in `tb_soc_coreless_top.sv` | `HREADY` never low for more than 64 cycles; every APB access phase ends within 16 cycles |
| Protocol checkers | `soc_coreless/tb/ahb_protocol_checker.sv` (instantiated); suite 04 `assertions/` for the fabric blocks | AHB-Lite rules on the VIP-driven bus; AHB/APB rules on the mux and bridge |

Pass criteria: `UVM_ERROR : 0`, `UVM_FATAL : 0`, the test's own PASS line, no liveness or SVA error.

## 2. Test items

### 2.1 Bus fabric (suite 04)

| ID | Feature | Test | Check | Checklist |
|---|---|---|---|---|
| X-FAB-1 | AHB mux, core master alone, debugger master alone (20 transfers each) | `tb_ahb_mux_crv.sv` tests 1–2 | port-level data compare against a slave memory model | 6.6 |
| X-FAB-2 | Simultaneous requests: priority, no loss, no mixing (20 rounds) | test 3 | both masters' data and order; AHB checker | 6.6, 6.14 |
| X-FAB-3 | Debugger write committed while the core is held | test 4 | memory content | 6.6 |
| X-FAB-4 | AHB→APB bridge: setup and access phases, 0/2/3 wait states, read and write, 4 peripheral selects | `tb_ahb_apb_bridge_crv.sv` directed 1–4 | `HREADYOUT` low during setup, data, `PSEL`/`PENABLE` sequence | 6.6 |
| X-FAB-5 | Bridge, 50 random transfers | same, CRV part | data, protocol checkers | 6.6 |

### 2.2 Peripherals on their own (UVM Level 1, `unit_tests/`)

| ID | Peripheral | UVM test | Phases checked | Checklist |
|---|---|---|---|---|
| X-IP-1 | GPIO | `gpio_unit_test` (1) | reset values; output direction/value; input via GPIO VIP and APB read-back; rising-edge and falling-edge interrupts with W1C clear | 6.2, 6.4, 6.5 |
| X-IP-2 | CLINT | `clint_unit_test` (2) | reset values; `mtime` counting; timer interrupt via `mtimecmp`; software interrupt via `msip` (IRQ VIP) | 6.2, 6.4, 6.5 |
| X-IP-3 | PLIC | `plic_unit_test` (3) | reset values; disabled source masked; enable + claim; priority arbitration of simultaneous sources; threshold filtering | 6.2, 6.5 |
| X-IP-4 | SYSCTRL | `sysctrl_unit_test` (4) | read-only `SYS_ID` (write ignored); RESET_CTRL reset value and POR W1C; reset vector register; remap control; peripheral reset bit; soft core reset pulse self-clears; removed offsets 0x08/0x10/0x14 read `0xDEAD_BEEF` (R12) | 6.2, 6.11 |
| X-IP-5 | UART (R17: 8N1, 16550 register layout) | `uart_unit_test` (5) | reset values; scratchpad; divisor latches (DLAB); LCR / IER masking; THR-empty and RX-data interrupts, IIR; TX frame on SOUT; RX, overrun, framing error; ignored FCR / MCR / MSR | 6.2, 6.4 |
| X-IP-6 | SPI controller | `spi_unit_test` (6) | clock divider; chip select and mode registers; watermark and interrupt configuration | 6.2, 6.4 |

### 2.3 Uncore with a master VIP (UVM Level 2, `soc_coreless/`)

| ID | Feature | UVM test (number) | Check | Checklist |
|---|---|---|---|---|
| X-SOC-1 | Reset values through the fabric; empty accelerator socket reads 0 with OKAY; interrupt lines idle | `soc_reset_test` (7) | expected values | 6.2 |
| X-SOC-2 | Single read/write to IRAM, DRAM and peripheral registers | `soc_ahb_single_rw_test` (8) | read-back | 6.6 |
| X-SOC-3 | **Address decode**: every mapped window incl. its last word (11 windows), 27 holes (around the ROM, between and after the APB windows, around the EXT socket, the gap between the RAMs, past DRAM, top of memory), remap on and off | `soc_ahb_address_decode_test` (9) | mapped: data path to the right slave, OKAY; hole: **AHB ERROR** on read and write (R11), read data `0xDEADC0DE`, writes dropped | **6.7** |
| X-SOC-4 | GPIO through the fabric: output via AHB, input via GPIO VIP, edge interrupt | `soc_gpio_vip_test` (10) | pin values, interrupt line | 6.4, 6.5 |
| X-SOC-5 | CLINT timer and software interrupt via AHB | `soc_clint_irq_test` (11) | IRQ VIP | 6.5 |
| X-SOC-6 | Peripheral → PLIC → core input: GPIO pin 2 rising edge, threshold and enable masking, claim, complete, de-assertion after clearing the source | `soc_plic_irq_test` (12) | `MExtInt` line, claim ID | 6.5 |
| X-SOC-7 | ROM-to-RAM remap: signature in IRAM, remap on → 0x0000_0000 reads IRAM, remap off → no longer | `soc_sysctrl_remap_test` (13) | read data | 6.11 |
| X-SOC-8 | Concurrency: memory traffic, APB traffic (SYSCTRL, empty socket) and asynchronous GPIO toggling in parallel threads | `soc_concurrency_stress_test` (14) | scoreboard, no hang | 6.8, 6.14 |
| X-SOC-9 | All of the above in one run (8 steps) | `soc_all_suite_test` (15) | as above | 6.2–6.7 |
| X-SOC-10 | Byte and halfword lane isolation in DRAM and IRAM; 8-bit UART register access | `soc_ahb_subword_test` (27) | neighbour bytes unchanged | 6.6 |
| X-SOC-11 | **Every register of every peripheral**: reset value, RW fields with several patterns, unused bits 0, RO ignores writes, W1C (GPIO IP), byte strobes (SYSCTRL, CLINT), side effects (GPIO pins, CLINT/GPIO/PLIC/UART/SPI interrupt lines, SPI TX→RX FIFO and watermark, remap), every field-coverage bin, and all reset values again after a system reset | `soc_reg_all_test` (28) | counted checks, register field coverage 100 % of the defined bins | **6.2, 6.3** |
| X-SOC-12 | System resets during random traffic: 20 resets, 1–16 cycles, a quarter back-to-back; reset values and bus alive after each; clean final phase with 0 mismatches | `soc_reset_traffic_test` (29) | reference model, liveness | 6.14 |
| X-SOC-13 | Same with RAM wait states (resets inside wait states) | (30), `+define+SOC_RAM_LATENCY` | as above | 6.14 |
| X-SOC-14 | Concurrency stress with RAM wait states | (31) | scoreboard, liveness | 6.14 |
| X-SOC-15 | **Long random run**: 300,000 random transfers with interrupt sources toggling | `soc_longrun_traffic_test` (32), long runs only | liveness: 155,746 checks, all passed | **6.18**, 6.8 |

## 3. How to run

```bash
make -C rtl_verification/final_tests/04_bus_fabric test_all
cd SoC_verification && SKIP_LONG=1 bash run_regression.sh     # all UVM tests except the long runs
cd SoC_verification && ONLY="9 28 32" bash run_regression.sh  # selected tests by number
make -C SoC_verification/soc_coreless test_reg_all
make -C SoC_verification/unit_tests/gpio run
```

## 4. Functional coverage

| Covergroup | Items | Used for |
|---|---|---|
| `soc_bus_cg` (`soc_coverage.sv`) | slave target × read/write; transfer size; address region × read/write; unmapped access answered with ERROR (reads: `0xDEADC0DE`), crossed with read/write | 6.7, 6.15 (address map) |
| `reg_read_cg`, `reg_write_cg` | every register read; every writable register written | 6.2 |
| `sysctrl_cg`, `gpio_cg`, `clint_cg`, PLIC/UART/SPI groups, `spi_mode_cg` (SCKMODE × CSMODE) | field value classes (zero / all ones / some; enable and mode combinations; W1C) | 6.3 |

## 5. Status (2026-12-08)

- `suite04_bus_fabric`: PASS.
- `uvm_soc`: 36/36 PASS in the `LONG=1` run (`regression_logs/20261207_211356/uvm_soc.log`), including tests 1–15 and 27–32 of this phase.
- Coverage: collected in the runs, but the percentages are not archived (6.3 comment "coverage percentage not captured").

## 6. Gaps found while writing this plan

| # | Gap | Effect on the checklist | Proposed action |
|---|---|---|---|
| G4-1 | **UART RX is not driven by a VIP.** `uart_vip` is a monitor only. Since R17 `uart_unit_test` bit-bangs RX frames (RBR, LSR.DR, RX interrupt, overrun, framing error) and checks TX frames on SOUT, and suite 05 `test_uart` loops UARTSout back to UARTSin. | 6.4 asks for "TX and RX path for each peripheral against its VIP". | Partly closed by R17 (RX and TX checked by the bench itself); a driver in `uart_vip` is still missing if the VIP itself must do it. |
| G4-2 | **SPI has no VIP.** SPI data transfer is checked by `soc_reg_all_test` (TX→RX loopback frames), the full-SoC flash model test (Phase 5) and the boot partner model (boot plan); the Level 1 SPI test checks registers only. | 6.4 is weaker for SPI. | Accept the slave models as the SPI "VIP" (state it in 6.4), or add a mode-0..3 SPI slave VIP to `unit_tests/spi`. |
| G4-3 | **Closed 2026-12-09 (R11):** unmapped accesses now get an AHB ERROR response; X-SOC-3, X-SOC-11 (`chk_err`), X-SOC-12..15 (traffic reads of holes) and suite 08 S11.1 expect it. | 6.7 can close once the G1 1.8 text says "ERROR" and the Questa/VCS run passes. | — |
| G4-4 | Coverage percentages are not stored anywhere. | 6.3 and 6.15 need a number. | Run with coverage on the frozen RTL (VCS/urg, or Questa until the port) and archive the report under `SoC_verification/regression_logs/`. |
| G4-6 | `soc_coreless/tb/apb_protocol_checker.sv` exists but the coreless top does not instantiate it, so APB rules are not checked in the Level 2 tests (the full-SoC top does instantiate its APB checker). | 6.6 evidence is weaker for the coreless runs. | Instantiate it in `tb_soc_coreless_top.sv`. |
| G4-5 | Suite 04 checks the mux and bridge with 20–50 transfers per class, no functional coverage. | Low depth, but the same blocks see millions of transfers in X-SOC-12..15 and Phase 5. | Accept; mention in 6.6 evidence. |
