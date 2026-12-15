// =============================================================================
// VCS / urg exclusion file (urg -elfile), applied by scripts/cov_report.py
//
// EMPTY ON PURPOSE. Nothing is excluded until a coverage dry run has shown a hole and
// the hole has been triaged in coverage_impl.md section 6 as unreachable by design.
// Generate entries in Verdi (Coverage > Exclude, then save the .el) and add the waiver
// ID from coverage_impl.md as a comment above each one. A hole that a test can reach is
// closed with a test, never excluded.
// Note: rconvcotm RTL is excluded from -cm_hier by scripts/simshim/simshim.py and the
// integration wrapper in riscv_soc_ahb.v uses inline `// vcs coverage off` pragmas.
// =============================================================================
