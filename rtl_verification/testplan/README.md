# 1TOPS SoC verification testplan

**Checklist item:** 1.14, "Verification plan (testplan) written: feature to test to coverage-item mapping across all five verification phases".
**Written:** 2026-12-08, against the working tree of branch `bootrom-flow` (base `main` `b921e29` + the session-3 changes in `changes_s3.md`, RTL changes R1–R9 under team review).
**Status of the results quoted:** Questa 2023.4_5 runs `regression_logs/20261207_211356/` (`LONG=1`) and `regression_logs/20261208_082224/` (arch). Sign-off results must come from VCS (EDA tool list) on the frozen RTL.

Every test named here was checked against its testbench or runner while this plan was written. Where a testbench does less than its name, README or checklist entry says, the plan says so in a **Gaps** table instead of repeating the claim.

## 1. Documents

| File | Content | Gate |
|---|---|---|
| [phase1_unit.md](phase1_unit.md) | Phase 1: unit benches of the core (ALU, branch, decoder, hazard, register file, immediates, sub-word) | G4 4.1–4.9 |
| [phase2_core_sanity.md](phase2_core_sanity.md) | Phase 2: the core running directed stress programs with protocol, trap and liveness checkers | G4 4.10–4.14 |
| [phase3_core_sw_random.md](phase3_core_sw_random.md) | Phase 3: compliance tests vs Spike, benchmarks, random streams, latency randomisation | G5 5.1–5.10 |
| [phase4_soc_coreless.md](phase4_soc_coreless.md) | Phase 4: fabric, peripherals and the uncore with a bus-master VIP instead of the core | G6 6.1–6.8, 6.14, 6.18 |
| [phase5_full_soc.md](phase5_full_soc.md) | Phase 5: full SoC with firmware, VIPs, resets and long runs | G6 6.9–6.19 |
| [debugger.md](debugger.md) | debugger subsystem, block and full-SoC (cross-phase) | supports G4–G6 |
| [boot_flow.md](boot_flow.md) | SPI stream boot: ROM loader, stream format, partner, resets (cross-phase) | G6 6.9–6.11, 6.14 |
| [coverage_plan.md](coverage_plan.md) | coverage plan per workbook item (G4/G5/G6/G9): coverage items, goals, runs, evidence; implementation and decisions in [coverage_impl.md](../coverage_impl.md) | 4.1–4.14, 5.3, 5.6, 5.8–5.10, 6.2–6.16, 9.7 |

Test IDs: `U-` unit, `C-` core sanity, `S-` software/random, `X-` SoC without core, `F-` full SoC, `D-` debugger, `B-` boot. Gap IDs: `G1-n` … `G6-n`, `GD-n` (debugger).

## 2. The five phases

| Phase | What is verified | DUT | Main checking method | Benches |
|---|---|---|---|---|
| 1 Unit | each core unit on its own | one module | UVM scoreboard with a spec reference model; exhaustive directed benches | `unit_verification/`, `rtl_verification/final_tests/01_core_modules/` |
| 2 Core sanity | the core with memories, interrupts, stalls | SoC running assembly programs | self-checking programs (`tohost`), SVA protocol/trap/invariant checkers, LSU re-issue counter, watchdog | `rtl_verification/final_tests/02_pipeline_hazard_stress/` |
| 3 Core + SW + random | ISA compliance, benchmarks, random streams, random latency | `riscv_cpu` + testbench RAM | Spike signature comparison; self-checking tests and benchmarks | `rtl_verification/standard_core_tests/`, `rtl_verification/final_tests/03_cpu_core_arch/` |
| 4 SoC without core | fabric, decode, registers, peripherals, interrupts, traffic | uncore with an AHB master VIP; single peripherals with the APB VIP | UVM scoreboard + RAL model, peripheral VIPs, SVA, liveness checker | `SoC_verification/unit_tests/`, `SoC_verification/soc_coreless/`, `rtl_verification/final_tests/04_bus_fabric/` |
| 5 Full SoC | boot, firmware, end-to-end interrupts, resets, long runs | `riscv_soc_ahb` | firmware self-checks via mailbox, VIPs, protocol and liveness checkers, RAM oracle (boot) | `SoC_verification/soc_full_core/`, `rtl_verification/final_tests/05, 06, 07, 08, 09` |

