#!/bin/bash
# Full-SoC suite on Verilator.  run_verilator.sh <repo>/source [RAM_LATENCY]
# default RTL: <repo>/source (this suite lives in source/final_tests/08_debugger_verification/soc)
R=${1:-$(cd $(dirname $0)/../../../../source && pwd)}; LAT=${2:-0}
cd $(dirname $0)
export PATH=/usr/local/lib/python3.13/dist-packages/verilator/bin:$PATH
# RAM wait states via +define+SOC_RAM_LATENCY (defparam in the testbench); the RTL is used in place
LATDEF=""; [ "$LAT" != "0" ] && LATDEF="+define+SOC_RAM_LATENCY=$LAT"
verilator $LATDEF --binary --timing -j 2 -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN -Wno-INITIALDLY -Wno-ZERODLY -Wno-PINMISSING \
  -MAKEFLAGS "OPT_FAST=-O1 OPT_SLOW=-O0 OPT_GLOBAL=-O0" --top-module tb_soc_dbg_full -Mdir obj_soc_$LAT -o sim_soc_vl \
  -I$R/main -I$R/main/soc -I$R/components -I$R/uncore -I$R/debugger \
  $R/components/*.v $R/main/riscv_cpu.v $R/main/soc/riscv_soc_ahb.v $R/uncore/*.sv \
  $R/debugger/*.v $R/debugger/*.sv $R/../rconvcotm/src/*.v $R/debugger/tb/f232h_ft1248_stream.v tb_soc_dbg_full.sv > vl_build_$LAT.log 2>&1 || { grep -m 20 "%Error" vl_build_$LAT.log; exit 1; }
./obj_soc_$LAT/sim_soc_vl
