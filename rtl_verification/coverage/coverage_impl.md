# Coverage implementation (code and functional) — for review

Branch `bootrom-flow`, base `3075e1e`. Written 2026-12-11. Checklist items: 4.9, 4.14, 5.8, 5.9, 6.3, 6.15, 6.16 (also feeds 4.1–4.8, 4.12, 4.13, 5.6, 6.5–6.7, 6.13, 6.14, 9.7).
The coverage plan derived from the sign-off workbook is [testplan/coverage_plan.md](testplan/coverage_plan.md); this file records **how** it is implemented and every decision, conflict and design finding met on the way, so that a reviewer can accept or reject each one.

**Ground rule used throughout:** coverage is a measure of verified behaviour. A bin is counted only when the event is correct (checked against a reference written from the specification). A known bug or a deviation from the specification is never turned into a "feature" bin to reach 100 %. It is either flagged by a check, or excluded from the goal **and** listed in §5 with a decision to make. Nothing is excluded from code coverage until a dry run shows the hole and it is waived in §6.

**Status:** nothing has been simulated yet. No simulator or SystemVerilog parser is available on this workstation, so the models have been reviewed by hand only and have not been compiled. The flow plumbing (the shim, the log checker and the report parsers) was tested offline with stand-in tools. The commands to run are in §9.

---

## 1. What was built

| Part | Files | Purpose |
|---|---|---|
| Simulator / coverage switch | `scripts/sim.mk`, `scripts/simshim/{simshim.py, vlib, vlog, vsim, vmap, env.sh}` | `SIM=questa\|vcs`, `COV=0\|1` for **every** existing flow without rewriting its compile lines (see §2). |
| Functional coverage models | `coverage/fcov/cov_pkg.sv` + 16 models `coverage/fcov/*_cov.sv` (14 + `dbg_uart_cov`, `ft1248_cov` on 2026-12-14, §3.1) | Bound into the RTL modules, so they collect in every bench that instantiates the module (unit UVM, coreless UVM, full-SoC UVM, suites 01–09, standard core tests). Each one contains reference checks (§4). |
| Report | `scripts/cov_report.py`, `make cov_report` | Merges all databases (`vcover` or `urg`), produces per-scope code coverage, functional coverage per checklist item, and `coverage_summary.md` with PASS / OPEN per item. |
| Exclusions | `coverage/exclusions/questa_exclusions.do`, `vcs_exclusions.el` | **Empty on purpose** (§6). |
| Regression | `scripts/regress.sh` (`COV=1`, `SIM=vcs`), root `Makefile` (`cov_report`, `cov_clean`) | `make regress COV=1` collects everything and writes the report into the regression directory. |
| Log checker | `scripts/check_sim_log.sh` | Now also recognises VCS failure formats (`Error-[...]`, `Error: "file"`, `Fatal: "file"`, SVA `failed at` / `Offending`). |

Hook-ups (one line each, no behaviour change when `SIM=questa COV=0`): `include .../scripts/sim.mk` in 26 Makefiles (unit_verification, final_tests top + 01–09 + 05/soc_level, standard_core_tests 01–05, SoC_verification top, soc_coreless, soc_full_core, unit_tests ×6); `SIM_SHIM_DIR` as the first tool directory in the 7 python runners; `soc_full_core` uses the shim instead of `module load … && vsim` when the switch is on; `unit_verification/Makefile` drops its own Questa-only `COV=1` (`+cover=bcesf`, `cov/merged.ucdb`) in favour of the common flow; suite 02 and the unit benches pass a readable test name (`COV_TEST`).

## 2. Flow

### 2.1 The shim (decision D-1)

All flows already call `vlib` / `vlog` / `vsim` (Makefiles, python runners, `run_regression.sh`). Rewriting ~170 compile/run lines for two simulators would have been error-prone and would have changed the passing Questa regression. `scripts/simshim` stands in for those three commands instead:

| Mode | `vlog` | `vsim` |
|---|---|---|
| `SIM=questa COV=0` | real `vlog`, same arguments | real `vsim`, same arguments |
| `SIM=questa COV=1` | RTL files compiled with `+cover=bcestf`; testbench / VIP / model files compiled **without**; the coverage models of the RTL modules present are compiled into the same library | adds `-coverage`, `coverage save -onexit <COV_DIR>/questa/<flow>__<test>__<time>_<pid>.ucdb`, and the bind modules as extra tops |
| `SIM=vcs` | records the compile unit (options translated, paths made absolute) in `<lib>/.simshim.json` | compiles + elaborates once with `vcs -full64 -sverilog` (`-ntb_opts uvm-1.2` when the sources use UVM, `-gX=Y` → `-pvalue+top.X=Y`), reuses `simv` while nothing changed, runs it with the plusargs (`-sv_seed N` → `+ntb_random_seed=N`) |
| `SIM=vcs COV=1` | as above | `-cm line+cond+tgl+fsm+branch+assert -cm_tgl mda -cm_hier <RTL modules only>`, one `.vdb` per elaboration in `<COV_DIR>/vcs/`, one `-cm_name` test per simulation |

`COV=0` with `SIM=questa` is a pure pass-through (`exec` of the real tool). The shim was tested offline with stand-in `vlog`/`vsim`/`vcs` that only record their arguments (suite-02 style and full-SoC style command lines: RTL/testbench split, `ahb_ram.v` treated as testbench, model selection, `-do` injection, bind tops, UVM detection, generics, seed, `simv` reuse, `cm_hier` with the 47 RTL modules).

### 2.2 Code coverage scope (D-2)

