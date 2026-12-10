# Coverage plan (checklist 4.9, 4.14, 5.8, 5.9, 6.3, 6.15, 6.16)

This file defines the coverage items behind the feature-to-test tables of the phase plans, what exists today, what is missing, and how the numbers are to be produced for sign-off.

**Rule for all coverage numbers:** measured on the **frozen RTL** (after `changes_s3.md` §10, step 6), with the approved simulator (**VCS + urg/Verdi**; the EDA tool list accepts no other simulator for sign-off). Until the VCS port exists, Questa runs (`vcover`) are dry runs to find holes early.

## 1. Summary

| Checklist | Goal | Model / source | Collected today? | Status |
|---|---|---|---|---|
| 4.9 | unit regression with coverage report | `unit_verification/*/..._coverage.sv` + code coverage | `make -C unit_verification COV=1` (Questa `+cover=bcesf`, merged UCDB, `cov/report.txt`) | infrastructure exists, **no archived report** |
| 4.14 | 100 % base-ISA opcode coverage; all load/store sizes | **missing** (G2-1) | no | open |
| 5.8 | instruction, hazard and protocol delay-bucket coverage | **missing** at core level; hazard unit coverage exists only at unit level | no | open |
| 5.9 | core code coverage ≥ 95 % (statement, branch, toggle), written waivers | code coverage over Phases 1–3 | no switch in the core benches | open |
| 6.3 | register field coverage | `soc_reg_field_cov.sv` (§2.3) | sampled in `soc_reg_all_test`; **no UCDB saved** | test passes "all bins hit" by its own check; number not archived |
| 6.15 | address map, interrupt sources, boot modes | `soc_coverage.sv` `soc_bus_cg`; `soc_full_coverage.sv` | sampled; **no UCDB saved** | open (G5-1 boot-mode hole) |
| 6.16 | SoC code coverage ≥ 95 %, written waivers | code coverage over Phases 4–5 + suites 05–09 | no switch | open |

## 2. Functional coverage items

### 2.1 Unit level (exists, `unit_verification/`)

| Unit | Covergroup | Items |
|---|---|---|
| ALU | `alu_cg` | operation (10); operand a and b corner classes (0, 1, −1, max positive, min negative, other); sign pairs (4); shift amount 0/1/31; operation × a, operation × b |
| Branch unit | `branch_cg` | funct3 (6 + invalid) × Zero × Less × LessU |
| Controller | `controller_cg` | opcode (11) × funct3 (8) × funct7[5] |
| Hazard | `hazard_cg` | ForwardA/B (none, W, M); rs1/rs2/both hazards; load-use; CSR-use; stall/flush combinations; StallIFU, StallF, StallD, FlushE; rs1 × rs2 |
| Register file | `regfile_cg` | write enable; write address; read addresses 1/2; debug address; same-address read/write |

To add (Phase 1 gaps G1-2, G1-3): ALU `cp_a × cp_b` per operation; shift amounts ≥ 32.

### 2.2 Core level (to be written: one shared monitor for Phases 2 and 3)

A passive `core_retire_cov` module bound to `riscv_cpu`, sampling on every retired instruction (`InstrRetired`) and on every bus transfer, used in suite 02 and all `tb_core_*` benches. Coverage merged over suite 02, the arch tests, Berkeley, torture and the benchmarks (with and without random wait states).

| Covergroup | Items | Checklist |
|---|---|---|
| `cg_instr` | every RV32I + Zicsr + Zifencei instruction (37 + 6 + `fence`, `fence.i`, `ecall`, `ebreak`, `mret`, `wfi`); rd = x0 / rs1 = x0 classes | 4.14, 5.8 |
| `cg_ldst` | load/store size (B, H, W) × signedness × byte offset (legal offsets) × target (IRAM, DRAM, APB) | 4.14, 5.8 |
| `cg_branch` | each branch × taken / not taken × direction (forward/backward); JAL/JALR | 5.8 |
| `cg_hazard` | forwarding source (M, W) × operand (rs1, rs2); load-use; CSR-use; distance 1/2/3 RAW; flush after taken branch/jump/trap | 5.8 |
| `cg_trap` | cause (0, 2, 3, 11, timer, software, external) × pipeline state at entry (bubble, stall, load/store in M, branch in E) | 5.8, 4.12 |
| `cg_csr` | CSR address × operation (RW/RS/RC, register/immediate, rs1 = x0) | 5.8 |
| `cg_bus_delay` | wait states per transfer bucketed (0, 1, 2–3, ≥ 4) × requester (IFU, LSU) × read/write; debugger stall length buckets | 5.8 ("protocol delay buckets") |

