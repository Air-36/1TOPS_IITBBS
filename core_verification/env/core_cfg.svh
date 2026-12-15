// =============================================================================
// core_cfg.svh - memory layout of the generated programs and the test configuration
// =============================================================================
// ---- layout (one flat AHB slave answers every address) ----
localparam bit [31:0] L_ENTRY      = 32'h8000_0000;   // reset entry: init code (DBG_RESET_PC too)
localparam bit [31:0] L_HANDLER    = 32'h8000_0400;   // trap handler (mtvec direct)
localparam bit [31:0] L_HANDLER_E  = 32'h8000_06FF;
localparam bit [31:0] L_VTABLE     = 32'h8000_0700;   // vector table (mtvec vectored)
localparam bit [31:0] L_ISCR_LO    = 32'h8000_0800;   // instruction-RAM scratch (stores / loads)
localparam bit [31:0] L_ISCR_HI    = 32'h8000_0FFC;
localparam bit [31:0] L_MAIN_LO    = 32'h8000_1000;   // generated main code (60 KiB)
localparam bit [31:0] L_MAIN_HI    = 32'h8000_FFF0;
localparam bit [31:0] L_PAD        = 32'h8001_7FFC;   // last word before the fetch ERROR window
localparam bit [31:0] L_FERR_LO    = 32'h8001_8000;   // fetch ERROR window (config with errors)
localparam bit [31:0] L_FERR_HI    = 32'h8001_8FFF;
localparam bit [31:0] L_DATA_LO    = 32'h8001_0000;   // data region (random init)
localparam bit [31:0] L_DATA_HI    = 32'h8001_0FFC;
localparam bit [31:0] L_STACK_TOP  = 32'h8001_7800;   // trap stack (grows down)
localparam bit [31:0] L_RESUME     = 32'h8001_7F00;   // fetch fault: where the handler resumes
localparam bit [31:0] L_MRET_SLOT  = 32'h8001_7F04;   // interrupt on an mret: where it would go
localparam bit [31:0] L_NEST_FLAG  = 32'h8001_7F08;   // 1: the handler opens a nesting window
localparam bit [31:0] L_IRQ_ACK    = 32'h8001_7F10;   // handler writes 1 << cause: line dropped
localparam bit [31:0] L_TOHOST     = 32'h8001_7FF0;   // 1 = program finished
localparam bit [31:0] L_DERR_LO    = 32'hE000_0000;   // data ERROR window (config with errors)
localparam bit [31:0] L_DERR_HI    = 32'hE000_0FFF;
localparam bit [31:0] L_TRAMP_ROM  = 32'h0000_1000;   // reset vector "boot ROM": trampoline
localparam bit [31:0] L_TRAMP_OTH  = 32'h0000_2000;   // reset vector "other": trampoline
localparam bit [31:0] L_LOWPAD     = 32'h0000_0100;   // JALR with rs1 = x0 lands here, returns via x5

localparam int unsigned SW_PAIRS = 1, SW_CMP = 2, SW_ALU = 4, SW_X0 = 8, SW_CSR = 16, SW_RO = 32,
                        SW_HAZ = 64, SW_NOWR = 128, SW_SHADOW = 256, SW_MRET = 512, SW_IRQ = 1024,
                        SW_FAULTS = 2048;

class core_cfg extends uvm_object;
  `uvm_object_utils(core_cfg)
  string       name_tag = "core";
  // ---------------- program ----------------
  int unsigned n_instr     = 1200;     // live (executed) instructions of the main code
  // snippet weights
  int unsigned w_alu = 14, w_shift = 5, w_upper = 3, w_load = 8, w_store = 7, w_branch = 8, w_loop = 3,
               w_jal = 4, w_jalr = 3, w_csr = 6, w_csr_prot = 2, w_exc = 5, w_fence = 2, w_smc = 1,
               w_wfi = 1, w_mret = 1, w_hazard = 12, w_cntr = 2, w_irq_win = 0, w_irq_on = 0,
               w_fault = 0, w_far = 1;
  bit          irq_en      = 1'b0;     // program enables mie and opens interrupt windows
  bit          nesting     = 1'b0;     // handler opens a nested-interrupt window
  bit          err_windows = 1'b0;     // AHB ERROR windows exist (access-fault snippets)
  int unsigned vectored_pct = 50;      // initial mtvec mode
  // deterministic sweeps at the start of the main code (each closes a big cross in one run)
  int unsigned sweeps      = SW_PAIRS | SW_CMP;
  // ---------------- bus (slave) ----------------
  int unsigned wait_min = 0, wait_max = 0, long_pct = 0;
  // ---------------- asynchronous events ----------------
  bit          irq_random  = 1'b0;     // random interrupt requests
  int unsigned irq_gap_min = 60, irq_gap_max = 700, glitch_pct = 10;
  bit          irq_triggers = 1'b0;    // PC-triggered requests from the program
  bit          ext_stall   = 1'b0;     // debugger freezes (ExternalStall)
  int unsigned stall_gap_min = 40, stall_gap_max = 500;
  int unsigned n_resets    = 0;        // resets during the run
  int unsigned core_only_pct = 50;     // % of those that reset the core only (bus keeps going)
  // ---------------- checks / limits ----------------
  bit          check_instret = 1'b1;
  int unsigned max_cycles  = 600000;
  bit [31:0]   reset_vector = L_ENTRY; // ResetVector at the first reset

  function new(string name = "core_cfg");
    super.new(name);
  endfunction
endclass
