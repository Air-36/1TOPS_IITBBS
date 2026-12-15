# =============================================================================
# core_verification/Makefile - core-level UVM environment (riscv_cpu on an AHB-Lite slave)
#
#   make                  configuration A and B tests, all SEEDS
#   make config_a         A: single-cycle memory, no interrupts / resets / freezes
#                            (core_ideal_test)
#   make config_b         B: wait states, ERROR responses, interrupts, resets, freezes
#                            (core_bus_test core_irq_test core_reset_test core_stress_test)
#   make run TEST=core_irq_test SEEDS="7"     one test
#   make SEEDS="1 2 3 4 5 6 7 8"              more seeds (every seed is a new program)
#   make COV=1            code + functional coverage (coverage/fcov/core_cov.sv is bound into
#                         the core by scripts/simshim; the environment's own covergroups
#                         come with it); make -C .. cov_report
#   make SIM=vcs          the same on VCS
#   FINDINGS_FATAL=1      design findings of the AHB checker / model become errors
#
# The DUT is compiled from source/ (no copy, no change). See README.md.
# =============================================================================
REPO   := $(abspath ../..)
CHECK  := $(REPO)/rtl_verification/scripts/check_sim_log.sh
COMMON := $(REPO)/rtl_verification/unit_verification/common
RTL    := $(sort $(wildcard $(REPO)/source/components/*.v)) $(REPO)/source/main/riscv_cpu.v
VLIB ?= vlib
VLOG ?= vlog
VSIM ?= vsim
SEEDS ?= 1 2 3
TESTS_A := core_ideal_test
TESTS_B := core_bus_test core_irq_test core_reset_test core_stress_test
TEST  ?= core_ideal_test
VLOG_DEFS := $(if $(filter 1,$(FINDINGS_FATAL)),+define+FINDINGS_FATAL)

.PHONY: all config_a config_b compile run clean

all: config_a config_b
	@echo "=== core-level regression: configurations A and B passed for seeds $(SEEDS) ==="

compile:
	@mkdir -p logs
	@rm -rf work && $(VLIB) work >/dev/null && \
	  $(VLOG) -sv -timescale 1ns/1ps $(VLOG_DEFS) +incdir+env +incdir+$(COMMON) \
	    $(COMMON)/ahb_if.sv $(COMMON)/ahb_vip_pkg.sv $(COMMON)/ahb_master_checker.sv \
	    $(RTL) tb/core_ifs.sv env/core_env_pkg.sv tb/core_tb_top.sv \
	    > logs/compile.log 2>&1 || { cat logs/compile.log; exit 1; }

# $(1) = tests
define run_tests
	@fail=0; for t in $(1); do for s in $(SEEDS); do \
	  COV_TEST=$${t}_s$$s $(VSIM) -c -sv_seed $$s +UVM_TESTNAME=$$t +UVM_VERBOSITY=UVM_LOW \
	    -do "run -all; quit -f" work.core_tb_top > logs/$${t}_s$$s.log 2>&1; \
	  echo "--- $$t seed $$s"; \
	  $(CHECK) logs/$${t}_s$$s.log '\[TEST_RESULT\] [A-Za-z0-9_]+ PASSED' || fail=$$((fail+1)); \
	done; done; test $$fail -eq 0
endef

config_a: compile
	@echo "=== [CORE] configuration A: single-cycle memory ==="
	$(call run_tests,$(TESTS_A))

config_b: compile
	@echo "=== [CORE] configuration B: AHB wait states, errors, interrupts, resets, freezes ==="
	$(call run_tests,$(TESTS_B))

run: compile
	$(call run_tests,$(TEST))

clean:
	rm -rf work logs transcript vsim.wlf

# Simulator / coverage switch (scripts/sim.mk). Kept last: it changes $(lastword $(MAKEFILE_LIST)).
include $(dir $(lastword $(MAKEFILE_LIST)))../scripts/sim.mk
