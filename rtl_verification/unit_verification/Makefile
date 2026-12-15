# =============================================================================
# unit_verification/Makefile - UVM unit benches of the RISC-V core (checklist 4.9)
#
#   make                 every unit, every test, all SEEDS
#   make alu             one unit:  alu branch regfile imm subword controller hazard csr
#                                   trap plregs ahbif memcluster
#   make ahbif T=ahbif_random_test  one test of one unit (T must be one of the unit's tests)
#   make SEEDS="1 2 3 4 5"          seed sweep (-sv_seed)
#   make COV=1           code + functional coverage through scripts/sim.mk (one database per
#                        test and seed in <repo>/coverage_db); make cov_report merges them
#   make SIM=vcs         the same on VCS
#   make FINDINGS_FATAL=1           the AHB checker's design findings become errors
#
# Every DUT is compiled from source/components (the RTL that goes to synthesis). The
# shared UVM base and the AHB slave / monitor / checker are in common/. Pass/fail comes
# from each log (scripts/check_sim_log.sh): "[TEST_RESULT] <test> PASSED" and no error.
# See README.md for what each bench checks and covers.
# =============================================================================

REPO  := $(abspath ../..)
CHECK := $(REPO)/rtl_verification/scripts/check_sim_log.sh
VLIB ?= vlib
VLOG ?= vlog
VSIM ?= vsim
SEEDS ?= 1 2 3
UNITS := alu branch regfile imm subword controller hazard csr trap plregs ahbif memcluster

alu_TESTS        := alu_test
branch_TESTS     := branch_test
regfile_TESTS    := regfile_test
imm_TESTS        := imm_test
subword_TESTS    := subword_test
controller_TESTS := controller_test
hazard_TESTS     := hazard_test
csr_TESTS        := csr_test
trap_TESTS       := trap_test
plregs_TESTS     := plregs_test
ahbif_TESTS      := ahbif_zero_wait_test ahbif_random_test
memcluster_TESTS := memcluster_zero_wait_test memcluster_coupled_test memcluster_decoupled_test

VLOG_DEFS := $(if $(filter 1,$(FINDINGS_FATAL)),+define+FINDINGS_FATAL)
# tests run for a unit: all of them, or only T (make <unit> T=<test>)
RUN_TESTS = $(if $(T),$(filter $(T),$($@_TESTS)),$($@_TESTS))

.PHONY: all $(UNITS) cov_report clean

all: $(UNITS)
	@echo "=== unit regression: all units passed for seeds $(SEEDS) ==="

$(UNITS):
	@echo "=== [UNIT] $@ ==="
	@test -n "$(RUN_TESTS)" || { echo "ERROR: unit $@ has no test '$(T)' (tests: $($@_TESTS))"; exit 1; }
	@mkdir -p logs
	@cd $@ && rm -rf work && $(VLIB) work >/dev/null && \
	  $(VLOG) -sv -timescale 1ns/1ps $(VLOG_DEFS) -f $@.f > ../logs/$@_compile.log 2>&1 || { cat ../logs/$@_compile.log; exit 1; }
	@fail=0; for t in $(RUN_TESTS); do for s in $(SEEDS); do \
	  ( cd $@ && COV_TEST=$${t}_s$$s $(VSIM) -c -sv_seed $$s +UVM_TESTNAME=$$t +UVM_VERBOSITY=UVM_LOW \
	      -do "run -all; quit -f" work.$@_tb > ../logs/$${t}_s$$s.log 2>&1 ); \
	  echo "--- $$t seed $$s"; \
	  $(CHECK) logs/$${t}_s$$s.log '\[TEST_RESULT\] [A-Za-z0-9_]+ PASSED' || fail=$$((fail+1)); \
	done; done; test $$fail -eq 0

# merged report of everything in COV_DIR (all flows run with COV=1), see scripts/cov_report.py
cov_report:
	python3 $(REPO)/rtl_verification/scripts/cov_report.py --sim $(SIM)

clean:
	rm -rf logs $(addsuffix /work,$(UNITS)) $(addsuffix /transcript,$(UNITS)) $(addsuffix /vsim.wlf,$(UNITS))

# Simulator / coverage switch: SIM=questa|vcs, COV=0|1 (scripts/sim.mk). Kept last:
# including it changes $(lastword $(MAKEFILE_LIST)), which the lines above use.
include $(dir $(lastword $(MAKEFILE_LIST)))../scripts/sim.mk
