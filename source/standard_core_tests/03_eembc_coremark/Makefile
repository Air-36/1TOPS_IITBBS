# =============================================================================
# Makefile for EEMBC CoreMark 1.0 on Pure CPU Core
# =============================================================================

.PHONY: all run clean

all: run

run:
	@python3 run_coremark.py --iterations 1

clean:
	@rm -rf build work transcript vsim.wlf *.log
	@echo "[+] CoreMark test artifacts cleaned."

# Simulator / coverage switch: SIM=questa|vcs, COV=0|1 (scripts/sim.mk). Kept last:
# including it changes $(lastword $(MAKEFILE_LIST)), which the lines above use.
include $(dir $(lastword $(MAKEFILE_LIST)))../../../scripts/sim.mk
