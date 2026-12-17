# =============================================================================
# Makefile: SPI IP Unit Testbench
# Simulator: QuestaSim (vlib, vlog, vsim)
# =============================================================================

TOP_DIR := ../..
# RTL is compiled in place from source/ (no copies of the RTL are kept in SoC_verification).
RTL_DIR ?= $(TOP_DIR)/../../source
VIP_DIR := $(TOP_DIR)/vip

VLIB ?= vlib
VLOG ?= vlog
VSIM ?= vsim

TEST ?= spi_unit_test

VLOG_ARGS = -sv -timescale 1ns/1ps \
	+incdir+$(VIP_DIR)/apb_vip \
	+incdir+$(VIP_DIR)/irq_vip \
	+incdir+$(RTL_DIR)/uncore \
	+incdir+.

VSIM_ARGS = -c -voptargs="+acc" +UVM_TESTNAME=$(TEST) +UVM_VERBOSITY=UVM_LOW

all: run

compile:
	rm -rf work transcript vsim.wlf
	$(VLIB) work
	$(VLOG) $(VLOG_ARGS) \
		$(VIP_DIR)/apb_vip/apb_if.sv \
		$(VIP_DIR)/apb_vip/apb_pkg.sv \
		$(VIP_DIR)/irq_vip/irq_if.sv \
		$(VIP_DIR)/irq_vip/irq_pkg.sv \
		$(RTL_DIR)/uncore/spi_fifo.sv \
		$(RTL_DIR)/uncore/spi_controller.sv \
		$(RTL_DIR)/uncore/spi_apb.sv \
		tb_spi_unit.sv

run: compile
	$(VSIM) $(VSIM_ARGS) -do "run -all; quit -f" work.tb_spi_unit

clean:
	rm -rf work transcript vsim.wlf *.log

# Simulator / coverage switch: SIM=questa|vcs, COV=0|1 (scripts/sim.mk). Kept last:
# including it changes $(lastword $(MAKEFILE_LIST)), which the lines above use.
include $(dir $(lastword $(MAKEFILE_LIST)))../../../scripts/sim.mk
