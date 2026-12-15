# Phase 5: Full SoC (G6, items 6.9–6.19)

**Scope:** the complete SoC (`riscv_soc_ahb`: core + uncore + debugger) running firmware, with peripheral VIPs and models on its pins: boot, bare-metal C software, interrupts end to end, resets and long runs.
**Benches:**
- `SoC_verification/soc_full_core/` (UVM "Level 3": tests 16–26, 33–36 of `run_regression.sh`);
- `rtl_verification/final_tests/05_peripherals/` (suite 05: peripheral programs on the full SoC, SYSCTRL and boot ROM);
- `rtl_verification/final_tests/07_soc_system_benchmarks/` (suite 07: bare-metal C programs with UART output).

The boot flow and the debugger have their own plans: [boot](boot_flow.md) (suites 05 boot test, 09, UVM 24/25) and [debugger](debugger.md) (suites 06, 08).

**Regression steps:** `uvm_soc` (tests 16–26 always, 33–36 with `LONG=1`), `suite05_peripherals`, `suite07_benchmarks`.

## 1. Environment

| Part | Files | Role |
|---|---|---|
| Top | `soc_full_core/tb/tb_soc_full_top.sv` | `riscv_soc_ahb` with firmware images in the RAMs, `+define+SOC_RAM_LATENCY` for wait states |
| Firmware | `soc_full_core/firmware/fw_*.c`, BSP `soc_full_core/bsp/` (`soc_regs.h`) | one C program per test; built with the RISC-V gcc (`make -C SoC_verification/soc_full_core firmware`) |
| `cpu_exec_monitor` | `tb/cpu_exec_monitor.sv` | watches the bus for the PASS/FAIL mailbox (`0xDEADBEEF` = fail, then a fail code in TOHOST; the SYSCTRL scratchpad was removed in R12) and the boot program's PASS word |
| VIPs and models | GPIO VIP (driver + monitor), UART VIP (TX monitor), IRQ VIP, `spi_flash_model.sv` (0x03-read flash), suite 09 `spi_partner_model.sv` (boot stream) | pin-level stimulus and checks |
| Checkers | `tb/ahb_protocol_checker.sv`, `tb/apb_protocol_checker.sv`, `common/soc_liveness_checker.sv` | AHB/APB rules (incl. N3 stability); liveness: bus never hangs, an instruction retires at least every `MAX_NO_RETIRE` cycles while the core runs, a pending enabled interrupt is taken within `MAX_IRQ_WAIT` |
| Scoreboard, coverage | `env/soc_full_scoreboard.sv`, `env/soc_full_coverage.sv` | see §4 |
| Suite 05 SoC bench | `05_peripherals/sim/tb.sv`, programs in `soc_level/src/` | assembly programs, `tohost` pass/fail |
| Suite 07 bench | `07_soc_system_benchmarks/tb_c_bench.v`, `run_c_bench.py`, BSP `bsp/` (crt0, syscalls, UART driver) | C programs print over the UART and end with a `tohost` write; the testbench prints `Exit Code: 0 (SUCCESS)` or `(FAILURE / ABORT)` (see G5-8: the step does not act on it) |

Pass criteria: test PASS line / mailbox PASS; `UVM_ERROR : 0`, `UVM_FATAL : 0`; no protocol or liveness error. Limits scale with RAM latency (`+CYCLE_SCALE`).

## 2. Test items

