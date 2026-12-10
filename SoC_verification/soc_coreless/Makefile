# =============================================================================
# Makefile: Full Coreless 1TOPS SoC UVM Verification
# Simulator: QuestaSim (primary) & VCS (alternative)
# =============================================================================

TOP_DIR := ..
# RTL is compiled in place from source/ (no copies of the RTL are kept in SoC_verification).
RTL_DIR ?= $(TOP_DIR)/../source
VIP_DIR := $(TOP_DIR)/vip

VLIB ?= vlib
VLOG ?= vlog
VSIM ?= vsim

TEST ?= soc_all_suite_test

VLOG_ARGS = -sv -timescale 1ns/1ps \
	+incdir+$(VIP_DIR)/ahb_lite_vip \
	+incdir+$(VIP_DIR)/apb_vip \
	+incdir+$(VIP_DIR)/gpio_vip \
	+incdir+$(VIP_DIR)/irq_vip \
	+incdir+$(RTL_DIR)/components \
	+incdir+$(RTL_DIR)/main \
	+incdir+$(RTL_DIR)/main/soc \
	+incdir+$(RTL_DIR)/uncore \
	+incdir+$(RTL_DIR)/debugger \
	+incdir+dut \
	+incdir+env \
	+incdir+tests \
	+incdir+tb \
	+incdir+$(TOP_DIR)/common

# RAM wait states for the 6.14 wait-state variants: make test_xxx RAM_LATENCY=2
RAM_LATENCY ?= 0
ifneq ($(RAM_LATENCY),0)
VLOG_ARGS += +define+SOC_RAM_LATENCY=$(RAM_LATENCY)
endif

# Seed for $urandom / randomize (regression sweeps: make test_xxx SEED=7)
SEED ?= 1
VSIM_ARGS = -c -voptargs="+acc" -sv_seed $(SEED) +UVM_TESTNAME=$(TEST) +UVM_VERBOSITY=UVM_LOW
SIM_RUN   = $(VSIM) -c -voptargs="+acc" -sv_seed $(SEED) +UVM_VERBOSITY=UVM_LOW -do "run -all; quit -f" work.tb_soc_coreless_top

all: run