## 3. How results are judged

- Every simulation is judged from its log by `scripts/check_sim_log.sh`: PASS only if the test's pass marker is present **and** no failure marker is (simulator errors/fatals, `UVM_ERROR`/`UVM_FATAL` > 0, SVA errors, FAIL/TIMEOUT/ABORT/deadlock/starvation, `[TB ERROR]`). The tool's command-line echo is not scanned.
- Known-bug markers: `XFAIL{id}` (bug reproduced as expected) and `XPASS{id}` (bug gone: remove the tag). Today no XFAIL tag is left in any suite.
- A step that cannot run for an environment reason (Spike or test sources missing) reports "not run" (exit 3), never PASS.

## 4. Running everything

```bash
module load mentor/questasim/2023.4_5            # until the VCS port
make -C rtl_verification/SoC_verification/soc_full_core firmware
make -C rtl_verification/final_tests/09_spi_boot_e2e streams
make regress                                     # 137 steps, one per test case
LONG=1 make regress                              # + the 3 long runs (liveness, 6.18)
BOARD=1 make regress                             # + the Basys 3 / ZCU102 board-top sims (iverilog, ~2.5 h)
SETS=core make regress                           # core groups only (SETS=soc: SoC groups only)
ONLY=spi_boot make regress                       # steps whose name contains "spi_boot"
make regress_list                                # group, name and command of every step
cat rtl_verification/regression_logs/latest_summary.txt
```

Since 2026-12-15 every regression step is one test case, named `<group>_<area>_<what it
checks>`. The old bundled steps map to the new groups as follows (`make regress_list` gives
the exact step list):

| Old step (until 2026-12-15) | New steps (group: name prefix) | Phase | Plan |
|---|---|---|---|
| `unit_uvm` | `core_unit`: `core_unit_*` (15 UVM tests) | 1 | phase1 |
| `suite01_core_modules` | `core_unit`: `core_unit_*_directed_*`, `core_unit_decoder_exhaustive_*` | 1 | phase1 |
| `core_config_a`, `core_config_b` | `core`: `core_iss_random_programs_*` | 1–3 | core_verification/README.md |
| `suite02_pipeline` | `core`: `core_asm_*`, `core_ahb_error_*`; `soc`: `soc_asm_back_to_back_apb_*`, `soc_asm_unmapped_holes_*` | 2 | phase2 |
| `suite02_latency_sweep` | `core_random`: `core_random_asm_programs_*` (one step per latency : freeze config) | 2, 3 | phase2 |
| `suite03_arch` | `core`: `core_arch_subset_*` | 3 | phase3 |
| `std01..06_*` | `core_std`: `core_std_*` | 3 | phase3 |
| `arch/berkeley/torture_waitrand_s1..3` | `core_random`: `core_random_*_0_to_4_ram_wait_states_seed*` | 3 | phase3 |
| `suite04_bus_fabric` | `soc_unit`: `soc_unit_ahb_mux_*`, `soc_unit_ahb_apb_bridge_*` | 4 | phase4 |
| `suite05_peripherals` | `soc`: `soc_asm_{gpio,uart,clint,plic}_*`, `soc_sysctrl_boot_*`; `soc_unit`: `soc_unit_rconvcotm_*` | 5 (+ boot) | phase5, boot_flow |
| `suite06_debugger`, `suite08_debugger_ver` | `soc_unit`: `soc_unit_debugger_*`; `soc`: `soc_debugger_*` (now including the HWSTRB bench) | 4/5 | debugger |
| `suite07_benchmarks` | `soc`: `soc_c_*` | 5 | phase5 |
| `suite09_spi_boot` | `soc`: `soc_spi_boot_*` (one step per scenario) | 5 | boot_flow |
| `uvm_soc` | `soc_unit`: `soc_unit_{gpio,clint,plic,sysctrl,uart,spi}_*`; `soc`: `soc_coreless_*` (Phase 4), `soc_fw_*` (Phase 5) | 4, 5 | phase4, phase5, boot_flow |
| (not in the regression before) | `soc_board`: Basys 3 / ZCU102 top checks, SPI master vs Pi 4 slave model, Pi firmware host tests | 5 | boot_flow (G6-3) |

