# Coverage plan (sign-off workbook G4, G5, G6, G9)

Source of the criteria: `1TOPS_Signoff_checklist_Silicon_Spartans.xlsx`, tabs G4, G5, G6 and G9. Column text is quoted from the workbook.
Implementation, decisions, checks and design findings: [coverage_impl.md](../coverage_impl.md). Models: `coverage/fcov/`. Flow: `scripts/sim.mk`, `scripts/simshim/`, `scripts/cov_report.py`.

**Rules**
1. **Approved tools.** Accepted numbers come from VCS with urg/Verdi (workbook "EDA Tool List"): `make regress COV=1 SIM=vcs`. Questa runs (`make regress COV=1`) are dry runs that find holes early. Both use the same models.
2. **Frozen RTL.** Numbers are taken on the frozen RTL (6.19) and archived with the regression (`regression_logs/<stamp>/coverage/`: merged database, text and HTML reports, `coverage_summary.md`).
3. **Goals.** Functional coverage is 100 % of the bins of every model, where "bins" excludes only the "not a goal" entries listed in coverage_impl.md §3, each with its reason. Code coverage is ≥ 95 % statement, branch and toggle, where the workbook asks for a number.
4. **Holes.** Each hole is closed by a test (T), by an RTL fix (B), or waived as unreachable (U) with an entry in coverage_impl.md §6 and a tool exclusion that names it. No exclusion exists before the first triage.
5. **Bugs never count as covered.** The models check what they sample against references written from the specifications, and a wrong event is an error, not a bin (coverage_impl.md §4). Open design findings (coverage_impl.md §5, F-1..F-8) are kept out of the goals and listed until they are fixed or decided.

## 1. G4: verification phases 1 and 2 (unit and core sanity)

| # | Checklist item | Signoff criteria (workbook) | Coverage items | Goal | Runs | Evidence | Status |
|---|---|---|---|---|---|---|---|
| 4.1 | Unit TB for PC unit | All directed tests pass; code coverage reviewed | Code coverage of `datapath` fetch logic (PC mux, `pcreg`, BootCycle) and `pl_reg_fd`, `ahbinterface` (IFU); `core_boot`, `core_pipeline` redirect bins | reviewed | suites 01–03, std, UVM | `report_*/code_bydu.txt` (DUs `datapath`, `pl_reg_fd`, `reset_ff`, `ahbinterface`) | Implemented, not measured |
| 4.2 | Unit TB for decoder / control | Directed test per opcode+funct combination passes; opcode × funct3 × funct7 cross coverage closed | `controller_cg` (unit UVM: opcode × funct3 × funct7[5]); `core_retire` mnemonics; `core_exceptions` illegal kinds (8) | 100 % | unit_uvm, suite 01 decoder, suite 02 illegal | `functional.txt` `controller_coverage`, `/core_cov/cg_retire`, `cg_exc` | Unit group exists; core groups implemented, not measured |
| 4.3 | Unit TB for register file | x0-write and same-cycle read/write tests pass | `regfile_cg` (unit); `core_rf_bypass` (distance-3 RAW); `core_retire.cp_rd_x0` | 100 % | unit_uvm, suites | `regfile_coverage`, `/core_cov/cg_rf_bypass` | Implemented, not measured |
| 4.4 | Unit TB for ALU | Matches reference model; corners 0x8000_0000, 0x7FFF_FFFF, 0, −1 and shifts 0/1/31/>31 covered | `alu_cg` (unit); `core_alu_r` (10 ops × rs1 class × rs2 class, 490 bins), `core_alu_i` (294), `core_shift` (amount 0/1/31/mid × sign, register shifts with rs2 ≥ 32) | 100 % | unit_uvm, arch, torture, suite 02 | `alu_coverage`, `/core_cov/cg_alu_r`, `cg_alu_i`, `cg_shift` | Implemented, not measured (unit gaps G1-2/G1-3 now covered at core level) |
| 4.5 | Unit TB for branch unit | Full compare matrix passes; rs1<rs2, rs1=rs2, rs1>rs2 covered signed and unsigned | `branch_cg` (unit: funct3 × Zero × Less × LessU); `core_branch` (6 branches × taken × direction) | 100 % | unit_uvm, std | `branch_coverage`, `/core_cov/cg_branch` | Implemented, not measured |
| 4.6 | Unit TB for MDU | All M-extension funct3 ops covered incl. divide-by-zero | — (no MDU: M-extension removed, round 3 D1; M encodings are illegal and covered as `X_ILL_FUNCT`) | N/A | — | — | N/A (as in the workbook) |
| 4.7 | Unit TB for MIU | All size × offset combinations and signed/unsigned loads covered | `core_ldst`: 8 ops × offset × {retired, misaligned trap}, sign/zero extension both ways, op × IRAM/DRAM | 100 % | suite 02 (subword, misaligned), arch align tests | `/core_cov/cg_ldst` | Implemented, not measured (closes unit gap G1-5 at core level) |
| 4.8 | Unit TB for hazard logic | rs1, rs2 and both-operand hazards; ALU-to-use, LOAD-to-use and STORE-to-use | `hazard_cg` (unit); `core_forwarding` (consumer × source for rs1/rs2, both operands, producer from M), `core_load_use` (load/CSR × rs1/rs2/both × consumer incl. store) | 100 % | unit_uvm, suite 02 hazards, std | `hazard_coverage`, `/core_cov/cg_fwd`, `cg_lwstall` | Implemented, not measured |
| 4.9 | Unit regression 100 % pass | Directed plus constrained random regression: zero failures on the final RTL | Code coverage of the unit DUs over the unit runs (scope `unit`), functional unit groups | reviewed (workbook comment "coverage report to be done") | `make -C unit_verification COV=1 [SIM=vcs]` | `coverage_summary.md` row 4.9 | Flow ready, report to be produced |
| 4.12 | Reset and interrupt entry verified | Fetch starts at RESET_PC; IRQ taken at a clean boundary; mtvec jump and mepc save correct | `core_boot` (+ check C-6); `core_interrupts`, `core_interrupt_deferred` (+ checks C-3, C-4) | 100 % | suite 02 irq, full-SoC UVM | `/core_cov/cg_boot`, `cg_int`, `cg_int_defer` | Implemented, not measured |
| 4.13 | Hazard tests pass at core level | RAW, WAR, WAW, control and structural hazard tests all pass | `core_forwarding`, `core_rf_bypass`, `core_load_use`, `core_pipeline` (stall combinations, redirect × fetch wait), `core_trap_priority`, `core_ebu` (structural: bus arbitration) | 100 % | suite 02, 5.6 sweep | as listed | Implemented, not measured |
| 4.14 | Core sanity coverage met | 100 % opcode coverage for the base ISA; every M op hit once; all load/store sizes hit | `core_retire.cp_mnemonic` (47 retiring legal instructions) + `core_exceptions` X_ECALL/X_EBREAK; `core_ldst`. "Every M op": N/A (no M extension) | 100 % | suite 02, arch, Berkeley, torture | `coverage_summary.md` row 4.14 | Implemented, not measured |

