# ==============================================================================
# Makefile: Subsystem 02 - Pipeline Hazard & Microarchitectural Stress Verification
# ==============================================================================

VLIB ?= vlib
VLOG ?= vlog
VSIM ?= vsim

RV_GCC     := $(firstword $(shell command -v riscv64-unknown-elf-gcc riscv32-unknown-elf-gcc riscv-none-elf-gcc 2>/dev/null))
CC         := $(if $(RV_GCC),$(RV_GCC),riscv32-unknown-elf-gcc)
OBJCOPY    := $(patsubst %gcc,%objcopy,$(CC))
PYTHON     := python3

ROOT_DIR   := $(abspath ../../../source)
REPO_DIR   := $(abspath ../../..)
SRC_DIR    := $(CURDIR)/src
TB_DIR     := $(CURDIR)/testbench
ASSERT_DIR := $(CURDIR)/assertions
DBG_DIR    := $(ROOT_DIR)/debugger
# Pass/fail is judged from the simulation log (no false PASS from grep's exit code)
CHECK      := $(REPO_DIR)/rtl_verification/scripts/check_sim_log.sh

CFLAGS     := -march=rv32i_zicsr_zifencei -mabi=ilp32 -static -mcmodel=medany -nostdlib -nostartfiles -g -T $(SRC_DIR)/link.ld

# ------------------------------------------------------------------------------
# Memory latency / back-pressure knobs (checklist 5.6)
#   RAM_LATENCY    wait states on every RAM access (fetch and load/store), compile time
#   EXT_STALL_PCT  % of cycles the whole pipeline is frozen through ExternalStall (random)
#   SEED           seed of that random sequence
#   XFAIL_N3       1: an AHB request changed during a wait state (open core bug N3) is
#                  reported as "[XFAIL N3]" instead of an error. Set 0 once N3 is fixed.
# ------------------------------------------------------------------------------
RAM_LATENCY    ?= 0
EXT_STALL_PCT  ?= 0
SEED           ?= 1
XFAIL_N3       ?= 0
# interrupt_bubble_stress needs ~530k cycles at RAM_LATENCY=2-3 or 25% stall
TIMEOUT_CYCLES ?= 2000000

VLOG_DEFS = $(if $(filter-out 0,$(RAM_LATENCY)),+define+SOC_RAM_LATENCY=$(RAM_LATENCY))
SIM_ARGS  = +SEED=$(SEED) +EXT_STALL_PCT=$(EXT_STALL_PCT) +TIMEOUT_CYCLES=$(TIMEOUT_CYCLES) $(if $(filter 1,$(XFAIL_N3)),+XFAIL_N3)
RUN_TAG   = $(if $(filter-out 0,$(RAM_LATENCY) $(EXT_STALL_PCT)),_lat$(RAM_LATENCY)_stall$(EXT_STALL_PCT)_s$(SEED))

TESTS := hazard_forwarding_stress branch_collision_stress interrupt_trap_stress \
         interrupt_bubble_stress exception_trap_stress subword_access_stress apb_bus_stress \
         illegal_instr_stress misaligned_jump_stress access_fault_stress misaligned_ldst_stress \
         csr_exhaustive_stress alu_corner_stress trap_vectored_nested_stress \
         isa_operands_stress zicntr_stress csr_fields_stress trap_corner_stress

.PHONY: all help clean compile_tb sim_one run_one test_random \
        test_hazards test_branch_collision test_interrupts test_irq_bubble test_illegal test_misaligned test_misaligned_ldst \
        test_exceptions test_subwords test_apb_stress test_access_fault test_access_fault_soc \
        test_csr_exhaustive test_alu_corners test_trap_vectored_nested \
        test_isa_operands test_zicntr test_csr_fields test_trap_corners test_all

all: test_all

help:
	@echo "Subsystem 02: Pipeline Hazard & Microarchitectural Stress Suite"
	@echo "  make test_hazards          - RAW/WAR/WAW forwarding, load-use and CSR-use stalls (4.13)"
	@echo "  make test_branch_collision - Branch misprediction & pipeline shadow flush tests"
	@echo "  make test_interrupts       - CLINT timer interrupts, CSRs & mret return tests"
	@echo "  make test_irq_bubble       - Interrupts landing on bubbles/stalls, mepc/resume (4.12, N8)"
	@echo "  make test_illegal          - 44 illegal encodings trap with no side effect; wrong-path ones do not (N2)"
	@echo "  make test_misaligned       - Misaligned branch/jump targets trap (cause 0, mtval = target); JALR clears bit 0 (N9)"
	@echo "  make test_misaligned_ldst  - Misaligned loads/stores trap (cause 4 / 6, mtval = address), never reach the bus (R14)"
	@echo "  make test_exceptions       - ecall, ebreak, and illegal instruction trap tests"
	@echo "  make test_subwords         - Byte strobes (HWSTRB) & memory alignment tests"
	@echo "  make test_apb_stress       - Rapid back-to-back APB bus transfers"
	@echo "  make test_access_fault     - AHB ERROR -> access faults (cause 1/5/7), core-only bench (R10)"
	@echo "                               (AF_CONFIGS='waits:stall%:seed ...')"
	@echo "  make test_access_fault_soc - Same program on the full SoC: holes answer ERROR (uncore default slave, R11)"
	@echo "  make test_isa_operands     - x1..x31 as rd/rs1/rs2, load/store offsets, branch/JAL offsets to +-4 KiB, JALR imms"
	@echo "  make test_zicntr           - Zicntr: counting, inhibit, carries, time = mtime, exact minstret deltas"
	@echo "  make test_csr_fields       - CSR fields, written values, read-only CSR write traps, CSR->exception/mret ordering"
	@echo "  make test_trap_corners     - FENCE.I self-modifying code, interrupt vs exception, WFI x MSI/MTI/MEI, ordering"
	@echo "  make test_all              - Run all pipeline stress tests + test_access_fault"
	@echo "  make test_random           - 5.6 sweep: every test x RAM latency x ExternalStall x seeds"
	@echo "                               (CONFIGS='lat:stall ...' SEEDS='1 2 3')"
	@echo "  Knobs: RAM_LATENCY=n EXT_STALL_PCT=n SEED=n XFAIL_N3=0|1"
	@echo "  make clean                 - Remove all build and simulation artifacts"

