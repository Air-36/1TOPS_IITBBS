#!/usr/bin/env bash
# =============================================================================
# check_sim_log.sh <log> <pass-regex> [quiet]
#
# Judges a simulation from its log (checklist 0.7: no false PASS). Exit 0 only if
#   - the pass marker <pass-regex> (extended regex) is in the log, and
#   - no failure marker is: simulator errors/fatals (** Error, ** Fatal, "Errors: N>0"),
#     UVM_ERROR/UVM_FATAL counts > 0, SVA $error, FAIL/FAILED/TIMEOUT/ABORT messages.
#   VCS formats too (SIM=vcs): Error-[ID], $error / $fatal ("Error: "file"..."), SVA
#   failures ("started at ... failed at ...", "Offending '...'").
#   Known-bug markers (XFAIL, XPASS) and "0 FAIL" summaries are not failures.
#   Not scanned: the simulator's echo of its own command line ("# vsim ..." etc.) and
#   its "# //" copyright banner, so plusargs such as +TIMEOUT_CYCLES=N never count.
#   TIMEOUT, deadlock and starvation count only as whole words: TIMEOUT_CYCLES,
#   no-deadlock and a_ahb_no_deadlock do not.
# Prints the result lines (and the first failure lines) so the console stays readable.
# =============================================================================
log="$1"; pass_re="$2"; quiet="${3:-}"
if [ ! -s "$log" ]; then echo "  [CHECK] FAIL: log '$log' missing or empty"; exit 1; fi

echo_re='^(# )?(vsim|vlog|vopt|vcom|qrun|vlib|vmap) |^# //'
fail_re='\*\* (Error|Fatal)|# Errors: [1-9]|Errors: [1-9][0-9]*, Warnings|UVM_(ERROR|FATAL) :[[:space:]]*[1-9]|FAIL|(^|[^A-Za-z0-9_+])TIMEOUT([^A-Za-z0-9_]|$)|\[TB ERROR\]|ABORT|(^|[^-A-Za-z0-9_])(deadlock|starvation)|ERROR:|Error-\[|^(Error|Fatal): "|started at .* failed at|^[[:space:]]*Offending '
benign_re='XFAIL|XPASS|[^0-9]0 FAIL|[^0-9]0 XFAIL|UVM_(ERROR|FATAL) :[[:space:]]*0[[:space:]]*$|fail_|_FAIL|FAIL_|0 FAILED|bad 0\)|Errors: 0|FAIL ?[=:] ?0([^0-9]|$)'

fails=$(grep -avE "$echo_re" "$log" | grep -aE "$fail_re" | grep -avE "$benign_re")
if [ -z "$quiet" ]; then
  grep -aE "$pass_re|XFAIL|\[LIVENESS\] [0-9]|\[TRAP CHECK\] traps|\[AHB CHECK\]" "$log" | grep -avE "^# \*\* " | tail -n 25 | sed 's/^/  /'
fi
if [ -n "$fails" ]; then
  echo "  [CHECK] FAIL: $(printf '%s\n' "$fails" | wc -l) failure line(s) in $log, first ones:"
  printf '%s\n' "$fails" | head -n 8 | sed 's/^/    /'
  exit 1
fi
if ! grep -aqE "$pass_re" "$log"; then
  echo "  [CHECK] FAIL: pass marker /$pass_re/ not found in $log (simulation did not finish?)"
  exit 1
fi
echo "  [CHECK] PASS ($log)"
exit 0
