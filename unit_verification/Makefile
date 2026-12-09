# =============================================================================
# unit_verification/Makefile - CPU unit UVM regression on QuestaSim (checklist 4.9)
#
#   make            all units, all SEEDS
#   make alu        one unit (alu branching_unit controller hazard regfile)
#   make SEEDS="1 2 3 4 5"     seed sweep (-sv_seed)
#   make COV=1      Questa code + functional coverage, merged into cov/merged.ucdb,
#                   text report cov/report.txt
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
VCOVER ?= vcover

UNITS := alu branching_unit controller hazard regfile
SEEDS ?= 1 2 3
COV   ?= 0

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

VLOG_COV := $(if $(filter 1,$(COV)),+cover=bcesf)
VSIM_COV  = $(if $(filter 1,$(COV)),-coverage)

.PHONY: all $(UNITS) cov_report clean

all: $(UNITS)
	@echo "=== unit regression: all units passed for seeds $(SEEDS) ==="
	@if [ "$(COV)" = "1" ]; then $(MAKE) --no-print-directory cov_report; fi

$(UNITS):
	@echo "=== [UNIT] $@ ==="
	@mkdir -p logs cov
	@cd $@ && rm -rf work && $(VLIB) work >/dev/null && \
	  $(VLOG) -sv -timescale 1ns/1ps $(VLOG_COV) -f $($@_F) > ../logs/$@_compile.log 2>&1 || { cat ../logs/$@_compile.log; exit 1; }
	@fail=0; for s in $(SEEDS); do \
	  ( cd $@ && $(VSIM) -c $(VSIM_COV) -sv_seed $$s +UVM_VERBOSITY=UVM_LOW \
	      -do "$(if $(filter 1,$(COV)),coverage save -onexit ../cov/$@_s$$s.ucdb; )run -all; quit -f" \
	      work.$($@_TOP) > ../logs/$@_s$$s.log 2>&1 ); \
	  echo "--- $@ seed $$s"; \
	  $(CHECK) logs/$@_s$$s.log 'UVM_FATAL :[[:space:]]*0' || fail=$$((fail+1)); \
	done; test $$fail -eq 0

cov_report:
	$(VCOVER) merge cov/merged.ucdb cov/*_s*.ucdb
	$(VCOVER) report -summary cov/merged.ucdb > cov/report.txt
	@cat cov/report.txt

clean:
	rm -rf logs cov $(addsuffix /work,$(UNITS)) $(addsuffix /transcript,$(UNITS)) $(addsuffix /vsim.wlf,$(UNITS))
