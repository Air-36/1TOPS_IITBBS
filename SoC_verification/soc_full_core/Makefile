# ==============================================================================
# Makefile: Full 1TOPS RISC-V SoC Verification (Core + Memory + VIPs)
# ==============================================================================

# RTL is compiled in place from source/ (no copies of the RTL are kept in SoC_verification).
RTL_DIR       ?= ../../source
RCONVCOTM_DIR ?= $(RTL_DIR)/../rconvcotm
VIP_DIR       := ../vip
TB_DIR        := tb
ENV_DIR       := env
TEST_DIR      := tests
FW_DIR        := firmware

VSIM_CMD      := module load mentor/questasim/2023.4_5 && vsim
VLOG_CMD      := module load mentor/questasim/2023.4_5 && vlog

# 7053: the tests reach tb_soc_full_top signals via $root from inside a package (Questa: suppressible)
# RAM wait states (6.14 / 6.18 variants): make test_xxx RAM_LATENCY=2
RAM_LATENCY   ?= 0
# Seed for $urandom (regression sweeps: make test_xxx SEED=7)
SEED          ?= 1

VLOG_OPTS     := -sv -timescale "1ns/1ps" +acc=all -suppress 12110,2244,7033,2892,13314,7053
ifneq ($(RAM_LATENCY),0)
VLOG_OPTS     += +define+SOC_RAM_LATENCY=$(RAM_LATENCY)
endif
# Known open core bug N3 (request changes during a wait state) only shows with RAM wait states;
# N3 is fixed (2026-12-06), so a violation is an error (XFAIL_N3=0); XFAIL_N3=1 downgrades it to [XFAIL N3].
XFAIL_N3      ?= 0
VSIM_OPTS     := -c -voptargs="+acc" -sv_seed $(SEED) -suppress 12110,2244,7033,2892,13314,7053 -do "run -all; quit -f"
ifeq ($(XFAIL_N3),1)
VSIM_OPTS     += +XFAIL_N3
endif
# completion limits grow with the RAM wait states: x(2*RAM_LATENCY+1)
ifneq ($(RAM_LATENCY),0)
VSIM_OPTS     += +CYCLE_SCALE=$(shell expr 2 \* $(RAM_LATENCY) + 1)
endif

INCLUDES      := +incdir+$(VIP_DIR)/gpio_vip \
                 +incdir+$(VIP_DIR)/irq_vip \
                 +incdir+$(VIP_DIR)/uart_vip \
                 +incdir+$(ENV_DIR) \
                 +incdir+$(TEST_DIR) \
                 +incdir+$(TB_DIR) \
                 +incdir+../common \
                 +incdir+$(RTL_DIR)/uncore \
                 +incdir+$(RTL_DIR)/components \
                 +incdir+$(RTL_DIR)/main \
                 +incdir+$(RTL_DIR)/debugger

