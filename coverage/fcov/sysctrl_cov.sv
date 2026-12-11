// =============================================================================
// sysctrl_cov - SYSCTRL reset controller, RESET_VEC, remap (R12; checklist 6.3, 6.11, 6.14)
// Bound into sysctrl_apb. Check: a soft core reset holds the core in reset for 15-17
// cycles (16-cycle pulse, R12).
// =============================================================================
`ifndef SYSCTRL_COV_SV
`define SYSCTRL_COV_SV
module sysctrl_cov (
  input logic        PCLK, sys_rst_n,
  input logic        apb_wr, PSEL, PENABLE, PWRITE,
  input logic [ 7:0] PADDR,
  input logic [31:0] PWDATA,
  input logic [ 3:0] PSTRB,
  input logic        soft_core_trigger, dbg_core_reset_i,
  input logic        core_rst_n_o, periph_rst_n_o, core_boot_dbg_o, remap_en_o,
  input logic        por_occurred, dbg_reset_occurred
);
  timeunit 1ns; timeprecision 1ps;

  typedef enum int {SR_CTRL, SR_VEC, SR_REMAP, SR_ID, SR_HOLE} sreg_e;
  function automatic sreg_e sreg(logic [7:0] a);
    case (a)
      8'h00: return SR_CTRL; 8'h04: return SR_VEC; 8'h0C: return SR_REMAP; 8'h18: return SR_ID;
      default: return SR_HOLE;
    endcase
  endfunction

  covergroup cg_acc with function sample(sreg_e r, bit wr, bit partial);
    option.per_instance = 1;
    option.name = "sysctrl_access";
    cp_r: coverpoint r;
    cp_wr: coverpoint wr { bins read = {0}; bins write = {1}; }
    x_r_wr: cross cp_r, cp_wr;                                  // incl. the 0xDEADBEEF holes
    cp_vec_partial: coverpoint partial iff (wr && r == SR_VEC) { bins byte_strobed = {1}; }
  endgroup

  covergroup cg_ctl with function sample(bit soft_rst, bit prst_on, bit prst_off, bit remap_on, bit remap_off,
                                         bit w1c_por, bit w1c_dbg, bit dbg_rst, bit dbgboot_clr);
    option.per_instance = 1;
    option.name = "sysctrl_controls";
    cp_soft:      coverpoint soft_rst  { bins hit = {1}; }      // soft core reset pulse
    cp_prst_on:   coverpoint prst_on   { bins hit = {1}; }      // peripherals held in reset
    cp_prst_off:  coverpoint prst_off  { bins hit = {1}; }      // ... and released
    cp_remap_on:  coverpoint remap_on  { bins hit = {1}; }
    cp_remap_off: coverpoint remap_off { bins hit = {1}; }
    cp_w1c_por:   coverpoint w1c_por   { bins hit = {1}; }      // POR flag cleared
    cp_w1c_dbg:   coverpoint w1c_dbg   { bins hit = {1}; }      // debugger-reset flag cleared
    cp_dbg_rst:   coverpoint dbg_rst   { bins hit = {1}; }      // debugger core reset
    cp_dbgboot_clr: coverpoint dbgboot_clr { bins hit = {1}; }  // soft reset after a debugger reset
  endgroup

  cg_acc u_cg_acc;
  cg_ctl u_cg_ctl;

  initial begin
    u_cg_acc = new();
    u_cg_ctl = new();
  end

  logic        crst_d, prst_d, remap_d, por_d, dflag_d, dbg_d, boot_d, soft_pending;
  int unsigned low_cnt;

  always @(posedge PCLK) begin
    if (sys_rst_n) begin
      if (PSEL && PENABLE)
        u_cg_acc.sample(sreg(PADDR), PWRITE, PSTRB != 4'hF);
      if (soft_core_trigger || periph_rst_n_o != prst_d || remap_en_o != remap_d ||
          (!por_occurred && por_d) || (!dbg_reset_occurred && dflag_d) || (dbg_core_reset_i && !dbg_d) ||
          (!core_boot_dbg_o && boot_d))
        u_cg_ctl.sample(soft_core_trigger, !periph_rst_n_o && prst_d, periph_rst_n_o && !prst_d,
                        remap_en_o && !remap_d, !remap_en_o && remap_d,
                        !por_occurred && por_d, !dbg_reset_occurred && dflag_d,
                        dbg_core_reset_i && !dbg_d, !core_boot_dbg_o && boot_d);
      // soft core reset length (no debugger reset in between)
      if (core_rst_n_o && !crst_d && soft_pending && (low_cnt < 15 || low_cnt > 17))
        $error("[FCOV CHECK] sysctrl: soft core reset held the core for %0d cycles (expected 16)", low_cnt);
    end
  end

  always_ff @(posedge PCLK or negedge sys_rst_n) begin
    if (!sys_rst_n) begin
      crst_d <= 1'b0; prst_d <= 1'b0; remap_d <= 1'b0; por_d <= 1'b1; dflag_d <= 1'b0; dbg_d <= 1'b0;
      boot_d <= 1'b0; soft_pending <= 1'b0; low_cnt <= 0;
    end else begin
      crst_d  <= core_rst_n_o;
      prst_d  <= periph_rst_n_o;
      remap_d <= remap_en_o;
      por_d   <= por_occurred;
      dflag_d <= dbg_reset_occurred;
      dbg_d   <= dbg_core_reset_i;
      boot_d  <= core_boot_dbg_o;
      if (soft_core_trigger)                    soft_pending <= 1'b1;
      else if (dbg_core_reset_i)                soft_pending <= 1'b0;
      else if (core_rst_n_o && !crst_d)         soft_pending <= 1'b0;
      // core-reset low time, counted from the last trigger (a re-trigger extends the pulse)
      if (core_rst_n_o || soft_core_trigger) low_cnt <= 0;
      else                                   low_cnt <= low_cnt + 1;
    end
  end
endmodule

module cov_bind_sysctrl;
  timeunit 1ns; timeprecision 1ps;
  bind sysctrl_apb sysctrl_cov u_sysctrl_cov (
    .PCLK(PCLK), .sys_rst_n(sys_rst_n_q), .apb_wr(apb_wr), .PSEL(PSEL), .PENABLE(PENABLE),
    .PWRITE(PWRITE), .PADDR(PADDR), .PWDATA(PWDATA), .PSTRB(PSTRB),
    .soft_core_trigger(soft_core_trigger), .dbg_core_reset_i(dbg_core_reset_i),
    .core_rst_n_o(core_rst_n_o), .periph_rst_n_o(periph_rst_n_o), .core_boot_dbg_o(core_boot_dbg_o),
    .remap_en_o(remap_en_o), .por_occurred(por_occurred), .dbg_reset_occurred(dbg_reset_occurred)
  );
endmodule
`endif
