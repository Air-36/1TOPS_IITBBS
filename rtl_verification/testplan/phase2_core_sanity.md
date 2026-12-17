# Phase 2: Core sanity (G4, items 4.10–4.14)

**Scope:** the complete 5-stage core (`source/components/`, all units together) running real programs: every instruction class, hazards, reset, traps and interrupts, with bus wait states and debugger stalls.
**Bench:** `rtl_verification/final_tests/02_pipeline_hazard_stress/` (suite 02).
**Regression steps:** `suite02_pipeline` (9 programs, no waits, plus `test_access_fault` on its own core-only bench) and `suite02_latency_sweep` (the same 9 programs under memory latency and stall randomisation, 135 runs; that sweep is also the Phase 3 item 5.6).

## 1. Environment (checklist 4.10)

`testbench/tb_pipeline_stress.sv` instantiates the SoC (`riscv_soc_ahb`: core, AHB fabric, instruction and data RAM, APB peripherals) and loads a program built from `src/*.S` into the RAMs.

| Part | What it does |
|---|---|
| I-MEM / D-MEM | the SoC RAMs. `+define+SOC_RAM_LATENCY=<n>` (Makefile `RAM_LATENCY=0..3`) adds wait states to every RAM access. |
| IRQ stimulus | the CLINT timer, re-armed by the programs (fixed or randomised delays); interrupts land on bubbles, stalls, loads/stores and branches. |
| Back-pressure | `+EXT_STALL_PCT=<0..90>` with `+SEED=<n>` freezes the whole core at random through `ExternalStall` (the debugger's stall input). |
| Result | each program writes `tohost`: 1 = pass, `(code << 1) \| 1` = fail with a numbered fail code. |
| `ahb_protocol_checker` (SVA) | address/control stable while `HREADY` is low; write data stable; one-hot slave select; no X on control. |
| `apb_protocol_checker` (SVA) | `PENABLE` follows `PSEL`; address/control stable in the access phase; one-hot peripheral select. |
| `core_invariants_checker` (SVA) | PC word-aligned; forwarding selects valid; trap entry redirects to `mtvec`; `ExternalStall` freezes all 5 stages; `InstrRetired` never during a stall or trap; debugger core reset holds `core_HRESETn` low. |
| `trap_entry_checker` (SVA + procedural) | `a_reset_pc` (first fetch after reset = `RESET_PC` 0x1000 or `DBG_RESET_PC` 0x8000_0000); `a_trap_clean` (trap only on a valid, unstalled M instruction); `a_mepc_saved`; `a_mepc_nonzero`; `a_trap_vector`; resume check (after `mret` the next retired instruction is the one at `mepc`); `a_irq_latency` (pending enabled interrupt taken within 2,000 cycles). Prints `[TRAP CHECK]` counters. |
| LSU check (procedural, N10) | counts load/store transfers and flags any transfer issued again while its instruction is still in M; prints `[LSU CHECK] n transfers, m re-issued`. |
| `ramxdetector` | flags a read of uninitialised RAM (X). |
| `watchdog` | flags a frozen PC or a trap livelock (same `PCM` trapping forever); `+TIMEOUT_CYCLES` limit. |

**Pass criteria (per run):** `tohost = 1`; no SVA error; `[LSU CHECK] ... 0 re-issued`; `[TRAP CHECK] ... (bad 0)`; no watchdog or X report. Judged from the log by `scripts/check_sim_log.sh`.

## 2. Test items

| ID | Feature | Program (`src/`) / target | Check (fail codes) | Coverage evidence today | Checklist |
|---|---|---|---|---|---|
| C-HAZ-1 | E→E and M→E forwarding on rs1 and rs2 | `hazard_forwarding_stress.S` / `test_hazards` (tests 1–2) | result registers vs expected | — | 4.13 |
| C-HAZ-2 | Load-use stall + forward, load-to-store forwarding | same (3–4) | | — | 4.13 |
| C-HAZ-3 | Deep dependency chains, WAR, WAW (incl. older load), W→D distance 3 | same (5–8) | | — | 4.13 |
| C-HAZ-4 | CSR-use stall at distance 1 and 2, CSR value as store data (`fb245c4`) | same (9) | | — | 4.13 |
| C-HAZ-5 | Store→load→store through RAM; load-use into branches; back-to-back LSU accesses to both RAMs (structural) | same (10–11) | | — | 4.13 |
| C-CTL-1 | Taken branch kills its shadow instructions (no register/memory change) | `branch_collision_stress.S` / `test_branch_collision` | a0 stays 0, memory unchanged | — | 4.13 |
| C-CTL-2 | Not-taken branches flow without bubbles; JAL/JALR link = PC + 4; tight backward loop | same | | — | 4.11, 4.13 |
| C-LS-1 | SB at byte lanes 0–3, SH at lanes 0–1 and 2–3 (`HWSTRB` 0001…1100) | `subword_access_stress.S` / `test_subwords` | read-back of every lane | — | 4.11 |
| C-LS-2 | LB/LBU and LH/LHU sign vs zero extension; read-after-write integrity | same | | — | 4.11 |
| C-BUS-1 | Back-to-back APB writes and reads across GPIO, UART, CLINT | `apb_bus_stress.S` / `test_apb_stress` | read-back values; APB checker | — | 4.11 |
| C-IRQ-1 | Timer interrupt: `mtvec`, `mie.MTIE`, `mstatus.MIE`, `mcause`, `mepc`, clear, `mret`, resume | `interrupt_trap_stress.S` / `test_interrupts` | handler checks + `trap_entry_checker` | `[TRAP CHECK]` counters | 4.12 |
| C-IRQ-2 | Interrupts on bubbles and stalls (load-use, CSR-use, flushes); each interrupted instruction runs exactly once (N8, N11) | `interrupt_bubble_stress.S` / `test_irq_bubble`: pass 1 with interrupts at 20–51-cycle random delays, pass 2 without; results must match | 401 wrong `mcause`, 402 `mepc` outside the program (N8), result mismatch; resume check | up to 4,370 interrupts per run, `bad 0` | 4.12 |
| C-EXC-1 | `ecall` (cause 11), `ebreak` (cause 3), illegal 0x0000_0000 (cause 2): capture, flush, `mret` | `exception_trap_stress.S` / `test_exceptions` | `mcause`, `mepc`, clean resume | — | 4.12, 5.3 |
| C-EXC-2 | Every illegal encoding traps with no side effect (N2): 44 encodings, back-to-back, after load-use, after `mret`; wrong-path illegal words do not trap; legal corners do not trap | `illegal_instr_stress.S` (generated) / `test_illegal` | 601 `mcause`, 602 `mepc`, 603 `mtval`, plus rd sentinel, memory around `s0`, no branch taken | — | 4.12, 5.10 |
| C-EXC-3 | Misaligned branch/jump target traps (N9): JAL ±, BEQ/BGE/BGEU taken, JALR +2/+3; not-taken misaligned branch does not trap; JALR clears bit 0 | `misaligned_jump_stress.S` (generated) / `test_misaligned` | 701–709 (cause, `mepc`, `mtval` = target, rd not written, trap count, shadow not executed, JALR landing and link) | — | 4.12, 5.10 |
| C-EXC-4 | Misaligned load/store traps (R14): `lw` at +1/+2/+3, `lh`/`lhu` at +1/+3 → cause 4; `sw` at +1/+2/+3, `sh` at +1/+3 → cause 6; `mepc` = the access, `mtval` = address; rd not written (also with a dependent next instruction); memory unchanged; the next instruction runs once; an older valid store still lands; a misaligned access to the unmapped gap gives cause 4/6, not 5/7 (never issued); aligned halfword/byte accesses at every legal offset do not trap | `misaligned_ldst_stress.S` / `test_misaligned_ldst` (also in the 5.6 sweep) | 901–911 | — | 5.10 |
| C-EXC-4 | **Access faults on AHB ERROR (R10):** load (cause 5) and store (cause 7) faults for every size, `mtval` = effective address; instruction access fault (cause 1) through `jalr` and by falling off IRAM; wrong-path prefetch into an error window does not trap; older instructions retire, the faulting one does not; the fault word never acts | `access_fault_stress.S` on `testbench/tb_access_fault.sv` (core + memory model with two-cycle ERROR windows, random waits and debugger stalls) / `test_access_fault` | 801–810; bench: retire order, no retire in an error window, no stray transfer, AHB hold rule | 3 configs in `test_all`; 27-config sweep locally | 4.12, 5.3, 5.10 |
| C-AF-SOC | **Access faults through the real uncore (R11):** the same program on the full SoC; both windows are memory-map holes that the uncore default slave answers with the two-cycle AHB ERROR | `access_fault_stress.S` / `test_access_fault_soc`; also in the 5.6 sweep | 801–810 as C-EXC-4 | 10 traps per run (3 × cause 1, 4 × cause 5, 3 × cause 7); Icarus 2026-12-09: 6/6 configurations PASS, pre-R11 uncore FAILS (804) | 4.12, 6.7 |
| C-RST-1 | First fetch after system/soft reset = 0x1000; after debugger core reset = 0x8000_0000 | every run (`a_reset_pc`) | SVA | — | 4.12 |
| C-BUS-2 | AHB stability during wait states (N3), no re-issued load/store (N10) | every run, mostly in the sweep (§3) | `ahb_protocol_checker`, `[LSU CHECK]` | 0 violations, 0 re-issues in 135 runs | 4.13, 5.6 |

The arithmetic class (4.11) has no dedicated suite 02 program: ALU instructions are exercised by every program above (especially C-HAZ), and each instruction is checked individually in Phase 3 (45 arch tests, 22 Berkeley tests vs their self-checks / Spike).

## 3. Latency and stall sweep (also Phase 3, item 5.6)

`make test_random`: 9 programs × `CONFIGS` × `SEEDS`.

| Config (`RAM_LATENCY:EXT_STALL_PCT`) | 0:0 | 1:0 | 3:0 | 0:25 | 2:25 |
|---|---|---|---|---|---|
| Purpose | baseline | 1 wait state | 3 wait states | random core freezes | both together |

With seeds 1–3: 5 × 3 × 10 = **150 runs** (135 until 2026-12-09; `access_fault_stress` added with R11). Every checker in §1 is active in every run.

## 4. How to run

```bash
make -C rtl_verification/final_tests/02_pipeline_hazard_stress test_all                  # 9 programs
make -C rtl_verification/final_tests/02_pipeline_hazard_stress test_irq_bubble RAM_LATENCY=2 EXT_STALL_PCT=25 SEED=3
make -C rtl_verification/final_tests/02_pipeline_hazard_stress test_random SEEDS="1 2 3"  # 150 runs
```
Logs: `testbench/logs/`. Programs are built with the RISC-V gcc on the server; `illegal_instr_stress.S` and `misaligned_jump_stress.S` are generated (`gen_illegal.py`, `gen_misalign.py`); do not edit them by hand.

## 5. Status (2026-12-08)

- `suite02_pipeline`: PASS, 9/9 (`regression_logs/20261207_211356/suite02_pipeline.log`).
- `suite02_latency_sweep`: PASS, 135/135, 0 AHB stability violations, 0 LSU re-issues.

## 6. Coverage (checklist 4.14) and gaps

| # | Gap | Proposed action |
|---|---|---|
| G2-1 | **No functional coverage at core level.** *(2026-12-11: implemented as `coverage/fcov/core_cov.sv`, bound into every core; numbers pending the first `COV=1` run, see [coverage plan](coverage_plan.md) 4.14.)* Suite 02 has assertions and counters but no covergroups, so 4.14 ("100 % opcode coverage for the base ISA, all load/store sizes") cannot be shown as a coverage number. | Add an instruction-retire covergroup to `tb_pipeline_stress.sv` (and to the Phase 3 benches): opcode × funct3 × funct7[5] of every retired instruction, load/store size × byte offset, branch taken/not-taken, CSR address class, trap cause. Merge over suite 02 + arch + Berkeley + torture. |
| G2-2 | "Every M op hit once" in 4.14 | N/A: the core is RV32I (no M extension; the multiplier accelerator was also removed, R9). Record as N/A in 4.14. |
| G2-3 | The 4.11 "arithmetic" class has no named suite 02 test (see note above §3). | Accept with the Phase 3 evidence, or add a short `alu_ops_selfcheck.S`. |
| G2-4 | `trap_entry_checker` bounds interrupt latency at 2,000 cycles, far above the measured worst case (24 cycles with 25 % stalls). | Tighten to e.g. 200 after the freeze so a slow regression is noticed. |
