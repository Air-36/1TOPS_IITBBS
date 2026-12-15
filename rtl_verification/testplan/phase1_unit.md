# Phase 1: Unit verification (G4, items 4.1–4.9)

**Scope:** the core's datapath and control units, each tested on its own against an independent reference model.
**Benches:** `unit_verification/` (UVM, constrained random + directed) and `rtl_verification/final_tests/01_core_modules/` (directed SystemVerilog).
**Regression steps:** `unit_uvm`, `suite01_core_modules` (see [README](README.md) §5).

## 1. Units and where they are verified

| RTL (`source/components/`) | Function | Unit bench | Also covered at |
|---|---|---|---|
| `alu.v` | 10 ALU operations, zero/less/less-unsigned flags | UVM `unit_verification/alu`; directed `01_core_modules/tb/tb_alu_ops.sv` | Phase 2, Phase 3 |
| `branching_unit.v` | branch decision from funct3 and ALU flags | UVM `unit_verification/branching_unit`; directed `tb_branching_unit.sv` | Phase 2, Phase 3 |
| `controller.v` + `main_decoder.v`, `alu_decoder.v`, `priv_decoder.v` | instruction decode, illegal-instruction detection (N2) | UVM `unit_verification/controller`; exhaustive `tb_decoder_legality.sv` | Phase 2 (`test_illegal`), Phase 3 |
| `hazard.v` | forwarding, load-use and CSR-use stalls, flushes, bus/debugger stalls | UVM `unit_verification/hazard` | Phase 2 (`test_hazards`) |
| `reg_file.v` | 32 × 32 register file, x0, two read ports + debug read port | UVM `unit_verification/regfile` | Phase 2 |
| `imm_extend.v` | I/S/B/J immediates | directed `tb_imm_extend.sv` | Phase 2, Phase 3 |
| `subword_unit.v` (the MIU byte/halfword logic) | store byte strobes and data replication, load sign/zero extension | directed `tb_subword_unit.sv` | Phase 2 (`test_subwords`), Phase 4 (`soc_ahb_subword_test`) |
| `datapath.v` (PC selection, pipeline registers `pl_reg_*`), `csr_file.v`, `trap_unit.v`, `ebu.v`, `ahbinterface.v` | PC unit, CSRs, traps, bus interface | **no unit bench** | Phase 2 (suite 02 checkers, suite 08), Phase 3 |

All benches compile the RTL in place from `source/components/` (no copies).

## 2. Environment

**UVM benches** (`unit_verification/<unit>/`): one agent per unit (driver, monitor, sequencer), a scoreboard holding a reference model written from the RISC-V spec, and a coverage subscriber. Each sequence runs a directed part and a random part. Seeds: `SEEDS="1 2 3"` by default. Pass = `UVM_ERROR : 0` and `UVM_FATAL : 0` and the report summary present (judged by `scripts/check_sim_log.sh`).

**Directed benches** (`01_core_modules/tb/`): a `check_*` task compares each output with the expected value and counts errors. Pass = `Test Result: PASSED` with 0 errors.

## 3. Test items

