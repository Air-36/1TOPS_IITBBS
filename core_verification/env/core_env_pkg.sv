// =============================================================================
// core_env_pkg - core-level UVM environment (riscv_cpu on an AHB-Lite slave)
// See core_verification/README.md.
// =============================================================================
`ifndef CORE_ENV_PKG_SV
`define CORE_ENV_PKG_SV
package core_env_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import ahb_vip_pkg::*;

  `include "rv_asm.svh"
  `include "rv_iss.svh"
  `include "core_cfg.svh"
  `include "prog_gen.svh"
  `include "core_agents.svh"
  `include "core_checker.svh"
  `include "core_env.svh"
endpackage
`endif
