# Unit benches of the RISC-V core (UVM)

Written 2026-12-15. They replace the five earlier UVM benches (alu, branching_unit, controller,
hazard, regfile; see "Why the old benches were replaced" below). Every DUT is compiled from
`source/components`, the RTL that goes to synthesis. No RTL was changed and nothing is copied.

**Status: not compiled or run yet.** There is no SystemVerilog/UVM compiler on the workstation
where this was written. Run the commands at the end on the server.

## Layout

| Directory | DUT | What is checked (reference) |
|---|---|---|
| `common/` | — | `unit_base_pkg` (generic item / driver / monitor / agent / scoreboard / env / test), `ahb_if`, `ahb_vip_pkg` (reactive AHB-Lite slave with wait states and ERROR windows, passive monitor, memory model), `ahb_master_checker` (AHB rules E1–E6, findings C-1/C-2) |
| `alu/` | `alu` | RV32I semantics of every operation on the documented control encoding; flags `zero/less/less_u`; unused codes give 0 |
| `branch/` | `branching_unit` | alone (all 8 × 8 funct3 × flag patterns) and fed by an `alu` doing SUB, against BEQ…BGEU on the operands |
| `imm/` | `imm_extend` | I/S/B/J immediate formats from the spec, every value class and a walking one on every instruction bit |
| `subword/` | `subword_unit` | byte lanes and strobes of SB/SH/SW, sign / zero extension of LB/LH/LBU/LHU, reserved funct3 |
| `regfile/` | `reg_file` | x0 = 0 on 3 ports, write-through in the same cycle (negedge write), no write without enable |
| `controller/` | `controller` (+ main / alu / priv decoders) | `cov_pkg::decode` (spec decoder) and a per-instruction control table; illegal ⇒ no side effect; `wfiD`; no ResultSrc 1/4 on a non-load / non-CSR instruction (would cause spurious stalls) |
| `hazard/` | `hazard` | forwarding (M over W, never x0, never from a non-writing stage), load-use / CSR-use stall, redirects, freeze; invariants (stall cascade, never stalled and flushed together) |
| `csr/` | `csr_file` | the machine-mode CSR set: read mux, write masks, trap entry / mret priority over CSR writes, mcycle / minstret counting, inhibit and carries, mip; findings F-2/F-3/F-9 warned |
| `trap/` | `trap_unit` | interrupt / exception priority (spec table 3.7), cause, mtval per cause, vectoring, gating by TrapAllowedM / LSUFaultAllowedM |
| `plregs/` | `pl_reg_fd/de/em/mw` | reset > clear > stall > load for every field; F→D bubble / NOP injection for a faulted fetch |
| `ahbif/` | `ahbinterface` (IFU and LSU instances) | pipeline-like client models on a random-wait / ERROR slave: IFU delivers PC, PC+4 … after every redirect, through stalls and the fetch buffer; LSU makes exactly one bus transfer per request with the right address / size / strobes / data; read data and BusErr at completion |
| `memcluster/` | IFU `ahbinterface` + LSU `ahbinterface` + `ebu`, wired as in `datapath.v` | the same client contracts plus the AHB hold rule (bug class N3) on the shared port; `LSUCommit` only on a held LSU phase; **coupled** (core-like) and **decoupled** clients (see below) |

`mux2/3/5`, `adder` and `reset_ff` have no bench of their own. They are trivial, and the
bench of every block that uses them exercises them fully (code coverage shows it).

## Second question: testing the core in parts (stages, controller vs datapath)

The pipeline stages are not separate modules. F, D, E, M and W are inline code in
`datapath.v`, so a stage bench would need a hand-written model of the hazard / forwarding
interplay around it. That model would be a second copy of the design. Every bug found in
this core so far (N1, N3, N8, N10, N11, the TrapM ⇄ StallM combinational loop, R15) sits
in that interplay, and the core-level environment checks it with the real logic.
"Controller alone + datapath alone" adds nothing either. The controller is combinational
and fully covered by its own bench. A datapath driven with hand-made control words is the
core with a different decoder.

One split is useful: **the memory side (IFU + LSU + EBU)**. The N3 and R15 bugs were here.
Its bus timing can be driven far harder than a program can drive it: redirects and stalls
in any cycle, independently of the LSU. That is `memcluster/`. Its decoupled mode also
reaches the EBU's IFU-replay path. That path is unreachable inside the core (waiver W-C2),
but it is still RTL. The coupled mode checks that the core-like coupling really never
reaches it.

## Why the old benches were replaced

They were UVM, but shallow:
* the controller and hazard references re-typed the RTL equations, so a wrong equation
  would have been copied into the reference;
* one fixed sequence each;
* there was no bench at all for the CSR file, trap unit, immediate unit, subword unit,
  pipeline registers, AHB interface or EBU;
* the register-file bench read registers before they were written.

The non-UVM directed tests of suite 01 (`rtl_verification/final_tests/01_core_modules`) are still in
place. The decoder-legality sweep there is exhaustive and good. The rest is superseded by
these benches. Retire suite 01 once these pass on the server.

## Coverage

Each bench has a `<unit>_coverage` subscriber (or covergroups in the client / EBU monitors).
These cover the spec corners and every control combination of the block. The directed
part of each sequence walks those bins deterministically, so each bench should reach 100 %
on one seed; the other seeds add random variety. `scripts/cov_report.py` reports them as
item "4.x".

## Running (server)

```
make -C unit_verification                          # all units, seeds 1 2 3
make -C unit_verification csr SEEDS="1 2 3 4 5"    # one unit
make -C unit_verification COV=1 && make cov_report # with coverage
```
Logs: `unit_verification/logs/<test>_s<seed>.log`; compile log `logs/<unit>_compile.log`.
