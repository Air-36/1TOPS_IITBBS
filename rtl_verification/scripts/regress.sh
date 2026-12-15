#!/usr/bin/env bash
# =============================================================================
# regress.sh - one-command regression of the 1TOPS SoC (checklist 0.7), QuestaSim
#
#   make regress                       (from the repository root) or  scripts/regress.sh
#
# Options (environment variables):
#   SETS="unit core suites random std uvm" groups to run (default: all six)
#   SEEDS="1 2 3"                         seeds for the unit benches and the 5.6 sweeps
#   LONG=1                                also run the 10 M-cycle UVM long runs (6.18)
#   ONLY="suite02 uvm"                    run only the steps whose name contains a word
#   LIST=1                                print the steps and exit
#   SIM=questa|vcs                        simulator (default questa; vcs needs vcs/urg on PATH)
#   COV=1                                 code + functional coverage of every step; databases in
#                                         regression_logs/<date_time>/coverage_db, report by
#                                         scripts/cov_report.py at the end (coverage_summary.md)
#
# Every step is judged by its exit code; every suite/UVM Makefile judges its simulations
# from the logs (scripts/check_sim_log.sh), so a failing simulation can never print PASS.
# Logs:     regression_logs/<date_time>/<step>.log
# Summary:  regression_logs/<date_time>/regress_summary.txt  (+ regression_logs/latest_summary.txt)
# Exit code 0 only if every step passed; 1 on any failure; 3 if nothing failed but a step
# could not run (arch-test sources not readable, or Spike not found). Known open bugs show
# up as XFAIL counts.
# =============================================================================

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO" || exit 2

SETS="${SETS:-unit core suites random std uvm}"   # not GROUPS: that name is a bash built-in array
SEEDS="${SEEDS:-1 2 3}"
LONG="${LONG:-0}"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$REPO/rtl_verification/regression_logs/$STAMP"
SIM="${SIM:-questa}"
COV="${COV:-0}"
export SIM COV

# step table: group | name | command
STEPS=()
add() { STEPS+=("$1|$2|$3"); }

# --- unit (4.9) ---------------------------------------------------------------
add unit   unit_uvm            "make -k -C rtl_verification/unit_verification SEEDS='$SEEDS'"
# --- core level: riscv_cpu against the reference model (core_verification) -------
add core   core_config_a       "make -C rtl_verification/core_verification config_a SEEDS='$SEEDS'"
add core   core_config_b       "make -C rtl_verification/core_verification config_b SEEDS='$SEEDS'"
# --- directed / self-checking suites (rtl_verification/final_tests) -------------
add suites suite01_core_modules "make -C rtl_verification/final_tests/01_core_modules test_all"
add suites suite02_pipeline     "make -C rtl_verification/final_tests/02_pipeline_hazard_stress test_all"
add suites suite03_arch         "make -C rtl_verification/final_tests/03_cpu_core_arch test_all"
add suites suite04_bus_fabric   "make -C rtl_verification/final_tests/04_bus_fabric test_all"
add suites suite05_peripherals  "make -C rtl_verification/final_tests/05_peripherals test_all"
add suites suite06_debugger     "make -C rtl_verification/final_tests/06_debugger_subsystem test_all"
add suites suite07_benchmarks   "make -C rtl_verification/final_tests/07_soc_system_benchmarks test_all"
add suites suite08_debugger_ver "make -C rtl_verification/final_tests/08_debugger_verification test_all"
add suites suite09_spi_boot     "make -C rtl_verification/final_tests/09_spi_boot_e2e test_all"
# --- 5.6: memory latency / back-pressure randomisation -------------------------
add random suite02_latency_sweep "make -C rtl_verification/final_tests/02_pipeline_hazard_stress test_random SEEDS='$SEEDS'"
for s in $SEEDS; do
add random arch_waitrand_s$s     "cd rtl_verification/standard_core_tests/01_riscv_arch_test && python3 run_core_arch_test.py --wait-random --seed $s"
add random berkeley_waitrand_s$s "cd rtl_verification/standard_core_tests/02_berkeley_riscv_tests && python3 run_berkeley_tests.py --wait-random --seed $s"
add random torture_waitrand_s$s  "cd rtl_verification/standard_core_tests/06_google_riscv_dv_torture && python3 run_torture.py --wait-random --seed $s"
done
# --- standard core test suites --------------------------------------------------
add std    std01_riscv_arch     "cd rtl_verification/standard_core_tests/01_riscv_arch_test && python3 run_core_arch_test.py"
add std    std02_berkeley       "cd rtl_verification/standard_core_tests/02_berkeley_riscv_tests && python3 run_berkeley_tests.py"
add std    std03_coremark       "cd rtl_verification/standard_core_tests/03_eembc_coremark && python3 run_coremark.py"
add std    std04_dhrystone      "cd rtl_verification/standard_core_tests/04_dhrystone && python3 run_dhrystone.py"
add std    std05_embench        "cd rtl_verification/standard_core_tests/05_embench_iot && python3 run_embench.py"
add std    std06_torture        "cd rtl_verification/standard_core_tests/06_google_riscv_dv_torture && python3 run_torture.py"
# --- UVM: unit IPs, coreless SoC, full SoC (SoC_verification/run_regression.sh) ---
if [ "$LONG" = "1" ]; then
add uvm    uvm_soc              "cd rtl_verification/SoC_verification && bash run_regression.sh"
else
add uvm    uvm_soc              "cd rtl_verification/SoC_verification && SKIP_LONG=1 bash run_regression.sh"
fi

