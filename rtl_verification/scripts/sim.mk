# =============================================================================
# scripts/sim.mk - simulator and coverage switch, included at the END of every
# simulation Makefile (after the Makefile's own uses of $(lastword $(MAKEFILE_LIST)))
#
#   make <target>                   QuestaSim, no coverage (unchanged behaviour)
#   make <target> COV=1             + code coverage (RTL only) and functional coverage
#                                     (coverage/fcov models bound in); one database per run
#                                     in COV_DIR (default <repo>/coverage_db)
#   make <target> SIM=vcs [COV=1]   the same flow on VCS (vcs / simv / urg on PATH)
#   FCOV_FINDINGS_FATAL=1           checks of open design findings become errors
#
# With SIM=vcs, or COV=1 on questa/vcs, the vlib / vlog / vsim calls go through
# scripts/simshim (see scripts/simshim/simshim.py); SIM_SHIM_ON is then 1. Other SIM values
# (suite 09: SIM=icarus) are left alone. Reports: make -C <repo> cov_report.
# =============================================================================
SIM ?= questa
COV ?= 0
SIM_MK_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
SIM_SHIM_ON :=
ifeq ($(SIM),vcs)
SIM_SHIM_ON := 1
endif
ifeq ($(SIM)$(COV),questa1)
SIM_SHIM_ON := 1
endif
ifeq ($(SIM_SHIM_ON),1)
SIM_SHIM_DIR := $(SIM_MK_DIR)/simshim
export SIM_SHIM_DIR
export PATH := $(SIM_SHIM_DIR):$(PATH)
VLIB := $(SIM_SHIM_DIR)/vlib
VLOG := $(SIM_SHIM_DIR)/vlog
VSIM := $(SIM_SHIM_DIR)/vsim
endif
export SIM COV
ifdef COV_DIR
export COV_DIR
endif
ifdef FCOV_FINDINGS_FATAL
export FCOV_FINDINGS_FATAL
endif
