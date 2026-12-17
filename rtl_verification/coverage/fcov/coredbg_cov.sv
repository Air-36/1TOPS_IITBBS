// =============================================================================
// coredbg_cov - core debug register block (core_debug_ahb, 0x0B00_0000)
// Fault flags (GPI8[7:4]): 0 illegal (2), 1 access fault (5/7), 2 ebreak (3), 3 cause 0.
// Causes 1, 4, 6 and 11 latch but raise no flag (finding F-8): the latch by cause class is
// a goal, so the gap stays visible in the report.
// =============================================================================
`ifndef COREDBG_COV_SV
`define COREDBG_COV_SV
module coredbg_cov (
  input logic        HCLK, HRESETn,
  input logic        read_en_d, write_en_d,
  input logic [11:0] addr_d,
  input logic [31:0] HWDATA,
  input logic        halt_on_trap_en, halt_on_ebreak_en, trap_latched, auto_halt,
  input logic [31:0] trap_cause_latched,
  input logic [ 4:0] trace_count,
  input logic        core_reset_i, dbg_sel_i
);
  timeunit 1ns; timeprecision 1ps;

  typedef enum int {DR_GPR, DR_TRACE, DR_PIPE, DR_CSR, DR_CNT, DR_CTRL, DR_LATCH, DR_CLKDIV, DR_STATUS,
                    DR_TRACECTL, DR_HOLE} dreg_e;
  function automatic dreg_e dreg(logic [11:0] a);
    if (a[11:7] == 5'b00000)        return DR_GPR;
    if (a[11:6] == 6'b000100)       return DR_TRACE;
    if (a >= 12'h080 && a <= 12'h09C) return DR_PIPE;
    if (a >= 12'h0A0 && a <= 12'h0BC) return DR_CSR;
    if (a >= 12'h0C0 && a <= 12'h0CC) return DR_CNT;
    if (a == 12'h0D0)               return DR_CTRL;
    if (a >= 12'h0D4 && a <= 12'h0DC) return DR_LATCH;
    if (a == 12'h0E0 || a == 12'h0E4) return DR_CLKDIV;
    if (a == 12'h0E8)               return DR_STATUS;
    if (a == 12'h140)               return DR_TRACECTL;
    return DR_HOLE;
  endfunction

  covergroup cg_reg with function sample(dreg_e r, bit wr);
    option.per_instance = 1;
    option.name = "coredbg_registers";
    cp_r: coverpoint r;
    cp_wr: coverpoint wr { bins read = {0}; bins write = {1}; }
    x_r_wr: cross cp_r, cp_wr {
      // only CTRL (0x0D0) and the two clock dividers are writable
      ignore_bins ro = !binsof(cp_r) intersect {DR_CTRL, DR_CLKDIV} && binsof(cp_wr.write);
    }
  endgroup

  typedef enum int {LC_ILLEGAL, LC_ACCESS, LC_EBREAK, LC_MISALIGN_TGT, LC_IFAULT, LC_LDST_MISALIGN,
                    LC_ECALL, LC_OTHER} lcause_e;
  function automatic lcause_e lcause(logic [31:0] c);
    case (c[4:0])
      5'd2: return LC_ILLEGAL;  5'd5, 5'd7: return LC_ACCESS; 5'd3: return LC_EBREAK;
      5'd0: return LC_MISALIGN_TGT; 5'd1: return LC_IFAULT; 5'd4, 5'd6: return LC_LDST_MISALIGN;
      5'd11: return LC_ECALL; default: return LC_OTHER;
    endcase
  endfunction

  covergroup cg_latch with function sample(lcause_e c, bit halt_trap, bit halt_ebreak, bit halted);
    option.per_instance = 1;
    option.name = "coredbg_trap_latch";
    cp_c: coverpoint c { ignore_bins other = {LC_OTHER}; }
    cp_mode: coverpoint {halt_trap, halt_ebreak} { bins none = {2'b00}; bins ebreak_only = {2'b01};
                                                   bins any_trap = {2'b10}; bins both = {2'b11}; }
    cp_autohalt: coverpoint halted { bins hit = {1}; }
    x_c_mode: cross cp_c, cp_mode { ignore_bins rest = !binsof(cp_c) intersect {LC_EBREAK, LC_ILLEGAL}; }
  endgroup

  covergroup cg_misc with function sample(bit wrap, bit clr_by_write, bit clr_by_reset, bit link);
    option.per_instance = 1;
    option.name = "coredbg_misc";
    cp_wrap: coverpoint wrap { bins hit = {1}; }                 // trace buffer full (16 entries)
    cp_clr_w: coverpoint clr_by_write { bins hit = {1}; }         // latch cleared by CTRL[2]
    cp_clr_r: coverpoint clr_by_reset { bins hit = {1}; }         // latch cleared by a core reset
    cp_link: coverpoint link { bins uart = {0}; bins ft1248 = {1}; }
  endgroup

  cg_reg   u_cg_reg   = new();
  cg_latch u_cg_latch = new();
  cg_misc  u_cg_misc  = new();
  logic    lat_d, full_d;

  always @(posedge HCLK) begin
    if (HRESETn) begin
      if (read_en_d || write_en_d) begin
        u_cg_reg.sample(dreg(addr_d), write_en_d);
        u_cg_misc.sample(1'b0, 1'b0, 1'b0, dbg_sel_i);
      end
      if (trap_latched && !lat_d)
        u_cg_latch.sample(lcause(trap_cause_latched), halt_on_trap_en, halt_on_ebreak_en, auto_halt);
      if (!trap_latched && lat_d)
        u_cg_misc.sample(1'b0, !core_reset_i, core_reset_i, dbg_sel_i);
      if (trace_count == 5'd16 && !full_d)
        u_cg_misc.sample(1'b1, 1'b0, 1'b0, dbg_sel_i);
    end
  end
  always_ff @(posedge HCLK or negedge HRESETn)
    if (!HRESETn) begin lat_d <= 1'b0; full_d <= 1'b0; end
    else begin lat_d <= trap_latched; full_d <= (trace_count == 5'd16); end
endmodule

module cov_bind_coredbg;
  timeunit 1ns; timeprecision 1ps;
  bind core_debug_ahb coredbg_cov u_coredbg_cov (
    .HCLK(HCLK), .HRESETn(HRESETn), .read_en_d(read_en_d), .write_en_d(write_en_d), .addr_d(addr_d),
    .HWDATA(HWDATA), .halt_on_trap_en(halt_on_trap_en), .halt_on_ebreak_en(halt_on_ebreak_en),
    .trap_latched(trap_latched), .auto_halt(auto_halt_active), .trap_cause_latched(trap_cause_latched),
    .trace_count(trace_count), .core_reset_i(core_reset_i), .dbg_sel_i(dbg_sel_i)
  );
endmodule
`endif