# Source files
RTL_SRCS      := $(RTL_DIR)/components/*.v \
                 $(RTL_DIR)/uncore/*.sv \
                 $(RTL_DIR)/../rconvcotm/src/*.v \
                 $(RTL_DIR)/debugger/*.v \
                 $(RTL_DIR)/debugger/*.sv \
                 $(RCONVCOTM_DIR)/src/*.v \
                 $(RTL_DIR)/main/riscv_cpu.v \
                 $(RTL_DIR)/main/soc/riscv_soc_ahb.v

VIP_SRCS      := $(VIP_DIR)/gpio_vip/gpio_if.sv \
                 $(VIP_DIR)/gpio_vip/gpio_pkg.sv \
                 $(VIP_DIR)/irq_vip/irq_if.sv \
                 $(VIP_DIR)/irq_vip/irq_pkg.sv \
                 $(VIP_DIR)/uart_vip/uart_if.sv \
                 $(VIP_DIR)/uart_vip/uart_pkg.sv

# SPI boot streams and partner model come from suite 09 (built there by `make streams`)
SPI_BOOT_DIR  := $(RTL_DIR)/final_tests/09_spi_boot_e2e
BOOT_STREAM0  ?= $(SPI_BOOT_DIR)/build/mode0.bin
BOOT_STREAM1  ?= $(SPI_BOOT_DIR)/build/mode1.bin

TB_SRCS       := $(TB_DIR)/soc_ctrl_if.sv \
                 $(TB_DIR)/spi_flash_model.sv \
                 $(SPI_BOOT_DIR)/tb/spi_partner_model.sv \
                 $(TB_DIR)/cpu_exec_monitor.sv \
                 $(TB_DIR)/ahb_protocol_checker.sv \
                 $(TB_DIR)/apb_protocol_checker.sv \
                 ../common/soc_liveness_checker.sv \
                 $(ENV_DIR)/soc_full_env_pkg.sv \
                 $(TEST_DIR)/soc_full_tests_pkg.sv \
                 $(TB_DIR)/tb_soc_full_top.sv

.PHONY: all firmware compile clean all_tests streams test_reset_stress test_reset_stress_ws test_stress_ws test_longrun test_longrun_ws

all: firmware compile

firmware:
	$(MAKE) -C $(FW_DIR) all

compile:
	$(VSIM_CMD) -c -do "vlib work; quit -f"
	$(VLOG_CMD) $(VLOG_OPTS) $(INCLUDES) $(RTL_SRCS) $(VIP_SRCS) $(TB_SRCS)

# --- Test Targets ---
test_bringup: compile
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/fw_boot_bringup_instr.mem \
		+DATA_MEM=$(FW_DIR)/fw_boot_bringup_data.mem \
		+UVM_TESTNAME=soc_full_bringup_test

test_gpio: compile
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/fw_gpio_vip_instr.mem \
		+DATA_MEM=$(FW_DIR)/fw_gpio_vip_data.mem \
		+UVM_TESTNAME=soc_full_gpio_test

test_uart: compile
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/fw_uart_stream_instr.mem \
		+DATA_MEM=$(FW_DIR)/fw_uart_stream_data.mem \
		+UART_SERIAL_CHECK +UVM_TESTNAME=soc_full_uart_test

test_spi: compile
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/fw_spi_loopback_instr.mem \
		+DATA_MEM=$(FW_DIR)/fw_spi_loopback_data.mem \
		+UVM_TESTNAME=soc_full_spi_test

test_clint_timer: compile
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/fw_clint_timer_irq_instr.mem \
		+DATA_MEM=$(FW_DIR)/fw_clint_timer_irq_data.mem \
		+UVM_TESTNAME=soc_full_clint_test

test_clint_sw: compile
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/fw_clint_sw_irq_instr.mem \
		+DATA_MEM=$(FW_DIR)/fw_clint_sw_irq_data.mem \
		+UVM_TESTNAME=soc_full_clint_test

test_plic: compile
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/fw_plic_gpio_irq_instr.mem \
		+DATA_MEM=$(FW_DIR)/fw_plic_gpio_irq_data.mem \
		+UVM_TESTNAME=soc_full_plic_test

test_rconvcotm: compile $(FW_DIR)/fw_rconvcotm_instr.mem
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/fw_rconvcotm_instr.mem \
		+DATA_MEM=$(FW_DIR)/fw_rconvcotm_data.mem \
		+UVM_TESTNAME=soc_full_rconvcotm_test

test_stress: compile
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/fw_nested_irq_stress_instr.mem \
		+DATA_MEM=$(FW_DIR)/fw_nested_irq_stress_data.mem \
		+UVM_TESTNAME=soc_full_stress_test

test_suite: compile
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/fw_all_periph_suite_instr.mem \
		+DATA_MEM=$(FW_DIR)/fw_all_periph_suite_data.mem \
		+UART_SERIAL_CHECK +UVM_TESTNAME=soc_full_suite_test

# Boot tests: real generated boot ROM + SPI partner serving a make_image.py stream.
# Streams are built by suite 09 (needs the RISC-V GCC and pyelftools); built once if missing.
streams:
	@if [ ! -f $(BOOT_STREAM0) ] || [ ! -f $(BOOT_STREAM1) ]; then $(MAKE) -C $(SPI_BOOT_DIR) streams; fi

test_boot_mode0: compile streams
	$(VSIM_CMD) $(VSIM_OPTS) -gUSE_BOOTROM=1 work.tb_soc_full_top \
		+STREAM=$(BOOT_STREAM0) \
		+UVM_TESTNAME=soc_full_boot_test

test_boot_mode1: compile streams
	$(VSIM_CMD) $(VSIM_OPTS) -gUSE_BOOTROM=1 work.tb_soc_full_top \
		+BOOT_EXT_ROM +STREAM=$(BOOT_STREAM1) \
		+UVM_TESTNAME=soc_full_boot_test

# --- G6 sign-off tests ---------------------------------------------------------
# 6.14: resets at random points while the CPU runs (RAM images reloaded in each reset)
#
# The wait-state variants use fw_longrun_stress for a fixed iteration count (its run length
# is easy to bound); fw_nested_irq_stress also works with wait states since its timer period
# follows the handler cost (D3, 2026-12-06).
RESETS   ?= 8
RESET_FW ?= fw_nested_irq_stress
LONGRUN_ITERS ?= 0
test_reset_stress: compile $(FW_DIR)/$(RESET_FW)_instr.mem
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/$(RESET_FW)_instr.mem \
		+DATA_MEM=$(FW_DIR)/$(RESET_FW)_data.mem \
		+LONGRUN_ITERS=$(LONGRUN_ITERS) \
		+RESETS=$(RESETS) +UVM_TESTNAME=soc_full_reset_stress_test

# 6.14: the same with RAM wait states (resets land in fetch / load-store wait states)
test_reset_stress_ws:
	$(MAKE) test_reset_stress RAM_LATENCY=2 RESET_FW=fw_longrun_stress LONGRUN_ITERS=20

# 6.14: interrupt + memory stress with RAM wait states (fw_longrun_stress, 40 iterations)
test_stress_ws:
	$(MAKE) test_longrun RAM_LATENCY=2 LONGRUN_ITERS=40

# 6.18: ~10 M cycle run under the liveness checker (needs fw_longrun_stress built: make firmware)
$(FW_DIR)/%_instr.mem: $(FW_DIR)/%.c
	$(MAKE) -C $(FW_DIR) $*_instr.mem

test_longrun: compile $(FW_DIR)/fw_longrun_stress_instr.mem
	$(VSIM_CMD) $(VSIM_OPTS) work.tb_soc_full_top \
		+INSTR_MEM=$(FW_DIR)/fw_longrun_stress_instr.mem \
		+DATA_MEM=$(FW_DIR)/fw_longrun_stress_data.mem \
		+LONGRUN_ITERS=$(LONGRUN_ITERS) +UVM_TESTNAME=soc_full_longrun_test \
		+uvm_set_verbosity=uvm_test_top.env.scb,SCB_GPIO,UVM_NONE,run

test_longrun_ws:
	$(MAKE) test_longrun RAM_LATENCY=1

all_tests: test_bringup test_gpio test_uart test_spi test_clint_timer test_clint_sw test_plic test_rconvcotm test_stress test_boot_mode0 test_boot_mode1 test_suite

clean:
	rm -rf work transcript *.wlf
	$(MAKE) -C $(FW_DIR) clean

# Simulator / coverage switch: SIM=questa|vcs, COV=0|1 (scripts/sim.mk). Kept last:
# including it changes $(lastword $(MAKEFILE_LIST)), which the lines above use.
include $(dir $(lastword $(MAKEFILE_LIST)))../../scripts/sim.mk
# SIM=vcs or COV=1: the scripts/simshim tools instead of plain Questa
ifeq ($(SIM_SHIM_ON),1)
VSIM_CMD      := $(VSIM)
VLOG_CMD      := $(VLOG)
endif
