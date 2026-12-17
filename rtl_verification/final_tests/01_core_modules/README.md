# Subsystem 01: Core Modules Unit Tests

## Overview
This subsystem provides standalone, self-checking unit testbenches for the fundamental datapath execution components of the RV32 core. Rather than full UVM overhead, this layer uses deterministic and corner-case directed verification to validate arithmetic, comparisons, sign-extensions, and byte alignments at the lowest hardware primitive level.

---

## Modules Tested

| Module | RTL File | Testbench | Verification Scope |
| :--- | :--- | :--- | :--- |
| **ALU** | [`components/alu.v`](file:///home/ganesh/Desktop/riscv/riscv_pipelined_quartus/components/alu.v) | `tb/tb_alu_ops.sv` | ADD, SUB, AND, OR, XOR, SLT (signed), SLTU (unsigned), SLL, SRL, SRA, zero-flag, and overflow detection. |
| **Branching Unit** | [`components/branching_unit.v`](file:///home/ganesh/Desktop/riscv/riscv_pipelined_quartus/components/branching_unit.v) | `tb/tb_branching_unit.sv` | BEQ, BNE, BLT, BGE, BLTU, BGEU comparison decisions. |
| **Immediate Extender** | [`components/imm_extend.v`](file:///home/ganesh/Desktop/riscv/riscv_pipelined_quartus/components/imm_extend.v) | `tb/tb_imm_extend.sv` | I-type, S-type, B-type, and J-type bit rearrangements and sign-extension. |
| **Subword Unit** | [`components/subword_unit.v`](file:///home/ganesh/Desktop/riscv/riscv_pipelined_quartus/components/subword_unit.v) | `tb/tb_subword_unit.sv` | SB/SH/SW byte strobes (`HWSTRB`), store data replication, and LB/LBU/LH/LHU/LW sign/zero extensions. |
| **Decoder (controller + main / ALU / priv decoders)** | `components/controller.v` etc. | `tb/tb_decoder_legality.sv` | Every opcode / funct3 / funct7 combination: illegal encodings are flagged (N2). |

---

## How to Run the Tests

Execute tests from this directory using QuestaSim:

```bash
# Run all unit tests
make test_all

# Run individual module tests
make test_alu       # ALU arithmetic, logical, and shift operations
make test_branch    # Branch conditions
make test_imm       # Immediate extension
make test_subword   # Subword load/store byte strobes
make test_decoder   # Exhaustive decoder legality (illegal-instruction detection)

# Clean simulation artifacts
make clean
```

All test targets compile fresh libraries into a temporary directory to guarantee no stale simulation artifacts are used.