Closure goal: 100 % of `cg_instr` and `cg_ldst` (4.14); all bins of the other groups or a written waiver per hole (5.8).

### 2.3 SoC level (exists, `SoC_verification/`)

| Covergroup | File | Items | Checklist |
|---|---|---|---|
| `soc_bus_cg` | `soc_coreless/env/soc_coverage.sv` | slave target × R/W; size; region × R/W; unmapped access answered with ERROR (reads: `0xDEADC0DE`), crossed with read/write | 6.7, 6.15 |
| `reg_read_cg`, `reg_write_cg` | `soc_reg_field_cov.sv` | every register read; every writable register written | 6.2, 6.3 |
| `sysctrl_cg`, `gpio_cg`, `clint_cg`, `plic_cg`, `uart_cg`, `spi_cg` | same | field value classes per register (reset control bits incl. W1C, reset vector, remap (R12: clock mask and scratchpad removed); GPIO enables, outputs, IE and IP W1C; CLINT `msip`, `mtimecmp`; PLIC, UART, SPI fields) | 6.3 |
| `spi_mode_cg` | same | SCKMODE × CSMODE | 6.3 |
| `cg_boot_modes` | `soc_full_core/env/soc_full_coverage.sv` | boot flow: stream [test], stream [ext ROM][test], direct IRAM (no boot pin since R12) | 6.15 |
| `cg_interrupts` | same | timer, software, PLIC external, GPIO: active/inactive | 6.15 |
| `cg_gpio`, `cg_uart` | same | GPIO output/input pattern classes; UART characters | 6.15 |

To add: the direct-IRAM boot bin from a debugger boot (G5-1); boot error outcomes E1/E2 (suite 09 has no covergroup); interrupt source × core state at arrival.

## 3. Code coverage (4.9, 5.9, 6.16)

| Item | Scope | Runs merged | Metrics | Goal |
|---|---|---|---|---|
| 4.9 | `alu`, `branching_unit`, `controller` (+ decoders), `hazard`, `reg_file` | `unit_verification` seeds 1–3 | statement, branch, toggle (+ FSM, expression for information) | reviewed (no number in the criterion) |
| 5.9 | `source/components/*` (the core) | suite 01, suite 02 (+ sweep), standard core tests (+ wait-random), suite 03 | statement, branch, toggle | ≥ 95 % each |
| 6.16 | `source/uncore/*`, `source/main/soc/*`, `source/debugger/*` | UVM 1–36, suites 04–09 | statement, branch, toggle | ≥ 95 % each |

**Exclusion rules (every exclusion needs a written waiver in the report):**
- simulation-only code (`ifndef SYNTHESIS` / `translate_off` blocks, e.g. the 16550 `$write`);
- tie-offs and constant inputs (e.g. the empty accelerator socket outputs, unconnected `ahbinterface.Busy` on the IFU, reserved `soft_periph_rst_n` if it stays unconnected);
- unreachable `default` arms of fully decoded `case` statements (with the reason);
- toggle of constant-by-design bits (unused address bits, reserved register bits that read 0).

**Flow (to be added):** a `COV=1` switch for the suite Makefiles, `run_regression.sh` and the `tb_core_*` runners (VCS: `-cm line+cond+fsm+tgl+branch`, `urg -dir ... -report`), and a merge step in `scripts/regress.sh` that writes one report per checklist item into `regression_logs/<stamp>/coverage/`.

## 4. Order of work

1. VCS port (needed for any accepted number).
2. Add `COV=1` to every flow and the merge step; dry run on today's RTL to list the holes.
3. Write `core_retire_cov` (§2.2) and the missing SoC bins (§2.3).
4. Close holes with tests only (no RTL change after the freeze).
5. Final run on the frozen tag; archive the reports; write the waivers.