| ID | Feature | Stimulus | Check | Coverage item | Checklist |
|---|---|---|---|---|---|
| U-ALU-1 | All 10 operations (ADD, SUB, AND, OR, SLL, SLT, SLTU, XOR, SRA, SRL) and the 3 flags | UVM: each op × 5 corner values (0, 1, −1, 0x7FFF_FFFF, 0x8000_0000) as equal pairs, plus (1, −1) and (−1, 1); 100 random items | scoreboard reference model, every output and flag | `alu_cg`: `cp_operation`, `cp_a`, `cp_b` (corner bins), `cp_signs` (4 sign pairs), `cp_shift` (0, 1, 31), crosses operation × a, operation × b | 4.4 |
| U-ALU-2 | Named corner results (overflow wrap, signed vs unsigned compare, arithmetic vs logical shift) | directed: 17 named cases in `tb_alu_ops.sv` | expected value per case | — | 4.4 |
| U-BR-1 | Branch decision for every funct3 | UVM: exhaustive 8 funct3 × 8 flag combinations (Zero, Less, LessU) | reference model (BEQ/BNE on Zero, BLT/BGE on Less, BLTU/BGEU on LessU, funct3 2/3 never branch) | `branch_cg`: `cp_funct3` × `cp_zero` × `cp_less` × `cp_lessu` | 4.5 |
| U-BR-2 | Each condition true and false | directed: 12 named cases | expected decision | — | 4.5 |
| U-DEC-1 | Decode of every opcode × funct3 × funct7[5] | UVM: 11 opcodes × 8 × 2 with rs1 = rd = x1; the SYSTEM encodings (MRET, WFI, ECALL, EBREAK, illegal privileged); the 6 CSR instructions incl. the rs1 = x0 / zimm = 0 forms | 23-bit control word vs the reference model | `controller_cg`: `cp_opcode` (11 bins) × `cp_funct3` × `cp_funct7` | 4.2 |
| U-DEC-2 | Illegal encodings trap and have no side effect (N2) | UVM: 0x0000_0000, 0xFFFF_FFFF, compressed, M-extension, RV64 `ld`, MISC-MEM funct3 2, write to read-only CSR; legal corners (`csrr x0, cycle`, `fence.tso`) | `IllegalInstrD` and the gated controls vs the model | — | 4.2, 5.10 |
| U-DEC-3 | Legality of **every** encoding class | exhaustive bench `tb_decoder_legality.sv`: 128 opcodes × 8 funct3 × 128 funct7 (twice), every SYSTEM funct12 × funct3, named corners, 1 M random words; 1,557,092 words in total | for every word: illegal flag = reference; an illegal word has no register/memory/branch/CSR side effect; a legal word decodes to the right class | — (exhaustive; no sampling needed) | 4.2 |
| U-HAZ-1 | Forwarding from M and W, M priority over W, rs1, rs2, both | UVM directed sequences (ALU-to-use) | `ForwardAE/BE` vs model | `cp_forward_a/b` (none, W, M), `cp_rs1_hazard`, `cp_rs2_hazard`, `cp_both_operands`, `operand_cross` | 4.8 |
| U-HAZ-2 | Load-use stall (rs1, rs2, both), store data after load, no stall without dependency, x0 never stalls | UVM directed | `StallF/StallD/FlushE` vs model | `cp_load_use`, `cp_use_stall_flush` | 4.8 |
| U-HAZ-3 | CSR-use stall (commit `fb245c4`) and `StallIFU` | UVM directed: CSR read in E with and without a dependency; use stall with a taken branch | `StallIFU`, stall, flush | `cp_csr_use`, `cp_stall_ifu` | 4.8 |
| U-HAZ-4 | Bus (`LSUStallM`) and debugger (`ExternalStall`) stalls | UVM directed | every stall/flush output | `cp_stall_f`, `cp_stall_d`, `cp_flush_e` | 4.8 |
| U-HAZ-5 | Random mix | 5,000 random items, dependencies forced in 30–40 % | all outputs | all `hazard_cg` points | 4.8 |
| U-RF-1 | Write/read of x1–x31, x0 reads 0 and ignores writes | UVM: write every register, 200 random items, write to x0 | scoreboard memory model, both read ports and the debug port, before and after the write edge | `cp_wr_en`, `cp_wr_addr`, `cp_rd_addr1/2`, `cp_dbg_addr` | 4.3 |
| U-RF-2 | Same-cycle read and write of one register | UVM directed (x5) | pre-write value in the write cycle, new value after | `cp_same_addr` | 4.3 |
| U-IMM-1 | I, S, B and J immediates, positive and negative | directed: 6 cases | expected immediate | — | (no separate item; supports 4.2) |
| U-SUB-1 | Store byte strobes: SB at offsets 0–3, SH at 0 and 2, SW at 0 | directed | `byte_mask` | — | 4.7 |
| U-SUB-2 | Store data replication (SB, SH) | directed | `write_data_out` | — | 4.7 |
| U-SUB-3 | Load extension: LB, LBU, LH, LHU, LW | directed, one data word with negative bytes | `read_data_out` | — | 4.7 |

