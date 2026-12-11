# =============================================================================
# unit_verification/Makefile - CPU unit UVM regression on QuestaSim (checklist 4.9)
#
#   make            all units, all SEEDS
#   make alu        one unit (alu branching_unit controller hazard regfile)
#   make SEEDS="1 2 3 4 5"     seed sweep (-sv_seed)
#   make COV=1      code + functional coverage through scripts/sim.mk (one database per
#                   seed in <repo>/coverage_db); make cov_report merges and reports them
#   make SIM=vcs    the same on VCS
#
# Every DUT is compiled from source/components (the RTL that goes to synthesis);
# the benches keep no copies. Pass/fail is judged from each log (UVM_ERROR/FATAL = 0,
# report summary present).
# =============================================================================

REPO  := $(abspath ..)
CHECK := $(REPO)/scripts/check_sim_log.sh
VLIB ?= vlib
VLOG ?= vlog
VSIM ?= vsim
UNITS := alu branching_unit controller hazard regfile
SEEDS ?= 1 2 3

alu_F            := alu_uvm.f
alu_TOP          := alu_tb_top
branching_unit_F := branch.f
branching_unit_TOP := branch_tb
controller_F     := controller_uvm.f
controller_TOP   := controller_top
hazard_F         := hazard.f
hazard_TOP       := hazard_tb
regfile_F        := regfile.f
regfile_TOP      := regfile_tb_top

.PHONY: all $(UNITS) cov_report clean

all: $(UNITS)
	@echo "=== unit regression: all units passed for seeds $(SEEDS) ==="

$(UNITS):
	@echo "=== [UNIT] $@ ==="
	@mkdir -p logs
	@cd $@ && rm -rf work && $(VLIB) work >/dev/null && \
	  $(VLOG) -sv -timescale 1ns/1ps -f $($@_F) > ../logs/$@_compile.log 2>&1 || { cat ../logs/$@_compile.log; exit 1; }
	@fail=0; for s in $(SEEDS); do \
	  ( cd $@ && COV_TEST=$@_s$$s $(VSIM) -c -sv_seed $$s +UVM_VERBOSITY=UVM_LOW \
	      -do "run -all; quit -f" \
	      work.$($@_TOP) > ../logs/$@_s$$s.log 2>&1 ); \
	  echo "--- $@ seed $$s"; \
	  $(CHECK) logs/$@_s$$s.log 'UVM_FATAL :[[:space:]]*0' || fail=$$((fail+1)); \
	done; test $$fail -eq 0

# merged report of everything in COV_DIR (all flows run with COV=1), see scripts/cov_report.py
cov_report:
	python3 $(REPO)/scripts/cov_report.py --sim $(SIM)

clean:
	rm -rf logs cov $(addsuffix /work,$(UNITS)) $(addsuffix /transcript,$(UNITS)) $(addsuffix /vsim.wlf,$(UNITS))

# Simulator / coverage switch: SIM=questa|vcs, COV=0|1 (scripts/sim.mk). Kept last:
# including it changes $(lastword $(MAKEFILE_LIST)), which the lines above use.
include $(dir $(lastword $(MAKEFILE_LIST)))../scripts/sim.mk