* **Counted:** `source/components/*`, `source/main/riscv_cpu.v`, `source/main/soc/*`, `source/uncore/*`, `source/debugger/*.v|*.sv`, which is the RTL that goes to synthesis.
* **Not counted:** testbenches, VIPs, coverage models, `source/main/ahb_ram.v` (a testbench memory model used by the core benches) and `source/debugger/tb/`.
* **Scopes in the report:**
  * `core` (5.9): the components plus `riscv_cpu`, over all runs.
  * `soc` (6.16): uncore, SoC top and debugger, over all runs.
  * `unit` (4.9): ALU, branch unit, controller and decoders, hazard, register file, over the `unit_verification` runs only, because 4.9 is about the unit benches.
* **Metrics:** statement, branch and toggle are the checklist metrics (goal ≥ 95 % for 5.9 and 6.16). Condition, expression and FSM are reported for information.
* **Merging:** across benches it is by design unit (Questa `-bydu`, `urg -hier +module`), so the different testbench hierarchies do not matter.

### 2.3 Functional coverage placement (D-4)

The models are SystemVerilog modules bound to the RTL **module types** (`bind datapath core_cov …`), not classes in one testbench. Reasons:
* coverage then accumulates from every flow, including the directed suites and the C/assembly benches, which have no UVM environment;
* the models sit on the real RTL signals (pipeline registers, EBU state, FIFO pointers), so they can cover micro-architectural cases (forwarding source, deferred interrupts, held AHB address phases) that a bus monitor cannot see;
* they work the same on Questa and VCS.

The existing UVM collectors (`soc_coverage`, `soc_reg_field_cov`, `soc_full_coverage`, the five unit `*_coverage.sv`) are kept unchanged and are reported alongside.

A model is compiled and bound only when the RTL file it binds to is compiled (table `COV_MODELS` in `simshim.py`). Unit benches that compile a single module therefore get only that module's model, or none.

### 2.4 Report

`make cov_report [SIM=vcs]` (or automatically at the end of `make regress COV=1`) writes into `coverage_db/report_<sim>/` (or `regression_logs/<stamp>/coverage/`):
* the merged database;
* the full text reports (`summary.txt`, `code_bydu.txt`, `functional.txt` / `urg_all/`) and HTML;
* `coverage_summary.md`, with one row per checklist item: the numbers, the goal, and PASS / OPEN / REVIEW.

The tool commands and their return codes are in `cov_report.log`. The report parsers were tested against a synthetic Questa by-DU report and against the team's existing urg reports (`unit_verification/alu/reports/coverage_report`).

## 3. Functional coverage models

Sampling is on `posedge clk` with the values of the current cycle. All bins are goals unless listed in the "not a goal" column, and every such entry has a reason.

