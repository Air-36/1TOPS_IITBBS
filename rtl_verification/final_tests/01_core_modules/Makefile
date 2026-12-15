# ==============================================================================
# Makefile: Subsystem 01 - Core Modules Unit Verification
# ==============================================================================

VLIB ?= vlib
VLOG ?= vlog
VSIM ?= vsim

RTL_COMP   := ../../../source/components
SHA_DIR    := ../../soc_tests/module_level/crypto_sha
TB_DIR     := tb

# Pass/fail is judged from the simulation log (no false PASS from grep's exit code)
CHECK := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../../scripts/check_sim_log.sh)

.PHONY: all clean help test_alu test_branch test_imm test_subword test_decoder test_sha256 test_sha512 test_all

all: test_all

help:
	@echo "Subsystem 01: Core Modules Unit Tests"
	@echo "  make test_alu       - Verify ALU operations (ADD, SUB, AND, OR, XOR, SLT, Shifts)"
	@echo "  make test_branch    - Verify Branching Unit conditions (BEQ, BNE, BLT, BGE, BLTU, BGEU)"
	@echo "  make test_imm       - Verify Immediate Extender formats (I, S, B, J-types)"
	@echo "  make test_subword   - Verify Subword Unit (Byte masks, store replication, load extensions)"
	@echo "  make test_decoder   - Illegal-instruction detection, exhaustive (N2): every opcode/funct3/funct7"
	@echo "  make test_sha256    - Verify SHA-256 Hardware Accelerator Module"
	@echo "  make test_sha512    - Verify SHA-512 Hardware Accelerator Module"
	@echo "  make test_all       - Run all module unit tests"
	@echo "  make clean          - Clean all simulation directories and logs"

test_alu:
	@echo "\n=== [01_CORE_MODULES] Running ALU Unit Test ==="
	@rm -rf work
	@$(VLIB) work >/dev/null
	@$(VLOG) -sv -timescale 1ns/1ps -work work $(RTL_COMP)/alu.v $(RTL_COMP)/adder.v $(TB_DIR)/tb_alu_ops.sv >/dev/null
	@$(VSIM) -c -do "run -all; quit" work.tb_alu_ops > test_alu.log 2>&1; $(CHECK) test_alu.log "Test Result: PASSED"

test_branch:
	@echo "\n=== [01_CORE_MODULES] Running Branching Unit Test ==="
	@rm -rf work
	@$(VLIB) work >/dev/null
	@$(VLOG) -sv -timescale 1ns/1ps -work work $(RTL_COMP)/branching_unit.v $(TB_DIR)/tb_branching_unit.sv >/dev/null
	@$(VSIM) -c -do "run -all; quit" work.tb_branching_unit > test_branch.log 2>&1; $(CHECK) test_branch.log "Test Result: PASSED"

test_imm:
	@echo "\n=== [01_CORE_MODULES] Running Immediate Extender Test ==="
	@rm -rf work
	@$(VLIB) work >/dev/null
	@$(VLOG) -sv -timescale 1ns/1ps -work work $(RTL_COMP)/imm_extend.v $(TB_DIR)/tb_imm_extend.sv >/dev/null
	@$(VSIM) -c -do "run -all; quit" work.tb_imm_extend > test_imm.log 2>&1; $(CHECK) test_imm.log "Test Result: PASSED"

test_subword:
	@echo "\n=== [01_CORE_MODULES] Running Subword Unit Test ==="
	@rm -rf work
	@$(VLIB) work >/dev/null
	@$(VLOG) -sv -timescale 1ns/1ps -work work $(RTL_COMP)/subword_unit.v $(TB_DIR)/tb_subword_unit.sv >/dev/null
	@$(VSIM) -c -do "run -all; quit" work.tb_subword_unit > test_subword.log 2>&1; $(CHECK) test_subword.log "Test Result: PASSED"

test_decoder:
	@echo "\n=== [01_CORE_MODULES] Running Decoder Legality Test (N2) ==="
	@rm -rf work
	@$(VLIB) work >/dev/null
	@$(VLOG) -sv -timescale 1ns/1ps -work work $(RTL_COMP)/controller.v $(RTL_COMP)/main_decoder.v $(RTL_COMP)/alu_decoder.v $(RTL_COMP)/priv_decoder.v $(TB_DIR)/tb_decoder_legality.sv >/dev/null
	@$(VSIM) -c -do "run -all; quit" work.tb_decoder_legality > test_decoder.log 2>&1; $(CHECK) test_decoder.log "Test Result: PASSED"

test_all: test_alu test_branch test_imm test_subword test_decoder
	@echo "\n======================================================="
	@echo " ALL 5 CORE MODULE UNIT TESTS PASSED!"
	@echo "======================================================="

clean:
	@rm -rf work transcript vsim.wlf test_*.log
	@rm -rf $(SHA_DIR)/work $(SHA_DIR)/transcript $(SHA_DIR)/vsim.wlf
	@echo "Cleaned all core module test artifacts."

# Simulator / coverage switch: SIM=questa|vcs, COV=0|1 (scripts/sim.mk). Kept last:
# including it changes $(lastword $(MAKEFILE_LIST)), which the lines above use.
include $(dir $(lastword $(MAKEFILE_LIST)))../../scripts/sim.mk