The traceability table below still names the old steps; read them through this mapping.

## 5. Traceability: checklist item → tests → evidence

Status column: the state of the evidence in this plan, not the checklist cell. **Met** = tests exist and pass (Questa); **Partial** = some of the criterion is not covered; **Open** = not done.

### G4 (Phases 1–2)

| Item | Criterion (short) | Tests | Evidence | Status |
|---|---|---|---|---|
| 4.1 | unit TB for PC unit | none at unit level; core level: C-CTL-1/2, C-EXC-3, C-RST-1, S-ARCH-2 | — | **Partial** (G1-1) |
| 4.2 | decoder: every opcode + funct combination, cross coverage | U-DEC-1..3 | `unit_uvm`, `suite01` (1,557,092 words) | Met (coverage number not archived) |
| 4.3 | register file: x0, same-cycle read/write | U-RF-1, U-RF-2 | `unit_uvm` | Met |
| 4.4 | ALU vs model, corners, shifts 0/1/31/>31 | U-ALU-1, U-ALU-2 | `unit_uvm`, `suite01` | Partial (G1-2, G1-3) |
| 4.5 | branch: full compare matrix | U-BR-1, U-BR-2 | `unit_uvm`, `suite01` | Met |
| 4.6 | MDU | — | — | N/A (RV32I) |
| 4.7 | MIU: all size × offset, signed/unsigned | U-SUB-1..3; C-LS-1/2; S-ARCH-3 | `suite01`, `suite02`, `std01` | Partial at unit level (G1-5) |
| 4.8 | hazard logic: rs1/rs2/both, ALU/LOAD/STORE-to-use | U-HAZ-1..5 | `unit_uvm` | Met |
| 4.9 | unit regression 100 % pass, coverage report | all U- items | `unit_uvm` seeds 1–3 PASS | Partial (no archived coverage report) |
| 4.10 | core sanity TB: I/D-MEM, IRQ stimulus, checker | suite 02 environment | phase2 §1 | Met |
| 4.11 | one self-checking test per class | C-HAZ, C-CTL, C-LS, C-BUS; arithmetic via S-ARCH-1 | `suite02`, `std01` | Met (G2-3 note) |
| 4.12 | reset PC, IRQ at clean boundary, `mtvec`, `mepc` | C-IRQ-1/2, C-EXC-1..3, C-RST-1, `trap_entry_checker` | `suite02`, sweep | Met |
| 4.13 | RAW, WAR, WAW, control, structural hazards | C-HAZ-1..5, C-CTL-1/2, C-BUS-2 | `suite02`, sweep | Met |
| 4.14 | 100 % base-ISA opcode coverage, load/store sizes | coverage_plan §1 (`core_cov`) | — | **Open**: model implemented, not measured |

### G5 (Phase 3)

| Item | Criterion (short) | Tests | Evidence | Status |
|---|---|---|---|---|
| 5.1 | ISS comparison, clear fail on mismatch | S-ARCH-1..7 (Spike signatures) | `std01` 45/45 | Met |
| 5.2 | official ISA tests 100 % (rv32ui) | S-ARCH-1..3, S-BRK-1 | `std01`, `std02` 22/22 | **Partial** (G3-3: Berkeley tests are local re-implementations, 17 rv32ui tests missing) |
| 5.3 | machine-mode trap and interrupt tests | S-ARCH-4/5, C-IRQ-1/2, C-EXC-1..4 (C-EXC-4: access faults, R10) | `std01`, `suite02` | Met |
| 5.4 | riscv-dv integrated | S-RND-1 | `std06` 5/5 | **Partial** (G3-1: not riscv-dv) |
| 5.5 | riscv-dv regression, N seeds agreed with coach | — | one fixed seed | **Open** (G3-1) |
| 5.6 | memory latency randomisation, flush/back-pressure | S-LAT-1, S-ARCH-7, S-BRK-2, S-RND-2 | sweep 135/135, waitrand steps | Met (Questa; VCS re-run needed) |
| 5.7 | Dhrystone/CoreMark with score | S-BM-1..3 | 0.71 DMIPS/MHz; CoreMark ≈ 0.75/MHz (1 iteration) | Met (G3-6 note) |
| 5.8 | instruction, hazard, delay-bucket coverage | coverage_plan §2 (`core_cov`) | — | **Open**: model implemented, not measured |
| 5.9 | core code coverage ≥ 95 % | coverage_plan §2 | — | **Open**: flow ready (`COV=1`), not measured |
| 5.10 | P0/P1 bugs fixed and re-verified | N2, N3, N8, N9, N10, N11 regression checks | all pass | Partial: team approval pending; **G3-5** (misaligned load/store) fixed by R14, verification pending |

