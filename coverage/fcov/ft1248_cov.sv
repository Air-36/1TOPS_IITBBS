// =============================================================================
// ft1248_cov - debugger link FT1248 (socdebug_ft1248_control; debugger checklist,
// added 2026-12-14). Bound into socdebug_ft1248_control: suite 06 (tb_debugger: parts 3-5
// carry traffic, part 6 drives the corners) and every full-SoC bench with the debugger.
// Check: a read transfer (device to debugger) starts only when the stream buffer towards
// the ADP is empty (no byte can be overwritten).
// =============================================================================
`ifndef FT1248_COV_SV
`define FT1248_COV_SV
module ft1248_cov (
  input logic       clk, resetn,
  input logic [4:0] ft_state,
  input logic       ft_clken, ft_rxreq, ft_txreq, ssn_start, ft_miso_i, ft_nak,
  input logic [8:0] ft_reg,
  input logic       txd_tvalid, txd_tready,
  input logic [7:0] ft_clkdiv
);
  timeunit 1ns; timeprecision 1ps;

  // state encoding of socdebug_ft1248_control
  localparam logic [4:0] S_0_IDLE = 5'b00000, S_1_IDLE = 5'b00001, S_ZCMD_CLKLO = 5'b10100,
                         S_CMD_CLKHI = 5'b10111, S_CMD_CLKLO = 5'b10110, S_ZBT_CLKHI = 5'b10001,
                         S_ZBT_CLKLO = 5'b10000, S_WD_CLKHI = 5'b11111, S_WD_CLKLO = 5'b11110,
                         S_ZWD_CLKLO = 5'b11100, S_RD_CLKHI = 5'b11001, S_RD_CLKLO = 5'b11000;

  // every state transition of the serial engine (1-bit bus)
  covergroup cg_tr with function sample(logic [4:0] from, logic [4:0] to);
    option.per_instance = 1;
    option.name = "ft1248_transitions";
    cp_tr: coverpoint {from, to} {
      bins idle0_cmd   = {{S_0_IDLE,    S_ZCMD_CLKLO}};
      bins idle0_idle1 = {{S_0_IDLE,    S_1_IDLE}};
      bins idle1_idle0 = {{S_1_IDLE,    S_0_IDLE}};
      bins zcmd_cmdhi  = {{S_ZCMD_CLKLO, S_CMD_CLKHI}};
      bins cmdhi_cmdlo = {{S_CMD_CLKHI, S_CMD_CLKLO}};
      bins cmdlo_cmdhi = {{S_CMD_CLKLO, S_CMD_CLKHI}};
      bins cmdlo_zbt   = {{S_CMD_CLKLO, S_ZBT_CLKHI}};
      bins zbthi_zbtlo = {{S_ZBT_CLKHI, S_ZBT_CLKLO}};
      bins zbt_write   = {{S_ZBT_CLKLO, S_WD_CLKHI}};
      bins zbt_read    = {{S_ZBT_CLKLO, S_RD_CLKHI}};
      bins wdhi_wdlo   = {{S_WD_CLKHI,  S_WD_CLKLO}};
      bins wdhi_end    = {{S_WD_CLKHI,  S_ZWD_CLKLO}};
      bins wdlo_wdhi   = {{S_WD_CLKLO,  S_WD_CLKHI}};
      bins zwd_idle    = {{S_ZWD_CLKLO, S_0_IDLE}};
      bins rdhi_rdlo   = {{S_RD_CLKHI,  S_RD_CLKLO}};
      bins rdlo_rdhi   = {{S_RD_CLKLO,  S_RD_CLKHI}};
      bins rdlo_idle   = {{S_RD_CLKLO,  S_0_IDLE}};
    }
  endgroup

  // transfers: read (device -> debugger), write, both requested at once (read wins);
  // the serial clock divider of each transfer
  typedef enum int {FD_0_1, FD_2_3, FD_4_15, FD_16_UP} fdiv_e;
  covergroup cg_xfer with function sample(bit rd, bit both, fdiv_e d);
    option.per_instance = 1;
    option.name = "ft1248_transfers";
    cp_kind: coverpoint rd { bins write = {0}; bins read = {1}; }
    cp_both: coverpoint both { bins read_wins = {1}; }
    // dividers 0 and 1 are not goals: the FT232H model of suite 06 detects SCLK edges through a
    // 2-flop synchroniser and cannot follow a 2-cycle SCLK (the real device needs SCLK < 1 MHz)
    cp_div:  coverpoint d { ignore_bins too_fast = {FD_0_1}; }
    x_kind_div: cross cp_kind, cp_div;
  endgroup

  // the device refuses a transfer (NAK: MISO high in the first data phase), write and read;
  // a received byte waiting for the ADP (stream back-pressure)
  covergroup cg_end with function sample(bit nak_wr, bit nak_rd, bit bp);
    option.per_instance = 1;
    option.name = "ft1248_nak_backpressure";
    cp_nak_wr: coverpoint nak_wr { bins hit = {1}; }
    cp_nak_rd: coverpoint nak_rd { bins hit = {1}; }
    cp_bp:     coverpoint bp     { bins hit = {1}; }
  endgroup

  cg_tr   u_cg_tr   = new();
  cg_xfer u_cg_xfer = new();
  cg_end  u_cg_end  = new();

  function automatic fdiv_e fdiv(logic [7:0] d);
    if (d < 8'd2)  return FD_0_1;
    if (d < 8'd4)  return FD_2_3;
    if (d < 8'd16) return FD_4_15;
    return FD_16_UP;
  endfunction

  logic [4:0] st_d;
  logic       bp_d;

  always @(posedge clk) begin
    if (resetn) begin
      bit nwr, nrd, bp;
      if (ft_state != st_d) u_cg_tr.sample(st_d, ft_state);
      if (ft_clken && ft_state == S_0_IDLE && ssn_start && (ft_rxreq || ft_txreq)) begin
        if (ft_rxreq && txd_tvalid)
          $error("[FCOV CHECK] ft1248: read transfer started with a byte still waiting for the ADP");
        u_cg_xfer.sample(ft_rxreq, ft_rxreq && ft_txreq, fdiv(ft_clkdiv));
      end
      nwr = ft_clken && ft_state == S_WD_CLKHI && ft_miso_i && ft_reg[8];
      nrd = ft_clken && ft_state == S_RD_CLKHI && ft_miso_i && (&ft_reg[7:0]);
      bp  = txd_tvalid && !txd_tready && !bp_d;
      if (nwr || nrd || bp) u_cg_end.sample(nwr, nrd, bp);
    end
  end

  always_ff @(posedge clk or negedge resetn) begin
    if (!resetn) begin st_d <= S_0_IDLE; bp_d <= 1'b0; end
    else begin
      st_d <= ft_state;
      bp_d <= txd_tvalid && !txd_tready;
    end
  end
endmodule

module cov_bind_ft1248;
  timeunit 1ns; timeprecision 1ps;
  bind socdebug_ft1248_control ft1248_cov u_ft1248_cov (
    .clk(clk), .resetn(resetn), .ft_state(ft_state), .ft_clken(ft_clken), .ft_rxreq(ft_rxreq),
    .ft_txreq(ft_txreq), .ssn_start(ssn_start), .ft_miso_i(ft_miso_i), .ft_nak(ft_nak),
    .ft_reg(ft_reg), .txd_tvalid(txd_tvalid), .txd_tready(txd_tready), .ft_clkdiv(ft_clkdiv)
  );
endmodule
`endif
