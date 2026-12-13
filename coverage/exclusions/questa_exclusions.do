# =============================================================================
# Questa coverage exclusions (applied by scripts/cov_report.py to the merged UCDB)
#
# EMPTY ON PURPOSE. Nothing is excluded until a coverage dry run has shown a hole and
# the hole has been triaged in coverage_impl.md section 6 as unreachable by design.
# Every line added here must name its waiver ID from that table, e.g.
#   # W-01: tie-off, see coverage_impl.md 6.2
#   coverage exclude -du ahbinterface -togglenode HWDATA
# A hole that a test can reach is closed with a test, never excluded.
# =============================================================================
# rconvcotm accelerator integration glue (out of verification / coverage scope;
# rconvcotm RTL itself is compiled without +cover by scripts/simshim/simshim.py and
# u_rconvcotm_wrap/accel_irq in riscv_soc_ahb.v use inline coverage off pragmas).
coverage exclude -du uncore -togglenode ACCELINTR