selected() {   # $1 group, $2 name
    [[ " $SETS " == *" $1 "* ]] || return 1
    [ -z "${ONLY:-}" ] && return 0
    for w in $ONLY; do [[ "$2" == *"$w"* ]] && return 0; done
    return 1
}

if [ "${LIST:-0}" = "1" ]; then
    for st in "${STEPS[@]}"; do IFS='|' read -r g n c <<< "$st"; selected "$g" "$n" && printf "%-8s %-26s %s\n" "$g" "$n" "$c"; done
    exit 0
fi

if [ "$SIM" = "vcs" ]; then
    command -v vcs >/dev/null 2>&1 || { echo "ERROR: vcs not found (load the Synopsys VCS environment first)"; exit 2; }
    [ "$COV" = "1" ] && { command -v urg >/dev/null 2>&1 || { echo "ERROR: urg not found (VCS coverage reports)"; exit 2; }; }
else
if ! command -v vsim >/dev/null 2>&1; then
    # environment modules are a shell function: source the init script if needed
    [ -z "$(type -t module)" ] && [ -f /etc/profile.d/modules.sh ] && . /etc/profile.d/modules.sh
    module load mentor/questasim/2023.4_5 >/dev/null 2>&1 || true
fi
command -v vsim >/dev/null 2>&1 || { echo "ERROR: vsim not found (module load mentor/questasim/2023.4_5)"; exit 2; }
fi
# after the tool check (the shim calls the real tools found above):
if [ "$SIM" = "vcs" ] || [ "$COV" = "1" ]; then
    # every vlib/vlog/vsim of every step goes through scripts/simshim (scripts/sim.mk does the
    # same for the Makefiles; the python runners look at SIM_SHIM_DIR)
    export SIM_SHIM_DIR="$REPO/rtl_verification/scripts/simshim"
    export PATH="$SIM_SHIM_DIR:$PATH"
    [ "$COV" = "1" ] && export COV_DIR="${COV_DIR:-$OUT/coverage_db}"
fi

if ! command -v riscv64-unknown-elf-gcc >/dev/null 2>&1 && \
   ! command -v riscv32-unknown-elf-gcc >/dev/null 2>&1 && \
   ! command -v riscv-none-elf-gcc >/dev/null 2>&1; then
    [ -z "$(type -t module)" ] && [ -f /etc/profile.d/modules.sh ] && . /etc/profile.d/modules.sh
    module load riscv32/riscv32 >/dev/null 2>&1 || true
fi