| Model (binds to) | Covergroups and main items | Not a goal (reason) | Checklist |
|---|---|---|---|
| `core_cov` (`datapath`) | **retire**: all 47 retiring legal instructions; rd = x0 per writer; rs1 = x0 per reader. **alu_r**: 10 R-type ops × rs1 class × rs2 class (0, 1, −1, max+, min−, other+, other−) = 490. **alu_i**: 6 ops × rs1 class × imm class = 294. **shift**: 6 ops × amount (0/1/31/mid) × rs1 sign; register shifts with rs2 ≥ 32. **upper**: LUI/AUIPC imm classes. **ldst**: 8 ops × offset × outcome (retired / misaligned trap / access fault); load/store × 9 regions; op × IRAM/DRAM; sign/zero extension both ways. **branch**: 6 branches × taken × direction; JAL/JALR link / no link; JAL direction; odd JALR target. **forwarding**: consumer × source (none/W/M) for rs1 and rs2; both operands; producer forwarded from M. **rf_bypass**: distance-3 RAW. **load_use**: load / CSR producer × rs1/rs2/both × consumer. **pipeline**: stall-source combinations; redirect cause × fetch-wait. **exceptions**: 18 kinds incl. 8 illegal-instruction kinds; cause × direct/vectored; nested. **interrupts**: MSI/MTI/MEI × mode; instruction class in M; cause × class; simultaneous pending; nested. **interrupt_deferred**: bubble / debugger halt / LSU busy / LSU done / address held. **mret**: MPIE 0/1; interrupt right after. **trap_priority**: trap over a taken branch. **csr**: 25 CSRs × read/write/set/clear; reg vs imm. **csr_warl**: F-2 / F-3 attempts. **bus**: IFU/LSU × wait bucket (0/1/2–3/4+); LSU dir × size × bucket; ERROR per requester. **ebu**: held IFU / LSU address phase, stale fetch dropped, replay, LSU priority. **debug_freeze**: what was in flight when the halt started; halt length. **boot**: system/soft vs debugger; RESET_VEC class. | ecall/ebreak/illegal retiring (impossible; checked). Misaligned ops retiring / aligned ops misaligned-trapping (impossible; checked). Store to boot ROM (F-6). CSR writes to read-only-encoded CSRs (they trap; covered as exception kind `X_ILL_CSR_RO`). Unimplemented CSR address (F-1). Forwarding of load/CSR results from M (impossible; checked). | 4.12, 4.13, 4.14, 5.3, 5.6, 5.8 |
| `uncore_cov` (`uncore`) | every target × read/write (12 targets incl. the unmapped hole); remap low alias × r/w; ROM window while remapped; data phase: kind × wait bucket; ERROR read and write; write strobes × RAM/APB; back-to-back RAM/APB/ROM/ERR pairs; access while peripherals are in reset | ROM write (F-6). APB/ERR/ROM/debug/socket wait buckets other than their fixed value (1, 1, 0, 0, 0 by design). Strobe values the core never produces. | 6.7, 6.14, 6.15 |
| `soc_cov` (`riscv_soc_ahb`) | CPU / debugger × 13 regions; CPU / debugger × r/w; interrupt lines (MTI, MSI, PLIC MEI) × core state (running / halted / in reset) and × enabled/masked; reset sources (POR, soft core, debugger core, peripheral) × bus busy; first fetch after each reset kind × ROM / IRAM / low alias; debugger link UART / FT1248 | CPU access to the core-debug block (not a software use case). External `MExtInt` pin (tied 0 in every SoC wrapper). POR or debugger-reset boot to other regions (fixed by design). | 6.5, 6.9–6.11, 6.13–6.15 |
| `uart_cov` (`uartPC16550D`) | R17 (2026-12-14) model of the basic 8N1 UART: characters per direction × divisor class (1 / <16 / <256 / ≥256); received byte classes; framing error; overrun; RX-data and THR-empty interrupts; every register access incl. DLAB and the ignored FCR / MCR / MSR / LSR writes. Check: INTR = registered (IER[0] & DR) \| (IER[1] & THRE). (The PC16550D model of 2026-12-11 is in git history.) | — | 6.3, 6.4, 6.5 |
| `spi_cov` (`spi_apb`) | per frame: SCKMODE × endianness, length 1–8, CSMODE auto/hold/off × CSID, CSDEF level, SCKDIV class × mode, each of the 4 delays zero/non-zero and the auto-mode / hold-mode crosses; controller state transitions; TX write while full (dropped); RX read while empty; TX/RX watermark IP per watermark class; interrupt | CSMODE 01 (reserved). | 6.3, 6.4, 6.10 |
| `gpio_cov` (`gpio_apb`) | rise/fall/high/low interrupt raised; W1C of each; edges per byte lane; edge on a disabled input; **edge in the same cycle as an APB write (F-4)**; outputs enabled per lane | — | 6.3, 6.4, 6.5 |
| `plic_cov` (`plic_apb`) | winner UART/GPIO/SPI/accelerator × 1–4 candidates; equal-priority tie; masked by threshold; pending but disabled; priority 0; priority write classes per source; threshold classes; claim read values | — (source 4 is the rconvcotm accelerator since 2026-12-12; it was tied 0 before) | 6.3, 6.5 |
| `clint_cov` (`clint_apb`) | MSIP / MTIMECMP / MTIMECMPH / MTIME / MTIMEH writes, full and byte-strobed; timer interrupt raised at equality and by a lower compare value; re-armed (falls); mtime low-word carry; MSIP set/clear | Byte-strobed MSIP. | 6.3, 6.5 |
| `sysctrl_cov` (`sysctrl_apb`) | each register and the 0xDEADBEEF holes × r/w; byte-strobed RESET_VEC; soft core reset; peripheral reset on/off; remap on/off; POR / debugger-reset flags W1C; debugger core reset; DbgBoot cleared by a soft reset | — | 6.3, 6.11, 6.14 |
| `apb_bridge_cov` (`ahbapbbridge`) | each of the 6 slaves × r/w; byte/halfword writes to CLINT/UART/SYSCTRL; next AHB transfer presented during an APB access | Subword writes to PLIC/SPI/GPIO (F-5). | 6.6 |
| `dbg_step_cov` (`core_step_controller`) | the 10 legal state transitions, incl. halt by request vs auto-halt, step done by retire / step mode / watchdog, release while stepping | — | debugger (G3 3.x) |
| `ahb_mux_cov` (`ahb_mux`) | core/debugger contention; who wins; request parked behind the other master (each); held replays; lock during wait; ERROR routed to each master; master waiting for its parked transfer | — | 6.6, debugger |
| `adp_cov` (`socdebug_adp_control`) | 13 commands + invalid × with/without parameter; upper/lower case; debugger bus read/write × byte/half/word; bus error reported | Parameter on S, X or an invalid command. | debugger |
| `coredbg_cov` (`core_debug_ahb`) | each register class × r/w (only CTRL and the clock dividers are writable); trap latched per cause class × auto-halt mode; auto-halt taken; trace buffer full; latch cleared by write / by core reset; link UART/FT1248 | Writes to read-only registers. | debugger |

### 3.1 Extension of 2026-12-14: features beyond the workbook

The workbook asks for the base ISA only. The models were extended to every feature the RTL implements: Zicsr field behaviour, Zicntr counting, and the peripheral and debugger-link behaviour that had no bins. UART 16550 is left as it is (it will be replaced).

