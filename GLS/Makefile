# =============================================================================
# Gate-level simulation of riscv_soc_chip with Synopsys VCS
#
#   make check                 are all input files found?
#   make mem | dbg | boot | accel | periph | dft | soak | jtag   zero-delay (no timing)
#   make mem_sdf | dbg_sdf | boot_sdf | ...           with SDF timing (do this second)
#
# Edit the paths below once, or pass them: make mem NETLIST=/path/soc_synth.v
# =============================================================================
SYNTH_RUNS := ../synthesis/worst_condition/runs
LATEST_RUN := $(lastword $(sort $(wildcard $(SYNTH_RUNS)/ss_*)))

NETLIST ?= $(LATEST_RUN)/netlist/soc_synth.v
SDF     ?= $(LATEST_RUN)/netlist/soc_synth.sdf

# TSMC simulation models (Verilog). STD_V may list several files.
STD_V  ?= /pdks/tsmc28/Standard_Cell/core_cell_library/gate_length_30nm/9-track/tcbn28hpcplusbwp30p140_190a/TSMCHOME/digital/Front_End/verilog/tcbn28hpcplusbwp30p140_110a/tcbn28hpcplusbwp30p140.v
IO_V   ?= /pdks/tsmc28/Standard_IO/tphn28hpcpgv18_170d/TSMCHOME/digital/Front_End/verilog/tphn28hpcpgv18_110a/tphn28hpcpgv18.v
SRAM_D ?= /home/23EC01043/sram_32kb/ts1n28hpcphvtb8192x32m8swbaso_180a
ROM_D  ?= /home/23EC01043/rom_4kb_soc/ts3n28hpcpa1024x32m16fbs_130a
SRAM_V ?= /home/23EC01043/sram_32kb/ts1n28hpcphvtb8192x32m8swbaso_180a/VERILOG/ts1n28hpcphvtb8192x32m8swbaso_180a_ssg0p81v125c.v
ROM_V  ?= /home/23EC01043/rom_4kb_soc/ts3n28hpcpa1024x32m16fbs_130a/VERILOG/ts3n28hpcpa1024x32m16fbs_130a_ssg0p81v125c.v

ARGS  ?=
MODELS = $(STD_V) $(IO_V) $(SRAM_V) $(ROM_V)
TB     = helpers/spi_partner_model.sv helpers/SYNCHRONIZER_EDGES.v helpers/f232h_ft1248_stream.v
VCS    = vcs -full64 -sverilog -timescale=1ns/1ps -debug_access+r +lint=PCWM

TESTS = mem dbg boot accel periph dft soak jtag
# testbench module and run-time arguments of each test
TOP_mem    = tb_gls_soc
TOP_dbg    = tb_gls_soc
TOP_accel  = tb_gls_soc
TOP_periph = tb_gls_soc
TOP_boot   = tb_gls
TOP_dft    = tb_gls_dft
TOP_soak   = tb_gls_soak
TOP_jtag   = tb_gls_jtag
RUN_mem    = +TEST=mem
RUN_dbg    = +TEST=dbg    +FW=fw
RUN_accel  = +TEST=accel  +FW=fw +MODEL=model +CLAUSES=8 +IMAGES=1
RUN_periph = +TEST=periph +FW=fw
RUN_boot   = +STREAM=fw/boot.bin
RUN_dft    =
RUN_soak   = +FW=fw +MODEL=model +ITER=10 +IMAGES=3
RUN_jtag   =

.PHONY: check clean $(TESTS) $(TESTS:%=%_sdf)

check:
	@ok=1; \
	for v in "NETLIST=$(NETLIST)" "STD_V=$(STD_V)" "IO_V=$(IO_V)" "SRAM_V=$(SRAM_V)" "ROM_V=$(ROM_V)"; do \
	  files="$${v#*=}"; found=1; [ -n "$$files" ] || found=0; \
	  for f in $$files; do [ -f "$$f" ] || found=0; done; \
	  if [ $$found = 1 ]; then echo "OK       $$v"; else echo "MISSING  $$v"; ok=0; fi; \
	done; \
	command -v vcs >/dev/null || { echo "MISSING  vcs is not in PATH (source the Synopsys setup)"; ok=0; }; \
	[ $$ok = 1 ]

# ---- zero-delay: path delays and timing checks off
build/%_zero.simv: $(NETLIST) %.sv $(TB) Makefile
	@mkdir -p build
	$(VCS) +nospecify +notimingcheck -top $* -Mdir=build/$*_zero.csrc \
	  $(MODELS) $(NETLIST) $(TB) $*.sv -o $@ -l build/$*_zero_compile.log

# ---- SDF: maximum delays, timing checks on
build/%_sdf.simv: $(NETLIST) $(SDF) %.sv $(TB) Makefile
	@mkdir -p build
	$(VCS) +maxdelays +neg_tchk -negdelay -sdf max:$*.u_dut:$(SDF) -top $* -Mdir=build/$*_sdf.csrc \
	  $(MODELS) $(NETLIST) $(TB) $*.sv -o $@ -l build/$*_sdf_compile.log

# ---- one zero-delay and one SDF target per test
define RULES
$(1): check build/$(TOP_$(1))_zero.simv
	./build/$(TOP_$(1))_zero.simv $$(RUN_$(1)) $$(ARGS) 2>&1 | tee $(1)_zero.log
	@grep -q "\[GLS RESULT\] PASSED" $(1)_zero.log

$(1)_sdf: check build/$(TOP_$(1))_sdf.simv
	./build/$(TOP_$(1))_sdf.simv $$(RUN_$(1)) $$(ARGS) 2>&1 | tee $(1)_sdf.log
	@grep -q "\[GLS RESULT\] PASSED" $(1)_sdf.log
endef
$(foreach t,$(TESTS),$(eval $(call RULES,$(t))))

clean:
	rm -rf build csrc simv* ucli.key *.log