# Assemble one program into testbench/test_instr.mem / test_data.mem
define build_prog
	@mkdir -p $(SRC_DIR)/build
	@$(CC) $(CFLAGS) $(SRC_DIR)/$(1).S -o $(SRC_DIR)/build/$(1).elf
	@$(OBJCOPY) -O binary $(SRC_DIR)/build/$(1).elf $(SRC_DIR)/build/$(1).bin
	@$(PYTHON) $(SRC_DIR)/elf2mem.py $(SRC_DIR)/build/$(1).bin $(TB_DIR)/test_instr.mem $(TB_DIR)/test_data.mem 0x8000
endef

# Compile RTL + checkers + testbench (depends only on RAM_LATENCY)
define compile_tb
	@cd $(TB_DIR) && rm -rf work && $(VLIB) work >/dev/null && \
	 $(VLOG) -sv -timescale 1ns/1ps -work work $(VLOG_DEFS) \
		+incdir+$(ROOT_DIR)/main +incdir+$(ROOT_DIR)/main/soc +incdir+$(ROOT_DIR)/components +incdir+$(ROOT_DIR)/uncore +incdir+$(DBG_DIR) \
		$(ROOT_DIR)/components/*.v $(ROOT_DIR)/main/*.v $(ROOT_DIR)/main/soc/*.v $(ROOT_DIR)/uncore/*.sv $(ROOT_DIR)/../rconvcotm/src/*.v \
		$(DBG_DIR)/*.v $(DBG_DIR)/*.sv \
		$(REPO_DIR)/rconvcotm/src/*.v \
		$(ASSERT_DIR)/*.sv $(TB_DIR)/tb_pipeline_stress.sv > compile.log 2>&1 || { cat compile.log; exit 1; }
endef

# Simulate the program currently in testbench/*.mem; the log decides pass/fail
define sim_prog
	@mkdir -p $(TB_DIR)/logs
	@cd $(TB_DIR) && COV_TEST=$(1)$(RUN_TAG) $(VSIM) -c -voptargs="+acc" -assertdebug $(SIM_ARGS) -do "run -all; quit" work.tb_signal_level \
		> logs/$(1)$(RUN_TAG).log 2>&1; \
	 $(CHECK) logs/$(1)$(RUN_TAG).log "Result: PASSED"
endef

define run_stress_test
	@echo "\n=== [02_PIPELINE_STRESS] Running $(1) (RAM_LATENCY=$(RAM_LATENCY) EXT_STALL_PCT=$(EXT_STALL_PCT) SEED=$(SEED)) ==="
	$(call build_prog,$(1))
	$(call compile_tb)
	$(call sim_prog,$(1))
endef

test_hazards:
	$(call run_stress_test,hazard_forwarding_stress)

test_branch_collision:
	$(call run_stress_test,branch_collision_stress)

test_interrupts:
	$(call run_stress_test,interrupt_trap_stress)

test_irq_bubble:
	$(call run_stress_test,interrupt_bubble_stress)

test_exceptions:
	$(call run_stress_test,exception_trap_stress)

test_subwords:
	$(call run_stress_test,subword_access_stress)

test_apb_stress:
	$(call run_stress_test,apb_bus_stress)

test_illegal:
	$(call run_stress_test,illegal_instr_stress)

test_misaligned:
	$(call run_stress_test,misaligned_jump_stress)

test_misaligned_ldst:
	$(call run_stress_test,misaligned_ldst_stress)

# ------------------------------------------------------------------------------
# R10: AHB ERROR response -> instruction / load / store access fault (cause 1 / 5 / 7).
# test_access_fault runs riscv_cpu alone on tb_access_fault.sv, whose memory model has ERROR
# windows (random waits and stalls, retire-order checks). Each AF_CONFIG is
# max-wait-states:debugger-stall-%:seed. test_access_fault_soc (R11) runs the same program on
# the full SoC, where both windows (0x8000_8000 gap, 0xE000_0000) are holes that the uncore
# default slave answers with ERROR; it is also part of TESTS, so the 5.6 sweep runs it.
# ------------------------------------------------------------------------------
AF_CONFIGS ?= 0:0:1 1:25:2 3:50:3

test_access_fault:
	@echo "\n=== [02_PIPELINE_STRESS] Running access_fault_stress (R10) ==="
	$(call build_prog,access_fault_stress)
	@cd $(TB_DIR) && rm -rf work_af && $(VLIB) work_af >/dev/null && \
	 $(VLOG) -sv -timescale 1ns/1ps -work work_af +incdir+$(ROOT_DIR)/main +incdir+$(ROOT_DIR)/components \
		$(ROOT_DIR)/components/*.v $(ROOT_DIR)/main/riscv_cpu.v $(TB_DIR)/tb_access_fault.sv \
		> compile_af.log 2>&1 || { cat compile_af.log; exit 1; }
	@mkdir -p $(TB_DIR)/logs; fail=0; \
	for cfg in $(AF_CONFIGS); do w=$${cfg%%:*}; r=$${cfg#*:}; st=$${r%%:*}; sd=$${r##*:}; \
	  log=logs/access_fault_w$${w}_st$${st}_s$$sd.log; echo "--- access_fault  waits 0..$$w  stall $$st%  seed $$sd"; \
	  ( cd $(TB_DIR) && $(VSIM) -c -lib work_af +WAITS=$$w +STALL_PCT=$$st +SEED=$$sd -do "run -all; quit" tb_access_fault > $$log 2>&1 ); \
	  ( cd $(TB_DIR) && $(CHECK) $$log "\[ACCESS FAULT\] Result: PASSED" ) || fail=$$((fail+1)); \
	done; test $$fail -eq 0

test_access_fault_soc:
	$(call run_stress_test,access_fault_stress)

test_csr_exhaustive:
	$(call run_stress_test,csr_exhaustive_stress)

test_alu_corners:
	$(call run_stress_test,alu_corner_stress)

test_trap_vectored_nested:
	$(call run_stress_test,trap_vectored_nested_stress)

# functional coverage closure (core_cov sections 9-13), added 2026-12-14
test_isa_operands:
	$(call run_stress_test,isa_operands_stress)

test_zicntr:
	$(call run_stress_test,zicntr_stress)

test_csr_fields:
	$(call run_stress_test,csr_fields_stress)

test_trap_corners:
	$(call run_stress_test,trap_corner_stress)

test_all: test_hazards test_branch_collision test_interrupts test_irq_bubble test_exceptions test_subwords test_apb_stress test_illegal test_misaligned test_misaligned_ldst test_access_fault test_access_fault_soc test_csr_exhaustive test_alu_corners test_trap_vectored_nested test_isa_operands test_zicntr test_csr_fields test_trap_corners
	@echo "\n======================================================="
	@echo " ALL 19 PIPELINE HAZARD STRESS TESTS PASSED!"
	@echo "======================================================="

# ------------------------------------------------------------------------------
# 5.6: memory latency randomisation sweep. Each CONFIG is RAM_LATENCY:EXT_STALL_PCT.
# The testbench is compiled once per latency; every test runs with every seed.
# ------------------------------------------------------------------------------
CONFIGS ?= 0:0 1:0 3:0 0:25 2:25
SEEDS   ?= 1 2 3

compile_tb:
	$(call compile_tb)

sim_one:
	$(call build_prog,$(T))
	$(call sim_prog,$(T))

test_random:
	@fail=0; runs=0; \
	for cfg in $(CONFIGS); do lat=$${cfg%%:*}; st=$${cfg##*:}; \
	  echo "\n=== 5.6 sweep: RAM_LATENCY=$$lat EXT_STALL_PCT=$$st ==="; \
	  $(MAKE) --no-print-directory compile_tb RAM_LATENCY=$$lat || exit 1; \
	  for sd in $(SEEDS); do for t in $(TESTS); do runs=$$((runs+1)); \
	    echo "--- $$t  latency $$lat  stall $$st%  seed $$sd"; \
	    $(MAKE) --no-print-directory sim_one T=$$t RAM_LATENCY=$$lat EXT_STALL_PCT=$$st SEED=$$sd || fail=$$((fail+1)); \
	  done; done; \
	done; \
	echo "\n5.6 sweep: $$runs runs, $$fail failing (logs: testbench/logs/)"; test $$fail -eq 0

clean:
	@rm -rf $(SRC_DIR)/build $(TB_DIR)/work $(TB_DIR)/work_af $(TB_DIR)/compile_af.log $(TB_DIR)/transcript $(TB_DIR)/vsim.wlf $(TB_DIR)/*.mem $(TB_DIR)/logs $(TB_DIR)/compile.log
	@echo "Cleaned all pipeline stress test artifacts."

# Simulator / coverage switch: SIM=questa|vcs, COV=0|1 (scripts/sim.mk). Kept last:
# including it changes $(lastword $(MAKEFILE_LIST)), which the lines above use.
include $(dir $(lastword $(MAKEFILE_LIST)))../../scripts/sim.mk