| Model | New covergroups (option.name) | What they cover |
|---|---|---|
| `core_cov` | `core_registers` | x1..x31 as rd, rs1 and rs2 |
| | `core_ldst_offset` | load / store address offset classes (0, 1, −1, +2047, −2048, other +/−) × load/store |
| | `core_transfer_offset` | branch × forward/backward × near (<64 B) / mid (<2 KiB) / far (≥2 KiB) / max (+4092, −4096); JAL × direction × near/mid/far; JALR immediate classes |
| | `core_counters` | Zicntr: reads while counting / inhibited (cycle and instret groups), low→high carry, counting from a written value, time / timeh reads, a high half that changed between two reads, trapped instruction not counted, held instruction counted once |
| | `core_csr_fields` | mstatus.MIE / MPIE set and cleared by software; MSIE / MTIE / MEIE set and cleared; reserved bits of mie / mstatus written; mepc written misaligned; mtvec direct / vectored; misa and mip written (ignored) |
| | `core_csr_write_values` | zero / all ones / other written to each of the 13 writable CSRs |
| | `core_csr_ro_write_trap` | which read-only CSR (10 + an unimplemented read-only address) and which operation (write / set / clear) trapped |
| | `core_csr_ordering` | mtvec written right before an exception / an interrupt; mie or mstatus written right before the interrupt it enables; mepc / mstatus written right before mret |
| | `core_interrupt_vs_exception` | an interrupt taken on ecall, ebreak, an illegal instruction, a misaligned load / store / jump target, a CSR write |
| | `core_fencei_smc` | fence.i after a store to IRAM; the stored word then executed |
| | `core_interrupts` (+ `cp_wfi_cause`) | MSI, MTI and MEI each taken on a WFI |
| `clint_cov` | `clint_access`, `clint_compare64` | every register and an unmapped offset × read/write; timer interrupt decided by the high / low word; low word past the compare value while the high word is not |
| `plic_cov` | `plic_enable_writes`, `plic_access`, `plic_mextint` | each source enabled and disabled; every register (incl. writes to PENDING, CLAIM and a hole) × r/w; MExtInt rise / fall |
| `gpio_cov` | `gpio_access`, `gpio_pin_edges`, `gpio_outputs`, `gpio_corners` | register map × r/w; rise and fall on each of the 32 pins; each output lane 0→1 / 1→0 and its enable turned off; edge made by INPUT_EN (set on a high pin / cleared on a high pin), IE set while IP pending, two interrupt types at once |
| `spi_cov` | `spi_access`, `spi_interrupt_enables` | register map × r/w; TX / RX watermark raised with its enable on and off, both together; an RXDATA read during which the FIFO fills (F-10 race) |
| `sysctrl_cov` | `sysctrl_corners` | soft reset re-triggered during its pulse; soft and debugger core reset in the same cycle; RESET_CTRL written without byte lane 0; DFT test mode with the pad reset asserted and released |
| `dbg_uart_cov` (new, `socdebug_uart`) | `dbg_uart_rx`, `dbg_uart_tx`, `dbg_uart_divider` | byte received (classes 0x00 / 0xFF / printable / other), false start bit, bad stop bit; byte sent (printable / control), during a receive, back to back; divider taken (4–15 / 16–255 / ≥256), request below 4 ignored, request held while busy |
| `ft1248_cov` (new, `socdebug_ft1248_control`) | `ft1248_transitions`, `ft1248_transfers`, `ft1248_nak_backpressure` | every serial-engine state transition; read / write × divider class; both requested at once; write NAK, read NAK; received byte waiting for the ADP |

**Where each group is closed (the efficient split).** Every model is bound to its RTL module type, so it collects in whatever bench instantiates the module. Stimulus is therefore placed in the cheapest bench that reaches the feature:

1. **Peripheral bins → the UVM unit benches** (`SoC_verification/unit_tests/<ip>`: one APB master and one IP, a few thousand cycles). New phases are appended to the existing unit tests, so they already run in the regression: CLINT phase 6, PLIC phase 7 (a full arbitration sweep: every source wins against 1–4 candidates), GPIO phase 7, SPI phase 5, SYSCTRL phase 8. Full-SoC runs are not needed for these bins.
2. **Core bins → four short suite-02 programs** (`rtl_verification/final_tests/02_pipeline_hazard_stress/src`): `isa_operands_stress`, `zicntr_stress`, `csr_fields_stress`, `trap_corner_stress` (`make test_isa_operands | test_zicntr | test_csr_fields | test_trap_corners`). Each is a few hundred to a few thousand cycles and self-checking. They are in `TESTS`, so the 5.6 sweep also runs them under RAM latency and debugger back-pressure. That matters for the counter checks and the interrupt-collision cases.
3. **Debugger-link bins → suite 06 `tb_debugger` part 6** (the debugger alone, no core): UART glitch / framing error / byte classes, full duplex, divider corners through the core-side port, FT1248 at divider 20, back-pressure, and write / read NAK (MISO forced high for one data phase, the way a full FT232H answers).
4. SoC-level bins (`soc_cov`, `uncore_cov`, `apb_bridge_cov`) are unchanged; only the integration-level gaps stay with the full-SoC benches.

**Not goals added (with reason):** FT1248 divider 0–1 (the suite-06 FT232H model cannot follow a 2-cycle SCLK); a UART byte landing on a full 16-byte RX FIFO in `riscv_debugger_top` (the ADP drains it faster than the link fills it); 0x00 / 0xFF sent by the debugger UART (the ADP sends text); JAL offsets beyond ±2 KiB classes (the ±1 MiB limit is outside the 32 KiB IRAM).

### 3.2 Extension of 2026-12-15: core coverage review (section 14 of core_cov)

Review of `core_cov` against everything the core can do. The new covergroups, with checks
where noted, are listed in `core_verification/README.md` section 3:
* compare / branch operand relations (checked);
* ALU result corners;
* forwarding priority / x0 / non-writing stage (checked);
* producer × operand × consumer use stalls, and no-stall cases (checked);
* redirects meeting stalls, and wrong-path classes;
* trap squash in E;
* CSR read-after-write;
* instruction pairs;
* store→load;
* interrupt latency;
* reset while busy;
* WFI masked;
* wrong-path fetch ERROR.

The stimulus for them is the core-level UVM environment `core_verification/`
(configuration A: single-cycle memory; configuration B: wait states, ERROR, interrupts,
resets, freezes). New unit benches are in `unit_verification/` (12 units, including
`ahbinterface` and the IFU / LSU / EBU cluster). Waivers W-C1 and W-C2 are in section 6.

## 4. Reference checks inside the models (D-5)