compile:
	rm -rf work transcript vsim.wlf
	$(VLIB) work
	$(VLOG) $(VLOG_ARGS) \
		$(VIP_DIR)/ahb_lite_vip/ahb_lite_if.sv \
		$(VIP_DIR)/ahb_lite_vip/ahb_lite_pkg.sv \
		$(VIP_DIR)/apb_vip/apb_if.sv \
		$(VIP_DIR)/apb_vip/apb_pkg.sv \
		$(VIP_DIR)/gpio_vip/gpio_if.sv \
		$(VIP_DIR)/gpio_vip/gpio_pkg.sv \
		$(VIP_DIR)/irq_vip/irq_if.sv \
		$(VIP_DIR)/irq_vip/irq_pkg.sv \
		$(TOP_DIR)/common/soc_rst_if.sv \
		$(TOP_DIR)/common/soc_liveness_checker.sv \
		$(RTL_DIR)/components/*.v \
		$(RTL_DIR)/main/*.v \
		$(RTL_DIR)/main/soc/*.v \
		$(RTL_DIR)/uncore/*.sv \
		$(RTL_DIR)/debugger/*.v \
		$(RTL_DIR)/debugger/*.sv \
		tb/ahb_protocol_checker.sv \
		tb/spi_flash_model.sv \
		dut/riscv_soc_ahb_coreless.sv \
		env/soc_coreless_env_pkg.sv \
		tests/soc_test_pkg.sv \
		tb/tb_soc_coreless_top.sv

run: compile
	$(VSIM) $(VSIM_ARGS) -do "run -all; quit -f" work.tb_soc_coreless_top

test_reset: compile
	$(VSIM) -c -voptargs="+acc" +UVM_TESTNAME=soc_reset_test +UVM_VERBOSITY=UVM_LOW -do "run -all; quit -f" work.tb_soc_coreless_top

test_single_rw: compile
	$(VSIM) -c -voptargs="+acc" +UVM_TESTNAME=soc_ahb_single_rw_test +UVM_VERBOSITY=UVM_LOW -do "run -all; quit -f" work.tb_soc_coreless_top

test_subword: compile
	$(VSIM) -c -voptargs="+acc" +UVM_TESTNAME=soc_ahb_subword_test +UVM_VERBOSITY=UVM_LOW -do "run -all; quit -f" work.tb_soc_coreless_top

test_addr_decode: compile
	$(VSIM) -c -voptargs="+acc" +UVM_TESTNAME=soc_ahb_address_decode_test +UVM_VERBOSITY=UVM_LOW -do "run -all; quit -f" work.tb_soc_coreless_top

test_gpio_vip: compile
	$(VSIM) -c -voptargs="+acc" +UVM_TESTNAME=soc_gpio_vip_test +UVM_VERBOSITY=UVM_LOW -do "run -all; quit -f" work.tb_soc_coreless_top

test_clint_irq: compile
	$(VSIM) -c -voptargs="+acc" +UVM_TESTNAME=soc_clint_irq_test +UVM_VERBOSITY=UVM_LOW -do "run -all; quit -f" work.tb_soc_coreless_top

test_plic_irq: compile
	$(VSIM) -c -voptargs="+acc" +UVM_TESTNAME=soc_plic_irq_test +UVM_VERBOSITY=UVM_LOW -do "run -all; quit -f" work.tb_soc_coreless_top

test_remap: compile
	$(VSIM) -c -voptargs="+acc" +UVM_TESTNAME=soc_sysctrl_remap_test +UVM_VERBOSITY=UVM_LOW -do "run -all; quit -f" work.tb_soc_coreless_top

test_stress: compile
	$(VSIM) -c -voptargs="+acc" +UVM_TESTNAME=soc_concurrency_stress_test +UVM_VERBOSITY=UVM_LOW -do "run -all; quit -f" work.tb_soc_coreless_top

test_all_suite: compile
	$(VSIM) -c -voptargs="+acc" +UVM_TESTNAME=soc_all_suite_test +UVM_VERBOSITY=UVM_LOW -do "run -all; quit -f" work.tb_soc_coreless_top

# --- G6 sign-off tests ---------------------------------------------------------
# 6.2 / 6.3: every register of every peripheral, field coverage
test_reg_all: compile
	$(SIM_RUN) +UVM_TESTNAME=soc_reg_all_test

# 6.14: system resets at random points during traffic (+RESETS=n)
RESETS ?= 20
test_reset_traffic: compile
	$(SIM_RUN) +UVM_TESTNAME=soc_reset_traffic_test +RESETS=$(RESETS)

# 6.14: the same with RAM wait states (resets land inside wait states), and the
#       concurrency stress test with wait states
test_reset_traffic_ws:
	$(MAKE) test_reset_traffic RAM_LATENCY=3

test_stress_ws:
	$(MAKE) test_stress RAM_LATENCY=2

# 6.18: long random run under the liveness checker (+TRANSFERS=n; 2.5 M is about 10 M cycles)
TRANSFERS ?= 300000
test_longrun: compile
	$(SIM_RUN) +UVM_TESTNAME=soc_longrun_traffic_test +TRANSFERS=$(TRANSFERS)

test_longrun_10M:
	$(MAKE) test_longrun TRANSFERS=2500000 RAM_LATENCY=1

clean:
	rm -rf work transcript vsim.wlf *.log

# Simulator / coverage switch: SIM=questa|vcs, COV=0|1 (scripts/sim.mk). Kept last:
# including it changes $(lastword $(MAKEFILE_LIST)), which the lines above use.
include $(dir $(lastword $(MAKEFILE_LIST)))../../scripts/sim.mk