## 4. How to run

```bash
make -C unit_verification                    # all 5 UVM units, seeds 1 2 3
make -C unit_verification alu SEEDS="1 2 3 4 5"
make -C unit_verification COV=1 [SIM=vcs]    # code + functional coverage -> coverage_db/; make cov_report
make -C rtl_verification/final_tests/01_core_modules test_all
```

## 5. Status (2026-12-08)

- `unit_uvm`: PASS, seeds 1–3, all 5 units (`regression_logs/20261207_211356/unit_uvm.log`).
- `suite01_core_modules`: PASS, 5 benches, incl. the exhaustive decoder check (1,557,092 words, 0 errors).
- Coverage: `COV=1` goes through the common coverage flow (scripts/sim.mk, Questa or VCS; coverage_impl.md). No coverage report has been archived yet (4.9 comment "coverage report to be done"). The ALU corner crosses (G1-2/G1-3) and the size × offset matrix (G1-5) are now also measured at core level (`core_cov`: `cg_alu_r`, `cg_shift`, `cg_ldst`).

## 6. Gaps found while writing this plan

| # | Gap | Effect | Proposed action |
|---|---|---|---|
| G1-1 | **No unit bench for the PC unit** (next-PC selection in `datapath.v`). Checklist 4.1 is marked Done without evidence. | 4.1 has no unit-level evidence. | Either add a small bench, or record in 4.1 that the PC logic is verified at core level: suite 02 `branch_collision`, `misaligned_jump` (`a_reset_pc`, `a_trap_vector`), 45 arch tests, Berkeley jumps/branches, suite 08 S9.3 (reset vector). |
| G1-2 | ALU corner values are applied only as **equal** pairs (a = b) plus (1, −1)/(−1, 1). Mixed corner pairs (e.g. 0x8000_0000 − 1) rely on 100 random items. | Weak for SUB/SLT overflow corners in the UVM bench; the directed bench and the arch tests do cover them. | Add an a × b corner cross loop to `alu_sequence.sv` and a cross `cp_a × cp_b` per operation. |
| G1-3 | `cp_shift` has bins 0, 1, 31 only; checklist 4.4 also asks for shifts > 31. | Shift amounts ≥ 32 are applied (b = 0xFFFF_FFFF, 0x8000_0000) but not counted. | Add a coverpoint on `b[31:5] != 0` for shift ops. |
| G1-4 | `tb_imm_extend.sv`: 6 cases (I ±, S ±, B +, J +); no U-type (LUI/AUIPC are formed elsewhere), no negative B or J immediates, no bit-11 boundary values. | Thin unit evidence; the arch tests cover the instructions. | Add negative B/J and boundary immediates (±2048, ±4096, ±1 MB). |
| G1-5 | `tb_subword_unit.sv`: loads are checked only at some offsets (LB at 0 and 1, LH at 0, ...). 4.7 asks for **all** size × offset combinations. | 4.7 is incomplete at unit level; suite 02 `subword_access_stress` and the arch `*-align-01` tests cover the rest. | Make the load checks a loop over all sizes × all legal offsets × sign. |
| G1-6 | `01_core_modules/README.md` lists SHA-256/SHA-512 tests that do not exist in the Makefile. | Misleading documentation. | Remove them from the README. |
| G1-7 | The directed benches have no functional coverage. | 4.9's coverage report covers the UVM benches only. | Accept (directed = complete by construction), or note it in the 4.9 waiver. |