A failing check is reported with `$error("[FCOV CHECK] …")`, which fails the run (both simulators; `check_sim_log.sh` sees it), and the event is **not** sampled. Consequence: **a `COV=1` run can fail where the same `COV=0` run passes. This is intended (D-7).**

| ID | Model | Check (independent of the RTL logic it observes) |
|---|---|---|
| C-1 | core | An illegal instruction, `ecall` or `ebreak` never retires (decoder in `cov_pkg::decode`, written from the ISA spec, incl. RO-CSR writes). |
| C-2 | core | Exception cause matches the instruction in M (0: taken branch/jump with misaligned target; 1: fetch fault flag; 2: illegal per reference decoder; 3/11: ebreak/ecall; 4/6: misaligned load/store; 5/7: load/store), `mtval` is correct per cause (target / PC / instruction / 0 / address), `mcause[31] = 0`, vector = BASE also in vectored mode. |
| C-3 | core | Interrupt: `MIE` was 1, cause = highest-priority pending enabled (MEI > MSI > MTI), `mtval = 0`, vector = BASE (direct) or BASE + 4·cause (vectored). |
| C-4 | core | No trap while M is frozen by the debugger, holds a bubble, or has a bus transfer in flight (N8/N10/N3), except the access faults, which follow a completed transfer. |
| C-5 | core | A load or CSR result is never forwarded from M (load-use / CSR-use stall). |
| C-6 | core | The first fetch after a core reset is at RESET_VEC (system / soft reset) or DBG_RESET_PC (debugger reset). |
| C-7 | uncore | At most one slave selected; default slave exactly when none; boot ROM never selected while remapped; HRESP = ERROR exactly for the unmapped data phase. |
| C-8 | plic | The claim ID equals a reference arbiter (highest priority above threshold among the enabled pending sources, ties to the lowest ID). |
| C-9 | clint | mtime advances by exactly 1 in every cycle it is not written. |
| C-10 | sysctrl | A soft core reset holds the core in reset 15–17 cycles. |
| C-11 | apb | At most one PSEL. |
| C-12 | dbg_step | Only the legal state transitions; a step that ends without a retire ends by the watchdog. |
| C-13 | core | mcycle / minstret: every cycle the value equals the reference (written half replaced; otherwise +1 when not inhibited, minstret +1 only for a retired instruction). |
| C-14 | core | Every read of cycle / instret / time (and h, m aliases), misa, mip and the machine-information CSRs returns the counter / CLINT mtime / constant. |
| C-15 | core | mie holds only MSIE/MTIE/MEIE, mstatus only MIE/MPIE/MPP, mepc[1:0] = 0, at every cycle. |
| C-16 | core | An interrupt never lets the CSR write it cancelled happen (mscratch, mtvec, mie unchanged across trap entry). |
| C-17 | core | After fence.i, the instruction executed at an address stored to by the core equals the stored word. |
| C-18 | clint | MTimerInt = (mtime ≥ mtimecmp), 64-bit. |
| C-19 | plic | MExtInt is the registered "claim ID ≠ 0". |
| C-20 | spi | SPIIntr = \|(IP & IE). |
| C-21 | sysctrl | A RESET_CTRL write without byte lane 0 starts no soft reset; simultaneous soft and debugger core reset leave DbgBoot set; in test mode every reset output equals the pad reset. |
| C-22 | dbg_uart | The bit-time divider changes only when both engines are idle and no byte waits, and never below 4. |
| C-23 | ft1248 | A read transfer starts only when no received byte is waiting for the ADP. |
| C-F9, C-F10 | core, spi | Findings F-9 / F-10 (below), reported once like C-F2..C-F5. |
| C-F2, C-F3, C-F4, C-F5 | core, gpio, apb | Checks of the open findings F-2 to F-5 (§5): reported **once** as `$warning("[FCOV FINDING F-n]")` so the dry run is not blocked, or as errors with `FCOV_FINDINGS_FATAL=1` in the environment (the shim then compiles the models with `+define+FCOV_FINDINGS_FATAL`) (D-6). |

## 5. Design findings met while writing the coverage (decision needed)

These came from reading the RTL against the specifications while defining the bins. None is fixed here: there are no RTL changes in this work. Each one is either flagged by a check or kept out of the goal and listed here, so it cannot be counted as a covered feature.