## 2. G5: verification phase 3 (core with software and random streams)

| # | Checklist item | Signoff criteria (workbook) | Coverage items | Goal | Runs | Evidence | Status |
|---|---|---|---|---|---|---|---|
| 5.3 | Privileged / trap tests pass | Minimal machine-mode trap and interrupt tests pass | `core_exceptions` (all causes × direct/vectored, nested), `core_interrupts`, `core_mret`, `core_csr`, `core_csr_warl` | 100 % | suite 02, arch privilege, Berkeley | `/core_cov/cg_exc`, `cg_int`, `cg_mret`, `cg_csr` | Implemented, not measured |
| 5.6 | Memory latency randomisation run | Random grant and response delays; flush and backpressure stress passes | `core_bus` (IFU/LSU × wait bucket 0/1/2–3/4+, LSU dir × size × bucket, ERROR), `core_ebu`, `core_debug_freeze` | 100 % | 5.6 sweep, `--wait-random` runs | `/core_cov/cg_bus`, `cg_ebu`, `cg_extstall` | Implemented, not measured |
| 5.8 | Functional coverage closed at core level | Instruction, hazard and protocol delay-bucket coverage goals all met | **all `core_cov` groups**: instruction (retire, ALU, shift, upper, ldst, branch), hazard (forwarding, rf_bypass, load_use, pipeline, trap_priority), trap (exceptions, interrupts, deferred, mret), CSR (csr, csr_warl), protocol delay buckets (bus, ebu, debug_freeze), boot | 100 % of the bins (not-a-goal list in coverage_impl.md §3) | suites 01–03, std 01–06 (+ wait-random), UVM full SoC | `coverage_summary.md` row 5.8 | Implemented, not measured |
| 5.9 | Code coverage ≥ 95 % on core | Statement, branch and toggle; every exclusion has a written waiver | Code coverage, scope `core` = `source/components/*` + `riscv_cpu` | ≥ 95 % each | all runs merged | `coverage_summary.md` row 5.9; waivers coverage_impl.md §6 | Flow ready, not measured |
| 5.10 | Core bug list closed | All P0/P1 bugs fixed and re-verified | Findings F-1..F-3 (core), F-8 (debug), O-1 from the coverage work | decided | — | coverage_impl.md §5 | Open: decisions needed |