| ID | Feature | Test (UVM number) / firmware | Check | Checklist |
|---|---|---|---|---|
| F-BR-1 | Bare-metal start-up: arithmetic sanity, SYSCTRL RESET_VEC read/write and SYS_ID, empty accelerator socket, **walking ones and march test on DRAM**, incremental pattern march | `soc_full_bringup_test` (16) / `fw_boot_bringup.c` | firmware self-check + mailbox | 6.12 |
| F-GPIO-1 | Core drives GPIO outputs (0xA5A5 on [15:0]); GPIO VIP answers on [31:16]; two-way handshake | `soc_full_gpio_test` (17) / `fw_gpio_vip.c` | VIP monitor + firmware polling | 6.4, 6.12 |
| F-UART-1 | UART setup (DLAB, 8N1; R17: FCR write ignored), string transmission; THR writes and the decoded serial line on UARTSout (`+UART_SERIAL_CHECK`) | `soc_full_uart_test` (18) / `fw_uart_stream.c` | THR buffer = serial-line buffer = expected string | 6.4, 6.12 |
| F-SPI-1 | SPI controller reads a flash model: 0x03 command, 24-bit address, data bytes | `soc_full_spi_test` (19) / `fw_spi_loopback.c` | read data = model content | 6.4, 6.12 |
| F-IRQ-1 | CLINT timer interrupt to the core and its ISR | `soc_full_clint_test` (20) / `fw_clint_timer_irq.c` | ISR ran, `mcause`, re-arm | 6.5, 6.12 |
| F-IRQ-2 | CLINT software interrupt (`msip`) to the core and its ISR | (21) / `fw_clint_sw_irq.c` | as above | 6.5, 6.12 |
| F-IRQ-3 | GPIO edge → PLIC → core `MExtInt` → claim, clear the GPIO event (W1C), complete | `soc_full_plic_test` (22) / `fw_plic_gpio_irq.c` | ISR, claim ID, line de-asserts | 6.5, 6.12 |
| F-IRQ-4 | Nested/back-to-back timer and software interrupts during load/store/branch-dense code | `soc_full_stress_test` (23) / `fw_nested_irq_stress.c` | firmware checks, liveness | 6.13 |
| F-BOOT-1/2 | Boot from the ROM, SPI stream mode 0 and mode 1 | `soc_full_boot_test` (24, 25) | see [boot plan](boot_flow.md) B-SOC-1/2 | 6.9, 6.10 |
| F-ALL-1 | All peripherals in one program: empty socket, GPIO in/out, UART string, SPI flash read, CLINT timer + PLIC GPIO interrupts | `soc_full_suite_test` (26) / `fw_all_periph_suite.c` | per-phase checks | 6.12 |
| F-RST-1 | 8 SoC resets at random points (1–20 cycles, a quarter back-to-back) while the core runs `fw_nested_irq_stress`; RAMs reloaded during reset; final run to PASS | `soc_full_reset_stress_test` (33) | PASS after the last reset, protocol + liveness throughout | 6.14 |
| F-RST-2 | Same with 2 RAM wait states (resets inside wait states), running `fw_longrun_stress` (20 iterations) | (34) | as above | 6.14 |
| F-STR-1 | IRQ + memory stress with 2 RAM wait states (`fw_longrun_stress`, 40 iterations) | (35) | firmware checks, liveness | 6.13, 6.14 |
| F-LONG-1 | **10 M-cycle long run**: `fw_longrun_stress` with continuous timer and software interrupts | `soc_full_longrun_test` (36), long runs only | PASS + liveness (bus, retire, interrupt) | **6.18** |
| F-P05-1 | GPIO on the SoC: direction toggling, masks, read-back of `0xA5A55A5A` stimulus | suite 05 `test_gpio` / `tops_soc_gpio_01.S` | `tohost` | 6.4 |
| F-P05-2 | UART (R17, 8N1): reset values, divisor latch, TX → RX through the bench loopback (UARTSout wired to UARTSin), RX-data / THR-empty interrupts and IIR, overrun, ignored FCR / MCR / MSR | `test_uart` / `tops_soc_uart_01.S` | `tohost` | 6.4 |
| F-P05-3 | CLINT `mtime`, `mtimecmp`, timer trap | `test_clint` / `tops_soc_clint_01.S` | `tohost` | 6.5 |
| F-P05-4 | PLIC priorities, enables, threshold, claim/complete | `test_plic` / `tops_soc_plic_01.S` | `tohost` | 6.5 |
| F-SYS-1 | SYSCTRL on the SoC (R12 reset controller): synchronised reset release, ID, reset vector default, POR flag, soft core reset to RESET_VEC, peripheral reset, remap on/off | suite 05 `test_boot_sysctrl` tests 1-2 | `REGRESSION SUMMARY: 26 PASSED, 0 FAILED` (whole bench) | 6.2, 6.11 |
| F-C-1 | C program: loop arithmetic, UART print | suite 07 `test_hello` | printed result | 6.12 |
| F-C-2 | C program: 8 × 8 matrix multiply | `test_matmul` | verification vs reference | 6.12 |
| F-C-3 | C program: quicksort of 64 integers | `test_qsort` | sorted-order check | 6.12 |
| F-REG-1 | **Full regression clean on the RTL handed to synthesis** | `LONG=1 make regress` on the frozen commit | 27/27 steps PASS | 6.17 |
| F-FRZ-1 | RTL frozen and tagged | Git tag after the review | — | 6.19 |

## 3. How to run

```bash
make -C SoC_verification/soc_full_core firmware
make -C rtl_verification/final_tests/09_spi_boot_e2e streams          # boot streams for tests 24/25
cd SoC_verification && SKIP_LONG=1 bash run_regression.sh   # all except 32 and 36
cd SoC_verification && ONLY="33 36" bash run_regression.sh
make -C rtl_verification/final_tests/05_peripherals test_all
make -C rtl_verification/final_tests/07_soc_system_benchmarks test_all
LONG=1 make regress                                         # everything, all phases
```

