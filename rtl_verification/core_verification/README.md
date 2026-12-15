# Core-level verification of the RISC-V core (riscv_cpu with its AHB interfaces)

Written 2026-12-15. **Not compiled or run yet**: there is no SystemVerilog/UVM compiler on
the workstation where this was written. The commands to run on the server are at the end.
The RTL in `source/` was not changed.

## 1. What it is

`riscv_cpu` (from `source/`) runs alone on an AHB-Lite slave. Each test seed generates a
new random program, and every instruction the core retires and every trap it takes is
compared with an instruction-set reference model.

```
             +--------------------------- core_env --------------------------------+
 prog_gen -> | image -> ahb_slave_driver (memory, wait states, ERROR windows)       |
 (program)   |          ahb_monitor ---------------------> scoreboard <- core_monitor|
             | irq_agent  (random / PC-triggered requests, acknowledge from the     |
             |             handler's store to IRQ_ACK, MTIME)                       |
             | ctl_agent  (core-only / full resets aimed at bus / trap states,       |
             |             DbgBoot, ResetVector; ExternalStall freezes)              |
             | core_env_coverage, tohost_watch                                       |
             +----------------------------------------------------------------------+
                       riscv_cpu  (+ coverage/fcov/core_cov.sv bound in with COV=1)
                       ahb_master_checker on the master port
```

* **rv_iss** (`env/rv_iss.svh`): the reference model, written from the RISC-V specs
  (RV32I, Zicsr, Zifencei, machine mode). It follows the documented choices of this core:
  F-1 (unimplemented CSRs read 0), R14 misaligned traps, N9 misaligned-target traps, and
  F-2 / F-3 / F-9 as built, with a finding warning. Values it cannot know (mcycle, time,
  mip) are taken from the core.
* **prog_gen** (`env/prog_gen.svh`): writes machine code directly; no compiler is needed.
  While writing, it runs the program on its own copy of the model. So it knows every
  register value and branch direction. It fills skipped space with "dead" words (every
  instruction class, illegal encodings), which are fetched only on the wrong path.
  Registers that could depend on asynchronous events (interrupt timing, counters) are
  never used for branches or addresses. The same program therefore runs correctly under
  any wait states, interrupts, freezes and resets.
  * Snippets: R/I ALU with operand classes, shifts, LUI/AUIPC, loads/stores (sizes,
    offsets, offset classes, data RAM and instruction RAM), branches in every signed /
    unsigned relation, loops (backward branches up to −4096), forward / backward JAL
    (islands), JALR (immediate classes, odd sums, x0 base), every CSR × operation × source,
    protected mscratch / mtvec writes, read-only CSR writes, ecall / ebreak / illegal /
    misaligned, access faults, wrong-path fetch faults, FENCE / FENCE.I with
    self-modifying code, WFI, mret (with an X instruction before it, an ecall before it,
    an interrupt on it), interrupt windows, an interrupt on a chosen instruction,
    hazards, store→load, redirect chains, and counters.
  * The trap handler preserves every register and has a nesting window. It
    acknowledges interrupts, resumes fetch faults and handles "a trap whose return
    address is an mret".
* **Scoreboard** (`env/core_checker.svh`) checks, for every retired instruction: PC, the
  fetched word, the rd write (index and value), the data bus transfer (address, size,
  strobes, data, response), and the CSRs after it (mstatus, mie, mtvec, mepc, mcause,
  mtval, mscratch, minstret). For every trap: PC, cause, mtval, vector, and interrupt
  legality (MIE, enable, priority). After a reset it checks the boot address. A store
  the core issued before a reset is undone in memory, because the program restarts from
  the image.
* **ahb_master_checker** (unit_verification/common) checks the core's master port:
  * single NONSEQ only, alignment, no BURST or LOCK;
  * an address phase is held during wait states (bug class N3);
  * HWDATA is stable and HWSTRB is correct during wait states.

## 2. The two configurations you asked for