### G6 (Phases 4–5)

| Item | Criterion (short) | Tests | Evidence | Status |
|---|---|---|---|---|
| 6.1 | UVM SoC TB: master agent, IRQ VIP, peripheral VIPs, coverage | phase4 §1 | — | Met (AHB master, not AXI) |
| 6.2 | 100 % registers read/written, RW/RO/W1C | X-IP-1..6, X-SOC-1, X-SOC-11, F-SYS-1 | UVM 1–6, 7, 28 | Met |
| 6.3 | register field coverage | X-SOC-11, coverage_plan §2.3 | UVM 28 | Met by the test's own bin check; % not archived |
| 6.4 | TX and RX per peripheral against its VIP | X-IP-1/5/6, X-SOC-4, F-GPIO-1, F-UART-1, F-SPI-1, F-P05-1/2 | UVM, suite 05 | **Partial** (G4-1 UART RX, G4-2 SPI VIP) |
| 6.5 | every interrupt source end to end, masking, priority | X-IP-1..3, X-SOC-4..6, F-IRQ-1..3, F-P05-3/4 | UVM, suite 05 | Met |
| 6.6 | bus bridge: ordering, responses, alignment, byte enables | X-FAB-1..5, X-SOC-2, X-SOC-10 | suite 04, UVM 8, 27 | Met |
| 6.7 | every range hit, unmapped returns the defined error | X-SOC-3, D-SOC-11, C-AF-SOC (core faults via the real uncore) | UVM 9, suite 08 S11.1, suite 02 | Met after R11 (AHB ERROR); pending G1 1.8 text and the server re-run |
| 6.8 | long random peripheral traffic + interrupts | X-SOC-8, X-SOC-15 | UVM 14, 32 | Met |
| 6.9 | boot from internal ROM | B-E2E-1/3/4, B-SYS-1, B-SOC-1 | suite 09, suite 05, UVM 24 | Met (wording G6-1) |
| 6.10 | boot from external SPI | B-E2E-2/8/9, B-SYS-2, B-SOC-2 | suite 09, suite 05, UVM 25 | Met (wording G6-1) |
| 6.11 | SRAM load / remap | B-E2E-1/2 (SRAM loaded from SPI), X-SOC-7, F-SYS-1 (remap) | suite 09, UVM 13 | Met |
| 6.12 | bare-metal C: march, walking ones, interrupts, UART/SPI/GPIO | F-BR-1, F-GPIO-1, F-UART-1, F-SPI-1, F-IRQ-1..3, F-ALL-1, F-C-1..3 | UVM 16–22, 26; suite 07 (log checked by hand, G5-8) | Met |
| 6.13 | trap robustness under load | F-IRQ-4, F-STR-1, C-IRQ-2 | UVM 23, 35; sweep | Met |
| 6.14 | random arbitration, resets, back-pressure, wait states | X-FAB-2, X-SOC-8, X-SOC-12..14, F-RST-1/2, F-STR-1, B-E2E-10, D-BLK-15 | UVM 14, 29–31, 33–35; suite 09 s9; suite 08 | Met |
| 6.15 | address map, interrupt sources, boot modes covered | coverage_plan §3 | — | **Open**: models implemented, not measured |
| 6.16 | SoC code coverage ≥ 95 % | coverage_plan §3 | — | **Open**: flow ready (`COV=1`), not measured |
| 6.17 | full regression clean on the synthesis RTL | F-REG-1 | 27/27 on the uncommitted tree | Open until the freeze |
| 6.18 | no deadlocks in long runs | X-SOC-15, F-LONG-1 | UVM 32 (155,746 liveness checks), 36 (10 M cycles) | Met (Questa; VCS re-run needed) |
| 6.19 | RTL frozen and tagged | F-FRZ-1 | — | Open (after the team review) |