## 3. G6: verification phases 4 and 5 (SoC without core, then full SoC)

| # | Checklist item | Signoff criteria (workbook) | Coverage items | Goal | Runs | Evidence | Status |
|---|---|---|---|---|---|---|---|
| 6.1 | UVM SoC testbench built | … peripheral VIPs and coverage model | UVM collectors (`soc_coverage`, `soc_reg_field_cov`, `soc_full_coverage`) + bound models | — | — | — | Met |
| 6.2 | Register tests pass | 100 % of addressable registers read and written; RW/RO/W1C verified | `soc_reg_field_cov` `reg_read_cg` / `reg_write_cg`; `uart_registers`, `sysctrl_access`, `coredbg_registers` | 100 % | UVM 28 `soc_reg_all_test` | `functional.txt` | Collected, % not archived |
| 6.3 | Register field coverage closed | Field-level functional coverage on enable and mode combinations met | `soc_reg_field_cov` field groups + `spi_mode_cg`; **mode combinations as the hardware uses them**: `uart_character` (word length × stop × parity per direction, FIFO, divisor), `uart_fifo`, `uart_interrupts`, `spi_frame` (mode × bit order × length, CS mode × CSID, delays), `gpio_interrupts`, `plic_config`, `plic_arbitration`, `clint_writes`, `sysctrl_controls` | 100 % | UVM unit tests, coreless, full SoC, suite 05 | `coverage_summary.md` row 6.3 | Implemented, not measured (was "coverage percentage not captured") |
| 6.4 | Per-IP use cases pass | TX and RX path exercised for each peripheral against its VIP | `uart_characters` rx/tx (R17: no modem group), `spi_frame`, `gpio_pins` | 100 % | as 6.3 | as 6.3 | Implemented, not measured |
| 6.5 | Interrupt path verified end to end | Every source from peripheral event to controller input; masking and priority checked | `gpio_interrupts`, `uart_interrupts`, `spi_fifo_irq`, `plic_arbitration` (+ check C-8), `clint_timer`, `soc_interrupt_lines` (source × core state × enabled), `core_interrupts` | 100 % | coreless, full SoC, suite 02/05 | as listed | Implemented, not measured |
| 6.6 | Bus bridge protocol verified | Ordering, responses, alignment and byte enables correct (AHB-Lite) | `apb_transfers` (+ C-11), `soc_write_strobes`, `soc_back_to_back`, `debug_bus_mux` | 100 % | suite 04, coreless, full SoC | as listed | Implemented, not measured |
| 6.7 | Memory map decode verified | Every address range hit; unmapped access returns the defined error | `soc_address_map` (12 targets incl. hole × r/w, remap alias), `soc_data_phase` ERROR r/w (+ check C-7), `soc_bus_cg` (UVM) | 100 % | coreless 9/28, full SoC | `uncore_cov`, `soc_coverage` | Implemented, not measured |
| 6.9–6.11 | Boot from internal ROM / external SPI flash / SRAM load + remap | Core fetches from ROM and reaches main(); … | `soc_boot` (POR / soft / debugger reset × ROM / IRAM / low alias), `core_boot`, `cg_boot_modes` (UVM), `spi_frame` | 100 % | full SoC boot tests, suite 09 | `soc_cov`, `soc_full_coverage` | Implemented, not measured (closes G5-1 through the debugger-reset bin) |
| 6.13 | Trap robustness under load passes | Interrupts during load/store/branch-dense code; nested policy exercised | `core_interrupts` cause × instruction class, nested; `core_interrupt_deferred` | 100 % | full SoC stress, suite 02 | `/core_cov/cg_int` | Implemented, not measured |
| 6.14 | SoC random and stress tests pass | Random arbitration, power-on reset sequences, backpressure and wait states | `soc_resets` (source × bus busy), `soc_back_to_back`, `debug_bus_mux` contention, `core_bus` buckets | 100 % | UVM 29–35, 5.6 sweep | as listed | Implemented, not measured |
| 6.15 | SoC functional coverage closed | Address map, interrupt sources and boot modes all covered | `uncore_cov`, `soc_cov`, `apb_bridge_cov`, UVM `soc_coverage` / `soc_full_coverage`, debugger models (`adp_cov`, `dbg_step_cov`, `ahb_mux_cov`, `coredbg_cov`) | 100 % | all SoC runs | `coverage_summary.md` rows 6.15, dbg | Implemented, not measured |
| 6.16 | SoC code coverage ≥ 95 % | Statement, branch and toggle with written waivers | Code coverage, scope `soc` = `source/uncore/*`, `source/main/soc/*`, `source/debugger/*` | ≥ 95 % each | all runs merged | `coverage_summary.md` row 6.16 | Flow ready, not measured |