| ID | Where | Finding | Severity | How the coverage treats it | Proposal / decision needed |
|---|---|---|---|---|---|
| F-1 | `csr_file.v:122`, `:184` | Accesses to unimplemented CSR addresses read 0 and ignore writes, without an illegal-instruction trap. The privileged spec requires the trap. This was recorded earlier as a team decision (N2 round). | spec deviation | `S_UNIMPL` is not a goal (`cg_csr`); the reference decoder follows the team decision, so it raises no false failure. | Confirm the decision and add a waiver line to the G2/G5 notes, or make unimplemented addresses illegal in `controller.v` (a decode of the implemented address list). |
| F-2 | `csr_file.v:177` | `mtvec` keeps MODE 2 and 3, which are reserved. mtvec is WARL, so a reserved value must read back as a legal one. The trap unit treats 2/3 as direct mode, so the effect is only in the read-back value. | low (spec) | Goal: attempt to write MODE 2/3 (`cg_csr_warl`); check C-F2. | Write only bit 0 of MODE: `mtvec <= {CSRWriteValM[31:2], 1'b0, CSRWriteValM[0]}`. |
| F-3 | `csr_file.v:175` | `mstatus.MPP` (bits 12:11) is writable to 00/01/10. On a machine-mode-only hart MPP is WARL with M as the only legal value. `mret` ignores MPP, so the effect is only in the read-back value. | low (spec) | Goal: attempt (`cg_csr_warl`); check C-F3. | Remove 12:11 from the write mask (`0x1888` → `0x0088`) so MPP stays 11. |
| F-4 | `gpio_apb.sv:96–113` | Edge and level capture (`rise_ip`, `fall_ip`, `high_ip`, `low_ip`) is in the `else` branch of `if (memwrite)`. An input edge that arrives in a cycle with **any** APB write to the GPIO is lost, including a W1C of another pin's bit. Firmware that clears one interrupt while another pin toggles loses that edge. | **functional bug** | Goal `cp_edge_on_write`; check C-F4 flags the lost edge. | Capture every cycle and apply the W1C as a mask: `rise_ip <= (rise_ip \| new_rise) & ~w1c_mask` (same for fall; high/low unaffected by a write). |
| F-5 | `gpio_apb.sv:100`, `plic_apb.sv:115`, `spi_apb.sv:151` | GPIO, PLIC and SPI have no PSTRB: a byte/halfword store writes the whole register with the core's replicated store data. For example, `sb` to GPIO OUTPUT_VAL byte 1 also overwrites bytes 0, 2 and 3. CLINT, SYSCTRL and UART honour byte access. | functional limitation | Subword writes to these three are not a goal (`apb_bridge_cov`); check C-F5 reports the first one. | Either document "word access only" for these blocks in the register map (and in G1 1.8), or add PSTRB (bridge already provides it). |
| F-6 | `rom_ahb.sv:44` | A write to the boot ROM is dropped with an OKAY response, so no store access fault (cause 7) is raised. | spec choice | Not a goal (`core_ldst`, `uncore_map`). | Decide with B3 / G1 1.8: keep as documented behaviour, or answer ERROR for writes (R11 already does this for holes). |
| F-7 | `uartPC16550D.sv` | **Obsolete (R17, 2026-12-14):** the UART no longer has parity options, so stick parity does not apply. (Was: stick parity LCR[5] not implemented.) | — | — | — |
| F-8 | `core_debug_ahb.v:192–195` | The debugger fault flags (GPI8[7:4]) cover causes 2, 5/7, 3 and 0 only. Causes 1, 4, 6 and 11 latch but raise no flag (noted with R14). | debug usability | `coredbg_trap_latch` has a bin per cause class, so the gap is visible in the report. | Add causes 1/4/6 to flag 1 (access fault / address) or a new flag, if the host tool should show them. |

| F-9 | `csr_file.v:171` | `mcountinhibit` keeps all 32 bits written. Bit 1 (TM) must be read-only zero (privileged spec: there is no inhibit for `time`). Bits of the unimplemented HPM counters are WARL and may stay. No functional effect (bit 1 drives nothing). | low (spec) | Check C-F9 warns once (`csr_exhaustive_stress` and `csr_fields_stress` write it). | Mask the write: `mcountinhibit <= CSRWriteValM & 32'h0000_0005`. |
| F-10 | `spi_apb.sv:280` | The RX FIFO pop (`ReceiveFIFOReadInc`) is gated by `PSEL` and "not empty" only, not by the access phase or `PWRITE`. (a) When the FIFO fills between the setup and access phase of an RXDATA read, the read reports "empty" and the byte is popped one cycle later; if the next APB transfer is not an RXDATA read (a CPU polling loop has gaps) the byte is lost. (b) A **write** to RXDATA pops a byte. This is the race seen on the Pi 4 boot bring-up (the loader now waits on the RX watermark). | **functional bug** | Goal `cp_race` (`spi_interrupt_enables`); check C-F10 warns once when a byte leaves the FIFO without an RXDATA read returning it. SPI unit phase 5 provokes it on purpose (odd rounds). | Decide the pop in the setup phase of a read, from the same FIFO state the read data is captured from: `ReceiveFIFOReadInc <= (Entry == SPI_RXDATA) & ~ReceiveFIFOEmpty & PSEL & ~PENABLE & ~PWRITE`. A read then pops exactly when it returns a byte. |

Observations (no functional error, listed for completeness):

| ID | Where | Observation |
|---|---|---|
| O-1 | `datapath.v:232`, `hazard.v:65` | For CSRRWI/CSRRSI/CSRRCI the `uimm` field is treated as rs1 by the hazard unit, so a load whose rd equals the uimm value causes a needless one-cycle stall (and a harmless forward). Performance only. `core_forwarding` excludes these from the rs1 consumer bins. |
| O-2 | `plic_apb.sv:100` | The PLIC has no claim/complete gateway. Sources are level-sensitive and a claim read does not clear the pending bit. The coverage models the design as built (claim read value); confirm that this is the intended programming model. |
| O-3 | `uartPC16550D.sv` | Obsolete (R17): no RX FIFO any more. (Was: RX FIFO overrun at 15 entries.) |
| O-4 | `uartPC16550D.sv` | Obsolete (R17): no OUT2 pin any more; INTR goes straight to the PLIC. |

## 6. Waivers and exclusions

**Policy (D-3):**
1. Nothing is excluded before a dry run.
2. Each code-coverage hole of the dry run is triaged as one of:
   * **T**: reachable, so write or extend a test;
   * **B**: reveals a bug, so fix the RTL and re-run;
   * **U**: unreachable by design, so waive it with an entry below and a tool exclusion that names the waiver ID.
3. Functional-coverage holes are closed by tests only. A bin is never removed from a model to reach 100 %; if a bin turns out to be wrong it is corrected in the model with a note here.

**Waiver table (filled after the dry run):**