## 4. Functional coverage (6.15)

`env/soc_full_coverage.sv`:

| Covergroup | Items |
|---|---|
| `cg_boot_modes` | boot flow: stream [test] (0), stream [ext ROM][test] (1), direct IRAM (2); no boot pin since R12 |
| `cg_interrupts` | timer, software, PLIC external, GPIO interrupt: inactive/active |
| `cg_gpio` | GPIO output pattern classes ([15:0]) and input classes ([31:16]) |
| `cg_uart` | UART characters received by the VIP |

Address-map coverage comes from Phase 4 (`soc_bus_cg`).

## 5. Status (2026-12-08)

- `uvm_soc` 36/36 in the `LONG=1` run (`regression_logs/20261207_211356/uvm_soc.log`): all Phase 5 tests incl. 33–36.
- `suite05_peripherals` PASS (incl. the ported `tb_sysctrl_boot`, 18 checks); `suite07_benchmarks` PASS (3 programs).
- 6.17 and 6.19 wait for the RTL freeze after the team review (`changes_s3.md` §10.7).

## 6. Gaps found while writing this plan

| # | Gap | Effect on the checklist | Proposed action |
|---|---|---|---|
| G5-1 | *(2026-12-11: the debugger-reset boot is now covered by `soc_cov` `soc_boot` and `core_cov` `core_boot` in every flow incl. suites 08/09.)* `cg_boot_modes` has a "direct IRAM" bin (debugger boot to 0x8000_0000) that no full-SoC UVM test hits; the debugger boot is tested in suite 08 S9/S10 and suite 09 s5, which have no covergroup. | 6.15 ("boot modes all covered") will show a hole. | Sample the bin from the debugger-reset scenario, or add a UVM test that boots through `C 0201`/`C 0101`. |
| G5-2 | UVM test titles 24/25 still say "Internal ROM Diag" and "SPI Flash → IMEM"; with the SPI stream ROM both are SPI stream boots (mode-0 and mode-1 streams). | Misleading evidence names for 6.9/6.10. | Rename the titles in `run_regression.sh`. |
| G5-3 | `soc_level/src/tops_soc_periph_01.S` (PLIC + GPIO + UART together through interrupts) exists but no target runs it. | Unused test. | Add a `test_periph` target or delete the file. |
| G5-4 | Suite 07 has a CoreMark source tree (`src/coremark/`) but no target; CoreMark runs in Phase 3 on the core alone. | Unused code. | Remove it or add `test_coremark` on the full SoC. |
| G5-5 | The firmware uses the empty accelerator socket only as "reads 0"; no test writes then reads it under traffic. | Minor. | Accept (the socket is a tie-off, R9). |
| G5-6 | 6.16 (code coverage ≥ 95 %) has never been measured. | 6.16 open. | See [coverage plan](coverage_plan.md) §3. |
| G5-8 | **Suite 07 cannot fail.** `run_c_bench.py` returns the simulator's exit code, which is 0 after `$finish` whether the program passed, failed (`tohost` odd) or hit the cycle limit (`[TB ERROR]`); the Makefile does not run `check_sim_log.sh`. A failing C program would show as PASS in `make regress`. | Checklist 0.7 (no false PASS); 6.12 evidence. Today's log shows real `[SUCCESS]` / `Exit Code: 0` lines for all 3 programs, so the current results stand. | Judge the log as the other suites do: pipe through `scripts/check_sim_log.sh` with the pass marker `Exit Code: 0 \(SUCCESS\)`, or make the runner return non-zero unless that line is seen. |
| G5-9 | **Suite 05 `test_plic` is a false PASS before R11 and a FAIL after it.** The program (34,196 bytes) is larger than IRAM (32 KB); `soc_level/link.ld` links its test table into the unmapped gap at `0x8000_8000+`. Before R11 those reads returned `0xDEADC0DE` and ended the table walk early (PASS after 13 entries, `urgent_fix.md` V1); with R11 they fault and the run times out. | 6.5 evidence for the PLIC is not real; `suite05_peripherals` now FAILs. | Link `.data` into DRAM in `soc_level/link.ld` and make the suite 05 programs self-checking (`urgent_fix.md` Phase 2); `changes_s3.md` §13.4 item 6. |
| G5-7 | All results are Questa; the EDA tool list accepts VCS only. | Every G6 item needs a VCS re-run. | VCS port (`changes_s3.md` §10.5.5). |