## 6. Consolidated gaps (from the phase plans)

Ordered by impact on sign-off. Nothing here has been changed in the testbenches or the RTL; each item needs a decision or a task.

| # | Gap | Affects | Plan |
|---|---|---|---|
| 0a | **Suite 05 `test_plic` reads its test table from the unmapped gap** (program larger than IRAM): a false PASS before R11, a timeout FAIL since R11 (correct). | 6.5 | G5-9 |
| 0 | **Testbench bug: suite 07 can never fail** (a failing or timed-out C program still gives PASS). Current results were checked by hand and are real passes. | 0.7, 6.12 | G5-8 |
| 1 | **Fixed by R14 (2026-12-10), to be verified:** misaligned loads/stores now trap (cause 4/6, `mtval` = address) and are never issued on the bus. Directed test `test_misaligned_ldst` (suite 02, C-EXC-4); the privilege arch tests `misalign-{lh,lhu,lw,sh,sw}-01` can confirm it against Spike. | 5.10, 5.3 | G3-5 |
| 2 | Simulation results come from Questa; only VCS is accepted. | every G4–G6 item | G3-8, G5-7 |
| 3 | No coverage numbers archived anywhere (core-level functional coverage now implemented, coverage_impl.md). | 4.9, 4.14, 5.8, 5.9, 6.3, 6.15, 6.16 | G2-1, G3-7, G4-4, coverage_plan |
| 4 | "riscv-dv" step is a local generator with one fixed seed; no seed sweep. | 5.4, 5.5 | G3-1 |
| 5 | Torture runner never compares with Spike (only runs it). | 5.4, 5.5 | G3-2 |
| 6 | Berkeley tests are local re-implementations; 17 official rv32ui tests missing. | 5.2 | G3-3 |
| 7 | No unit bench for the PC unit. | 4.1 | G1-1 |
| 8 | UART RX not driven by a VIP; SPI has no VIP. | 6.4 | G4-1, G4-2 |
| 9 | ~~Unmapped access returns OKAY~~ Closed by R11 (AHB ERROR); only the G1 1.8 text is left. | 1.8, 6.7 | G4-3 |
| 10 | Applicable arch tests not run (`fence-01` in std01, `misalign1-jalr`, `Fencei`, privilege misalign branch/jump tests). | 5.2, 5.3 | G3-4 |
| 11 | Unit bench depth: ALU mixed corners, shifts > 31 not counted, immediates, sub-word offsets. | 4.4, 4.7 | G1-2..G1-5 |
| 12 | Dead or unrun checks: suite 06 assertions not bound; `tops_soc_periph_01.S` never run (needs the UART loopback mode and PLIC context 1, both gone since R17 / M-mode PLIC); debugger block SVA only in Verilator. `tb_hwstrb_regression.sv` runs since 2026-12-15 (suite 06 `test_hwstrb`). | quality | GD-2, GD-3, GD-4, G5-3 |
| 13 | Stale documentation: suite 01 README (SHA tests), suite 08 README counts, UVM test titles 24/25, checklist 6.9/6.10 wording. | evidence quality | G1-6, GD-1, G5-2, G6-1 |
| 14 | Boot-mode coverage hole (direct IRAM); Pi-side boot tests not in the regression. | 6.15 | G5-1, G6-3 |

## 7. Maintenance

- A new test gets an ID in its phase plan, a row in §5 if it is evidence for a checklist item, and a regression step (or an existing step's target list).
- When a gap is closed, remove it from the phase plan and from §6 and update §5.
- After the RTL freeze, the status columns must point at the frozen-tag regression and coverage reports.