| ID | Scope | Item | Why unreachable | Tool exclusion |
|---|---|---|---|---|
| W-C1 | core_cov | `cg_fwd cp_prod_m` bin `P_LINK` (and `P_LINK` in `cg_fwd_w`) | A JAL / JALR redirects in E; the next instruction that executes is its target, which reaches E two cycles later, when the jump is past W. The link value reaches the target through the register file only (`cg_rf_bypass`). Stalls only delay the target. | none: corrected in the model as `ignore_bins` (2026-12-15); section 14 raises an error if a link value is ever forwarded |
| W-C2 | core_cov | `cg_ebu cp_replay`, `cp_lsu_win` | Inside the core the LSU's request cycle is an LSU stall (`ahbinterface` BusStall = Req & IDLE) and `hazard.v` stalls the IFU on it, so the IFU never requests together with a fresh LSU request: no contention, no IFU replay. The replay path is verified in `unit_verification/memcluster` (decoupled clients); its coupled mode checks the claim. | none: corrected in the model as `ignore_bins` (2026-12-15); section 14 raises an error if it happens |

**Expected U candidates, to be confirmed against the first report and NOT excluded now:**
* **Constant outputs:**
  * the core: `HBURST`, `HMASTLOCK`, `HPROT[3:1]` (`ebu.v`);
  * the bridge: `HRESP` (`ahbapbbridge.sv`);
  * the slaves: `PREADY` = 1, and `HRESPRom` / `HRESPRam` = 0.
* **Tied inputs in the SoC:** the external `MExtInt` pin and `core_step_controller.core_stall_ext_i`. PLIC source 4 is no longer tied: it is the accelerator's interrupt since 2026-12-12.
* **Unconnected IFU-side write outputs** of the shared `ahbinterface` (W287b waiver), and UART `TXRDYb` / `RXRDYb` (DMA lines, E19).
* **`default` arms of fully decoded case statements:** e.g. the `ebu` owner mux, `trap_unit` cause chain fall-through, and `alu_decoder` funct3 default.
* **Reserved register bits** that read 0.
* **Simulation-only code:** the 16550 `$write` sits under `ifndef SYNTHESIS`. It is compiled and executed in simulation, so it will not show as a hole.

## 7. Decisions and conflicts for review

| ID | Decision | Alternative considered | Why |
|---|---|---|---|
| D-1 | Both simulators through a shim (`SIM=questa\|vcs`), chosen by the user 2026-12-11. VCS + urg/Verdi is the sign-off tool (EDA list); Questa serves dry runs. | Port every Makefile to VCS by hand. | One switch for ~30 flows; no change to the passing Questa regression; VCS-only option risks remain (§8). |
| D-2 | Code coverage on the RTL only, merged by design unit over all flows; 4.9 from the unit benches only. | Instance-based per testbench. | The checklist asks for core / SoC numbers, not per-bench numbers. |
| D-3 | No exclusions before triage. | Pre-exclude defaults and tie-offs (`-coverexcludedefault` etc.). | Blanket exclusion would also hide reachable defaults, such as the CSR read mux default, which is a real path. |
| D-4 | Functional models bound to RTL modules. | Covergroups in each testbench. | One model serves every flow (incl. C and assembly suites); it sees internal pipeline state. |
| D-5 | Reference checks inside the models; failing events not sampled. | Pure coverage. | Otherwise a wrong behaviour could fill a bin ("bug as feature"). |
| D-6 | Checks of known open findings warn once by default; `FCOV_FINDINGS_FATAL=1` makes them errors. | Always error. | The first dry run must produce a report even with known findings open. **For sign-off: either close F-2..F-5 or run with FATAL and waive.** |
| D-7 | `COV=1` runs may fail where `COV=0` passes. | Make checks non-fatal. | Intended: the checks are part of the verification. |
| D-8 | Goals: every bin, except the "not a goal" entries listed in §3 (each impossible by spec / design, or an open finding of §5). | Weighting / percentage goals per group. | Keeps the goal at 100 % of meaningful bins, as the checklist asks ("goals all met"). |
| D-9 | Wait-state buckets 0 / 1 / 2–3 / 4+. | 0 / 1 / 2–3 / 4–7 / 8+. | The RAM models insert 0–4 waits; 8+ would only be reachable through debugger contention. |
| D-10 | VCS: the `vlog` calls are recorded and compiled at the first `vsim` (2-step `vcs`). | 3-step `vlogan`/`vcs`. | Avoids library mapping files; compile errors then appear in the `vsim` step log (`work/vcs_elab_*.log`). |
| D-11 | ALU operand-class crosses at core level (490 + 294 bins). | Value coverage at unit level only (4.4). | The checklist corners must hold through the pipeline (forwarding, M-stage values); the arch tests plus the torture tests are expected to close most of it. |
| D-12 | Existing UVM collectors kept as they are. | Fold them into the new models. | They pass today and own 6.2/6.3 evidence (`soc_reg_all_test`). |

## 8. Expected holes and work after the first run (predictions)

These are predictions from reading the present tests; the dry run decides.

* **Core:**
  * the CSR × operation cross (25 CSRs × read/write/set/clear) needs a CSR exhaustive test (e.g. `mcounteren`/`mcountinhibit`/`mcycleh` set/clear);
  * every exception cause with vectored `mtvec`;
  * interrupt × instruction class (incl. WFI, FENCE, mret);
  * simultaneous MEI + MSI / MTI pending;
  * a nested interrupt;
  * the F-2 / F-3 write attempts (they will show the findings);
  * `X_ILL_*` kinds beyond suite 02's 44 encodings;
  * ALU corner crosses not hit by arch + torture;
  * debug freeze with an LSU address held / done.