| | Configuration A (`make config_a`) | Configuration B (`make config_b`) |
|---|---|---|
| tests | `core_ideal_test` | `core_bus_test`, `core_irq_test`, `core_reset_test`, `core_stress_test` |
| memory | single-cycle (0 wait states), no errors | 0–5 wait states plus a long tail (8–24), separate for fetch and data; ERROR windows (fetch and data) |
| interrupts | none | random requests (1–3 lines, glitches), requests on chosen instructions, nesting, vectored / direct |
| resets | power-on only | 2–4 per run: core-only (bus keeps going) or full, aimed at: IFU wait, LSU read / write wait, held LSU address, LSU done, trap in M, mret in M, freeze, in handler, boot cycle, ERROR response. Boot from the debugger, the 0x1000 vector or another vector |
| debugger freezes | none | ExternalStall 1–200 cycles, aimed at the same states plus redirect / pending interrupt |
| purpose | ISA and pipeline (forwarding, stalls, redirects, traps) without bus effects | everything a real SoC adds |

"Without the interfaces" is the core with a single-cycle memory. The IFU / LSU / EBU are
inside `datapath.v` and cannot be removed without an RTL change. With zero wait states
they are transparent, so configuration A isolates the ISA and pipeline. The interfaces
alone are verified in `unit_verification/ahbif` and `memcluster`.

## 3. Third question: is the functional coverage complete?

The bound model `coverage/fcov/core_cov.sv` (sections 1–13) already covered more than the
workbook. I reviewed it against everything the core can do and found these gaps. They are
now **section 14** of that model (sampled in every bench that runs the core):

| New covergroup | Gap it closes |
|---|---|
| `core_compare_relation` | Branches and SLT/SLTU/SLTI/SLTIU were covered as taken / not taken only. They are now crossed with all five signed / unsigned operand relations (equal, < both, < signed only, < unsigned only, > both), and the outcome is checked. |
| `core_alu_result` | Zero result per operation; ADD / SUB / ADDI signed overflow × unsigned carry. |
| `core_forwarding_detail`, `core_forward_from_w` | M has priority over W on the same register; x0 is never forwarded; a non-writing stage is never forwarded from; the producer class forwarded from W (load, CSR) for every consumer class. |
| `core_use_stall_detail`, `core_no_stall_cases` | Producer × operand × consumer (a 3-way cross; it was two 2-way crosses). False dependencies (rs fields of LUI / AUIPC) and a load into x0 must not stall; both are checked. |
| `core_redirect_detail`, `core_redirect_held_by_lsu` | Each redirect kind × a use stall in the same cycle / IFU wait / back-to-back redirects; the class of the wrong-path instruction squashed in D; a branch held back by an LSU wait. |
| `core_trap_squash` | What a trap in M squashes in E (store, load, CSR write, mret, ...). |
| `core_csr_read_after_write` | A CSR read right after a write of the same CSR. |
| `core_instruction_pairs` | Every pair of consecutive retired instruction classes (12 × 12). |
| `core_store_to_load` | Store then load of the same word at distance 1 / 2. |
| `core_interrupt_latency` | Cycles from pending + enabled to taken, per cause. |
| `core_reset_while_busy` | Reset asserted during an IFU wait, an LSU read / write wait, a held LSU phase, a trap, a freeze, the boot cycle. |
| `core_misc_detail` | WFI with an interrupt pending but disabled; a fetch ERROR that is flushed on the wrong path. |

The environment adds `core_env_coverage`, for what happens outside the core:
* reset kind × state × boot source;
* freeze state × length;
* interrupt lines × context, and glitches;
* bus transfers: owner × direction × size × wait bucket (up to 16+) × response, and
  back-to-back transfers.

## 4. Fourth question: the open bins of the 2026-12-14 report (core part)