## 4. G9: tape-out handoff

| # | Checklist item | Signoff criteria (workbook) | Coverage content | Status |
|---|---|---|---|---|
| 9.7 | Verification report submitted | Coverage summary, regression results and bug list with closure status | `regression_logs/<frozen-tag>/coverage/coverage_summary.md` + HTML; the waiver table and the findings table of coverage_impl.md §5/§6 with their closure | Open |

## 5. Procedure to close

1. **Dry run on Questa:** `make regress COV=1`. Fix every `[FCOV CHECK]` (an RTL bug, or a model error with a note in coverage_impl.md). Decide F-1..F-8.
2. **Triage every hole** of `coverage_summary.md` and the detailed reports as T / B / U (coverage_impl.md §6). Write the T tests; they go into the regression.
3. **Repeat** until all items are PASS or the remaining holes are waived.
4. **Sign-off run on VCS** with `SIM=vcs` on the frozen tag. Run with `FCOV_FINDINGS_FATAL=1` (the models are then compiled with `+define+FCOV_FINDINGS_FATAL`) unless the findings are closed. Archive `regression_logs/<stamp>/coverage/` and fill the workbook Evidence cells with its paths.

## Beyond the workbook (added 2026-12-14)

The workbook lists base-ISA items only. These rows cover the other features the RTL implements; the goal is the same (100 % of the bins, or a written waiver). Details are in coverage_impl.md §3.1, the checks in §4 (C-13..C-23) and the new findings in §5 (F-9, F-10). UART 16550 is not extended (it is being replaced).

| Feature | Coverage items | Goal | Runs | Status |
|---|---|---|---|---|
| Register file use | `core_registers` (x1..x31 as rd / rs1 / rs2) | 100 % | suite 02 `isa_operands_stress` | Open: not run yet |
| Immediates and offsets | `core_ldst_offset`, `core_transfer_offset` (branch to +4092 / −4096, JAL, JALR) | 100 % | suite 02 `isa_operands_stress` | Open: not run yet |
| Zicntr | `core_counters` + checks C-13, C-14 | 100 % | suite 02 `zicntr_stress` (+ 5.6 sweep) | Open: not run yet |
| Zicsr fields, values, read-only writes, ordering | `core_csr_fields`, `core_csr_write_values`, `core_csr_ro_write_trap`, `core_csr_ordering` + checks C-15, C-16 | 100 % | suite 02 `csr_fields_stress`, `trap_corner_stress` | Open: not run yet |
| Interrupt vs exception, WFI × cause | `core_interrupt_vs_exception`, `core_interrupts.cp_wfi_cause` | 100 % | suite 02 `trap_corner_stress` | Open: not run yet |
| Zifencei (self-modifying code) | `core_fencei_smc` + check C-17 | 100 % | suite 02 `trap_corner_stress` | Open: not run yet |
| CLINT / PLIC / GPIO / SPI / SYSCTRL register maps and corners | `clint_access`, `clint_compare64`, `plic_enable_writes`, `plic_access`, `plic_mextint`, `gpio_access`, `gpio_pin_edges`, `gpio_outputs`, `gpio_corners`, `spi_access`, `spi_interrupt_enables`, `sysctrl_corners` + checks C-18..C-21 | 100 % | UVM unit benches (`unit_tests/<ip>`) | Open: not run yet |
| Debugger links | `dbg_uart_rx`, `dbg_uart_tx`, `dbg_uart_divider`, `ft1248_transitions`, `ft1248_transfers`, `ft1248_nak_backpressure` + checks C-22, C-23 | 100 % | suite 06 `test_adp_protocol` (part 6) | Open: not run yet |