* **UART:**
  * 5/6/7-bit characters, 2 stop bits, odd/even parity in both directions;
  * parity, framing, break and overrun errors;
  * the modem deltas and loopback;
  * each RX trigger level;
  * stick parity (F-7).
* **SPI:** all 4 modes × both bit orders, frame lengths 1–7, hold/off CS modes, each delay, and the watermark classes.
* **GPIO:** an edge during an APB write. This will show F-4.
* **PLIC:** a tie, a threshold mask, priority 0.
* **CLINT:** the mtime carry (write `mtime = 0xFFFF_FFF0`) and byte-strobed timer writes.
* **SYSCTRL:** a byte-strobed RESET_VEC and the 0xDEADBEEF holes.
* **SoC:**
  * a soft core reset while the core has a transfer in flight;
  * a peripheral reset during traffic;
  * a boot through the low alias with remap on;
  * debugger traffic over FT1248.
* **Debugger:** all ADP commands in both cases with and without parameter, a debugger bus error, a trace buffer wrap, and the watchdog step end.

## 9. How to run (for you to run on the server; nothing was run here)

Extension of 2026-12-14 (§3.1), the new stimulus alone:
```bash
make -C SoC_verification/unit_tests/clint   run COV=1
make -C SoC_verification/unit_tests/plic    run COV=1
make -C SoC_verification/unit_tests/gpio    run COV=1
make -C SoC_verification/unit_tests/spi     run COV=1
make -C SoC_verification/unit_tests/sysctrl run COV=1
make -C rtl_verification/final_tests/02_pipeline_hazard_stress test_isa_operands test_zicntr test_csr_fields test_trap_corners COV=1
make -C rtl_verification/final_tests/06_debugger_subsystem test_adp_protocol COV=1
make cov_report
```
Expected `[FCOV FINDING]` warnings: F-2, F-3, F-9 (CSR writes), F-4 (GPIO), F-10 (SPI phase 5).


```bash
# 0. compile check of the models only (seconds; bind targets are resolved later, at elaboration)
vlib /tmp/fcovchk && vlog -sv -work /tmp/fcovchk +incdir+coverage/fcov coverage/fcov/cov_pkg.sv coverage/fcov/*_cov.sv   # Questa
mkdir -p /tmp/fcovvcs && cd /tmp/fcovvcs && vlogan -full64 -sverilog +incdir+$OLDPWD/coverage/fcov $OLDPWD/coverage/fcov/cov_pkg.sv $OLDPWD/coverage/fcov/*_cov.sv; cd -   # VCS analysis only

# 1. Questa dry run of everything with coverage, then the report
make regress COV=1                     # report: regression_logs/<stamp>/coverage/coverage_summary.md

# 2. the same on VCS (sign-off tool); vcs and urg on PATH
make regress COV=1 SIM=vcs

# single flows, e.g.
make -C rtl_verification/final_tests/02_pipeline_hazard_stress test_all COV=1
make -C SoC_verification/soc_coreless test_reg_all COV=1 SIM=vcs
make cov_report [SIM=vcs]              # merges coverage_db/
```
First things to look at:
* every `[FCOV CHECK]` error: a real bug, or a model error to fix here;
* every `[FCOV FINDING]` warning;
* in `cov_report.log`, any `vcover` / `urg` option a tool version rejects (the script tries known alternatives).

Under VCS, look for testbench constructs that are Questa-only (a `vcs_elab_*.log` failure).

## 10. Limits and risks

* **First run (2026-12-11, Questa):** the core, SoC and SYSCTRL models failed to compile because three identifiers were
  SystemVerilog reserved words: `vectored` (`core_cov` sample argument), `soft` (a `soc_cov` bin name, and a
  `sysctrl_cov` argument). They were renamed `vec_mode`, `soft_core` and `soft_rst`. A scan of all models found no
  other reserved word used as an identifier. The ADP, step-controller, bus-mux and APB-bridge models (and `cov_pkg`)
  compiled in that run (suites 04 and 08 passed).
* **Second run (2026-12-11, Questa):** 26 of 27 steps passed. The coreless UVM tests failed with `vopt-10717`: a bind
  whose target module is compiled but not instantiated (the coreless bench compiles all of `source/` but has no
  core or debugger). The shim now passes `-voptargs=... -suppress 10717` on coverage runs (nothing to cover there).
  The report listed each module-scoped covergroup once per bench, because Questa makes one TYPE per instance path.
  `cov_report.py` now builds the union over all benches (a bin is covered if any bench hit it), writes
  `functional_holes.txt`, and can re-parse existing reports with `--from-reports`.

* **Not compiled here.** The 15 SystemVerilog files have only been reviewed by hand. Step 0 of §9 is their first compile.
* **Simulator options.** The `vcover`/`urg` options follow the 2023-era documentation. The report script falls back to alternatives for the ones that differ between versions (`vcover merge -inputs/-out` vs positional, `-html -output` vs `-htmldir`).
* **Questa coverage compile.** The RTL is compiled in one `vlog` call and the testbench in another. A testbench that relied on a `` `define `` from an RTL file on the same command line would fail. Headers given as files (`*.vh`) are passed to both calls; no such dependency was found by inspection.
* **VCS portability** of the testbenches (e.g. `$root` references from packages in soc_full_core, Questa suppress codes) has never been exercised. Failures show in `work/vcs_elab_*.log`.
* **Performance.** The core model decodes three instructions per cycle and samples on every retire. Expect slower `COV=1` runs; the long runs (6.18) can stay without coverage.