| Open bin(s) | How it is closed |
|---|---|
| `cg_boot`: debugger boot, boot_rom vector, other vector | `core_reset_test` (DbgBoot, 0x1000, 0x2000 vectors) and `core_stress_test` (initial vector 0x2000) |
| `cg_extstall long_` (≥ 16 cycles) | freeze lengths 16–200 in configuration B |
| `cg_int` cls MRET, pending mei+msi / mei+mti / all, MEI × vectored, MEI × classes | `core_irq_test`: an interrupt on an mret, multi-line requests, MEI driven directly |
| `cg_xfer_off` backward JAL mid / far, backward branch far / max | backward JAL through islands (fill 0 / 20–80 / 520–560 words); loops of 1023 instructions (offset exactly −4096) |
| `cg_extstall`, `cg_fwd` remaining | random programs in configuration B |
| **`cg_fwd cp_prod_m P_LINK`** | **Unreachable: waiver W-C1.** A JAL/JALR redirects in E. The next instruction that runs is its target, which reaches E two cycles later, when the jump is already past W. Its link value therefore reaches the target only through the register file (`cg_rf_bypass`). Stalls only make the distance larger. The bin is now an `ignore_bins`, and section 14 raises an error if a link value is ever forwarded. |
| **`cg_ebu cp_replay`, `cp_lsu_win`** | **Unreachable in the core: waiver W-C2.** The LSU's request cycle is itself an LSU stall (`BusStall = Req & IDLE`), and `hazard.v` stalls the fetch unit on it. The IFU therefore never requests together with a fresh LSU request: no contention, no saved IFU address, no replay. The bins are now `ignore_bins`, and section 14 raises an error if it ever happens. The replay path is still verified, in `unit_verification/memcluster` (decoupled clients); the coupled mode there confirms the claim. |
| `cg_ldst cp_region R_SPI`, `x_dir_region` | **SoC-level bins** (the core accessing the SoC's slaves). They are closed by the peripheral / SoC suites, which were not in the report you sent. A core-only bench has no SPI, so a "hit" there would be meaningless. |

All other core bins are reachable, and the snippets were written to reach them. Whether a
given seed count reaches 100 % will show in the first coverage run. A bin still open then
either needs a seed sweep or a directed snippet. No bin will be removed to reach 100 %
(coverage_impl.md, D-3 / §6).

### 4.1 Status after the coverage runs of 2026-12-15 (unit seeds 1–3, core seeds 1–4)

| Item | Result |
|---|---|
| 4.x unit benches | 100 % (40 covergroups) |
| 5.8 core (core_cov, 47 covergroups) | 99.7 %. Open: one `cg_use` bin (CSR read → R-type with both operands), now closed by the hazard sweep in the zero-wait test |
| 4.14 base ISA | `cg_retire` 100 %. `cg_ldst` 87 %: only the SoC address-region bins (boot ROM, CLINT, GPIO, PLIC, SPI, SYSCTRL, UART) remain, for the SoC suites |
| core environment | 98.6 %. Open: a byte store with 8–15 waits (long waits raised to 10 % in the bus test), requests during reset (now aimed at first in tests with resets) |
| code (5.9, core RTL) | statement 99.5 %, branch 99.1 %, condition 95.0 %, toggle 86.1 % |

How the closure was done:
* deterministic sweeps in the generator (`cfg.sweeps`), each test running its own set: pairs, compares, ALU classes, x0 operands, CSRs, read-only CSRs, no-write forwarding, hazards, trap shadow, mret variants, interrupts on exceptions, faults;
* round-robin targets in the reset / freeze / interrupt agents.

Model corrections made after the first run (not waivers, the bins were wrong as written):
* `CSRRxI` uimm stalls are observation O-1, not an error;
* section-12 trackers are cleared by a reset;
* back-to-back redirect from M is ≤ 4 cycles;
* mret → mret pair excluded (it only exists as an endless loop).

## 5. Signals I would like pulled out of the RTL

The environment reads these hierarchically (`tb/core_tb_top.sv`). Hierarchical paths
break when the RTL is renamed, and some flows (gate-level, some VCS optimisations) do not
keep them. As ports, they would make the environment robust:

1. **A retirement trace port (RVFI-like):**
   * valid, PC, instruction, rd index + write enable + value;
   * memory address / read and write mask / data;
   * trap and interrupt flags.

   Today rd and its enable come from `dp.RdW` / `dp.RegWriteW`, and `ValidM` / `StallW`
   from inside. RVFI would also allow formal ISA checking (riscv-formal).
2. `TrapVectorM` (next PC on a trap) and `BootCycle` (first fetch after reset).
3. LSU state: `LSUBusyM`, `LSUDoneM`, `LSUCommitM`, `IFUStallF`, `PCSrcE`. The reset /
   freeze agents aim at these states.
4. `mcountinhibit` (the debugger might want it too).

## 6. Findings expected from reading the RTL (to be confirmed by the first run)

| ID | What | Severity |
|---|---|---|
| C-1 (**confirmed** 2026-12-15, core_reset_test seed 1: 56 cycles; **fixed by R18a**, now an error in the checker) | While `HRESETn` of the core is low, the IFU still drives `HTRANS = NONSEQ` at the boot address: `ahbinterface` HTRANS is combinational on `Req` and `state == IDLE`. AHB-Lite requires a master in reset to drive IDLE. This only matters when the core is reset alone (debugger / SYSCTRL soft reset), so the bus keeps accepting fetches. Reads of the boot ROM / IRAM are harmless. | low |
| C-2 (**confirmed** 2026-12-15, core_reset_test seeds 1–3; **fixed by R18b**, now an error in the checker) | `ahbinterface` resets `HWDATA` / `HWSTRB` with the core reset. A core-only reset during the data phase of a store makes the still-running slave write 0 / no lanes instead of the store data. | low |
| O-5 (seen in every run) | `HWSTRB` is not 0 in read data phases: the LSU's strobe register follows the instruction in M every cycle, so a store waiting in M shows its strobes during a fetch. AHB5 only recommends 0 strobes on reads. Harmless as long as no slave uses `HWSTRB` on reads (to be checked in the uncore). | info |

Since R18 (changes_s3.md section 26) `ahb_master_checker` reports C-1 / C-2 as errors. The trap
unit also masks mip & mie to the three machine interrupts (R18c).

## 7. Running (on the server)

```
module load mentor/questasim/2023.4_5
make -C unit_verification                      # unit benches, seeds 1 2 3
make -C core_verification config_a             # configuration A
make -C core_verification config_b             # configuration B
make -C core_verification run TEST=core_reset_test SEEDS="11"   # one test / seed
# coverage (both levels), then the merged report
make -C unit_verification COV=1 && make -C core_verification COV=1 SEEDS="1 2 3 4 5 6 7 8" && make cov_report
# or everything through the regression script (new group "core"):
SETS="unit core" COV=1 scripts/regress.sh
```
Logs: `core_verification/logs/<test>_s<seed>.log`. Each log has the program summary
(`[PROG_GEN]`), the scoreboard summary (`[CORE_SB] checked: ...`), the coverage summary
(`[ENV_COV]`) and `[TEST_RESULT] ... PASSED`.

A failure prints the cycle, PC and instruction, and what the model expected.
`+UVM_VERBOSITY=UVM_HIGH` adds more detail. Re-run the same seed to reproduce it: the
program depends only on the seed.

## 8. Limits and risks

* Not compiled. Expect a round of syntax fixes in the first compile (about 6,000 lines
  of SystemVerilog). The compile logs (`logs/compile.log`, `unit_verification/logs/*_compile.log`)
  are what I need to fix them.
* The reference model and the generator are new code. A mismatch can be a model bug as
  well as an RTL bug; every error message gives enough context to tell which.
* `minstret` is compared exactly (`check_instret`). If that turns out to be a model
  question rather than an RTL bug, it can be switched off per test.
