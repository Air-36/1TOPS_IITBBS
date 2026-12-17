# ==============================================================================
# GLS/Makefile - Gate-Level Simulation (QuestaSim)
#
# Usage:
#   make run_zero        # Zero-delay SPI boot GLS (+nospecify +notimingchecks)
#   make run_dft_zero    # Zero-delay DFT 4-chain scan + JTAG TAP GLS
#   make run_dbg_zero    # Zero-delay UART ADP debugger + SRAM R/W GLS
#   make run_all_zero    # Run all 3 zero-delay GLS suites
#
#   make run_sdf         # SDF-annotated SPI boot GLS
#   make run_dft_sdf     # SDF-annotated DFT + JTAG GLS
#   make run_dbg_sdf     # SDF-annotated debugger GLS
#   make run_all_sdf     # Run all 3 SDF timing GLS suites
# ==============================================================================

VLIB ?= vlib
VLOG ?= vlog
VSIM ?= vsim

SYNTH_RUNS := ../synthesis/worst_condition/runs
LATEST_RUN := $(lastword $(sort $(wildcard $(SYNTH_RUNS)/ss_*)))

NETLIST ?= $(LATEST_RUN)/netlist/soc_synth.v
SDF     ?= $(LATEST_RUN)/netlist/soc_synth.sdf

# PDK & MC2 Verilog simulation models (override on command line if paths differ)
STD_V  ?= $(firstword $(wildcard /pdks/tsmc28/Standard_Cell/core_cell_library/gate_length_30nm/9-track/tcbn28hpcplusbwp30p140_190a/TSMCHOME/digital/Front_End/verilog/tcbn28hpcplusbwp30p140_*/*.v))
IO_V   ?= /pdks/tsmc28/Standard_IO/tphn28hpcpgv18_170d/TSMCHOME/digital/Front_End/verilog/tphn28hpcpgv18_110a/tphn28hpcpgv18.v
SRAM_V ?= $(firstword $(wildcard /home/23EC01043/sram_32kb/ts1n28hpcphvtb8192x32m8swbaso_180a/*.v))
ROM_V  ?= $(firstword $(wildcard /home/23EC01043/rom_4kb_soc/ts3n28hpcpa1024x32m16fbs_130a/*.v))

SPI_DIR := ../rtl_verification/final_tests/09_spi_boot_e2e
STREAM  ?= $(SPI_DIR)/build/mode0.bin

.PHONY: help check_files build_stream compile run_zero run_sdf run_dft_zero run_dft_sdf run_dbg_zero run_dbg_sdf run_all_zero run_all_sdf clean

help:
	@echo "Gate-Level Simulation (GLS) Targets:"
	@echo "  make run_zero      - Zero-delay SPI boot GLS"
	@echo "  make run_dft_zero  - Zero-delay DFT 4-chain + JTAG TAP GLS"
	@echo "  make run_dbg_zero  - Zero-delay UART ADP debugger GLS"
	@echo "  make run_all_zero  - Run all zero-delay GLS tests"
	@echo "  make run_sdf / run_dft_sdf / run_dbg_sdf / run_all_sdf - SDF timing GLS"
	@echo "  make clean         - Remove work library and logs"

check_files:
	@test -f "$(NETLIST)" || { echo "ERROR: NETLIST not found: $(NETLIST)"; exit 1; }
	@test -f "$(STD_V)"   || { echo "ERROR: STD_V not found (set STD_V=...)"; exit 1; }
	@test -f "$(IO_V)"    || { echo "ERROR: IO_V not found: $(IO_V)"; exit 1; }
	@test -f "$(SRAM_V)"  || { echo "ERROR: SRAM_V not found (set SRAM_V=...)"; exit 1; }
	@test -f "$(ROM_V)"   || { echo "ERROR: ROM_V not found (set ROM_V=...)"; exit 1; }

build_stream:
	@if [ ! -f "$(STREAM)" ]; then $(MAKE) -C $(SPI_DIR) streams; fi

compile: check_files build_stream
	rm -rf work
	$(VLIB) work
	$(VLOG) -sv -timescale 1ns/1ps -work work \
		"$(STD_V)" "$(IO_V)" "$(SRAM_V)" "$(ROM_V)" \
		"$(NETLIST)" \
		$(SPI_DIR)/tb/spi_partner_model.sv \
		tb_gls.sv tb_gls_dft.sv tb_gls_dbg.sv

run_zero: compile
	$(VSIM) -c +nospecify +notimingchecks +STREAM=$(STREAM) \
		-do "run -all; quit -f" work.tb_gls | tee gls_zero.log
	@grep -q "\[GLS RESULT\] PASSED" gls_zero.log

run_dft_zero: compile
	$(VSIM) -c +nospecify +notimingchecks \
		-do "run -all; quit -f" work.tb_gls_dft | tee gls_dft_zero.log
	@grep -q "\[GLS RESULT\] PASSED" gls_dft_zero.log

run_dbg_zero: compile
	$(VSIM) -c +nospecify +notimingchecks \
		-do "run -all; quit -f" work.tb_gls_dbg | tee gls_dbg_zero.log
	@grep -q "\[GLS RESULT\] PASSED" gls_dbg_zero.log

run_all_zero: run_zero run_dft_zero run_dbg_zero

run_sdf: compile
	@test -f "$(SDF)" || { echo "ERROR: SDF not found: $(SDF) (re-run Genus with write_sdf)"; exit 1; }
	$(VSIM) -c -sdftyp /tb_gls/u_dut=$(SDF) +STREAM=$(STREAM) \
		-do "run -all; quit -f" work.tb_gls | tee gls_sdf.log
	@grep -q "\[GLS RESULT\] PASSED" gls_sdf.log

run_dft_sdf: compile
	@test -f "$(SDF)" || { echo "ERROR: SDF not found: $(SDF) (re-run Genus with write_sdf)"; exit 1; }
	$(VSIM) -c -sdftyp /tb_gls_dft/u_dut=$(SDF) \
		-do "run -all; quit -f" work.tb_gls_dft | tee gls_dft_sdf.log
	@grep -q "\[GLS RESULT\] PASSED" gls_dft_sdf.log

run_dbg_sdf: compile
	@test -f "$(SDF)" || { echo "ERROR: SDF not found: $(SDF) (re-run Genus with write_sdf)"; exit 1; }
	$(VSIM) -c -sdftyp /tb_gls_dbg/u_dut=$(SDF) \
		-do "run -all; quit -f" work.tb_gls_dbg | tee gls_dbg_sdf.log
	@grep -q "\[GLS RESULT\] PASSED" gls_dbg_sdf.log

run_all_sdf: run_sdf run_dft_sdf run_dbg_sdf

clean:
	rm -rf work gls_*.log transcript vsim.wlf