mkdir -p "$OUT"
SUMMARY="$OUT/regress_summary.txt"
{
  echo "1TOPS SoC regression  $STAMP"
  echo "git: $(git -c safe.directory='*' log --oneline -1 2>/dev/null)  $(git -c safe.directory='*' status --porcelain 2>/dev/null | grep -c . ) uncommitted file(s)"
  if [ "$SIM" = "vcs" ]; then echo "simulator: $(vcs -ID 2>/dev/null | grep -m1 -i 'version')  (SIM=vcs)"
  else echo "simulator: $(vsim -version 2>/dev/null | head -1)"; fi
  [ "$COV" = "1" ] && echo "coverage: on, databases in ${COV_DIR#$REPO/}"
  echo "groups: $SETS   seeds: $SEEDS   long runs: $LONG"
  echo
  printf "%-8s %-26s %-6s %8s %6s  %s\n" GROUP STEP RESULT SECONDS XFAIL LOG
} > "$SUMMARY"

n_pass=0; n_fail=0; n_skip=0; t_start=$(date +%s)
for st in "${STEPS[@]}"; do
    IFS='|' read -r g n c <<< "$st"
    selected "$g" "$n" || continue
    log="$OUT/$n.log"
    printf "%-8s %-26s ... " "$g" "$n"
    t0=$(date +%s)
    ( eval "$c" ) > "$log" 2>&1
    rc=$?
    dt=$(( $(date +%s) - t0 ))
    xf=$(awk '{
        if (match($0, /[0-9]+[[:space:]]+XFAIL/)) {
            s = substr($0, RSTART, RLENGTH); gsub(/[^0-9].*/, "", s); sum += s + 0
        } else if ($0 ~ /\[XFAIL/) {
            sum += 1
        }
    } END { print sum + 0 }' "$log")
    skip_msg=""                          # a tool or test source missing here: environment, not RTL
    if [ $rc -eq 0 ]; then res=PASS; n_pass=$((n_pass+1))
    elif grep -aq 'Spike (reference model) not found' "$log"; then
        skip_msg="Spike not found ($(grep -a -m1 'searched:' "$log" | sed 's/^ *searched: *//')); set SPIKE_BIN"
    elif grep -aq 'Source file for .* not found' "$log" && grep -aq 'RESULTS: 0 PASSED' "$log"; then
        skip_msg="$(grep -a -m1 'searched:' "$log" | sed 's/^ *searched: *//') is not readable; set ARCH_TEST_DIR"
    else res=FAIL; n_fail=$((n_fail+1)); fi
    if [ -n "$skip_msg" ]; then res=SKIP; n_skip=$((n_skip+1)); fi
    printf "%s  %5ss  xfail %s\n" "$res" "$dt" "$xf"
    printf "%-8s %-26s %-6s %8s %6s  %s\n" "$g" "$n" "$res" "$dt" "$xf" "${log#$REPO/}" >> "$SUMMARY"
    if [ "$res" = FAIL ]; then
        grep -aE '\[CHECK\] FAIL|FAILED|\*\* Error|UVM_(ERROR|FATAL) :[[:space:]]*[1-9]' "$log" | head -n 4 | sed 's/^/           /'
    elif [ "$res" = SKIP ]; then
        echo "           not run: $skip_msg"
    fi
done

{
  echo
  echo "TOTAL: $((n_pass+n_fail+n_skip)) steps, $n_pass passed, $n_fail failed, $n_skip not run (environment), $(( $(date +%s) - t_start )) s"
  if [ $n_fail -ne 0 ]; then echo "REGRESSION FAILED"
  elif [ $n_skip -ne 0 ]; then echo "REGRESSION INCOMPLETE: no failures, $n_skip step(s) not run"
  else echo "REGRESSION PASSED"; fi
} >> "$SUMMARY"
if [ "$COV" = "1" ]; then
    # coverage of everything that ran (failing steps included: their holes are real)
    python3 "$REPO/rtl_verification/scripts/cov_report.py" --sim "$SIM" --cov-dir "$COV_DIR" --out "$OUT/coverage" \
        > "$OUT/coverage_report.log" 2>&1 \
        && echo "coverage: $OUT/coverage/coverage_summary.md" >> "$SUMMARY" \
        || echo "coverage: report FAILED, see ${OUT#$REPO/}/coverage_report.log" >> "$SUMMARY"
fi
cp "$SUMMARY" "$REPO/rtl_verification/regression_logs/latest_summary.txt"
echo; tail -n 2 "$SUMMARY"; echo "summary: ${SUMMARY#$REPO/}"
[ $n_fail -ne 0 ] && exit 1
[ $n_skip -ne 0 ] && exit 3
exit 0
