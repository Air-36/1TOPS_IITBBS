// =============================================================================
// plic_cov - PLIC (checklist 6.3, 6.5 "masking and priority checked")
// Bound into plic_apb. Sources: 1 UART, 2 GPIO, 3 SPI, 4 rconvcotm accelerator (input SDCIntr,
// driven by the uncore ACCELINTR port since 2026-12-12).
// Check: claim_id equals a reference arbiter (highest priority above the threshold among
// the enabled pending sources, ties to the lowest ID).
// =============================================================================
`ifndef PLIC_COV_SV
`define PLIC_COV_SV
module plic_cov (
  input logic        PCLK, PRESETn,
  input logic [ 4:0] pending, enables,
  input logic [ 2:0] priority_src1, priority_src2, priority_src3, priority_src4, threshold,
  input logic [ 2:0] claim_id,
  input logic        MExtInt,
  input logic        PSEL, PENABLE, PWRITE,
  input logic [23:0] PADDR,
  input logic [ 2:0] wdata
);
  timeunit 1ns; timeprecision 1ps;

  covergroup cg_arb with function sample(logic [2:0] winner, int unsigned n_cand, bit tie,
                                         bit masked_thr, bit masked_en, bit prio0);
    option.per_instance = 1;
    option.name = "plic_arbitration";
    cp_win: coverpoint winner { bins uart = {1}; bins gpio = {2}; bins spi = {3}; bins accel = {4}; }
    cp_multi: coverpoint n_cand { bins one = {1}; bins two = {2}; bins three = {3}; bins four = {4}; }
    x_win_multi: cross cp_win, cp_multi;                  // each source winning against others
    cp_tie: coverpoint tie { bins hit = {1}; }            // equal priorities: lowest ID wins
    cp_masked_thr: coverpoint masked_thr { bins hit = {1}; }   // pending+enabled, prio <= threshold
    cp_masked_en:  coverpoint masked_en  { bins hit = {1}; }   // pending, not enabled
    cp_prio0:      coverpoint prio0      { bins hit = {1}; }   // priority 0 never interrupts
  endgroup

  covergroup cg_cfg with function sample(int unsigned src, logic [2:0] prio, logic [2:0] thr, bit is_thr);
    option.per_instance = 1;
    option.name = "plic_config";
    cp_src: coverpoint src iff (!is_thr) { bins s[] = {1, 2, 3, 4}; }
    cp_prio: coverpoint prio iff (!is_thr) { bins zero = {0}; bins mid = {[1:6]}; bins max = {7}; }
    x_src_prio: cross cp_src, cp_prio;
    cp_thr: coverpoint thr iff (is_thr) { bins zero = {0}; bins mid = {[1:6]}; bins max = {7}; }
  endgroup

  covergroup cg_claim with function sample(logic [2:0] id);
    option.per_instance = 1;
    option.name = "plic_claim_read";
    cp_id: coverpoint id { bins none = {0}; bins s[] = {1, 2, 3, 4}; }
  endgroup

  cg_arb   u_cg_arb   = new();
  cg_cfg   u_cg_cfg   = new();
  cg_claim u_cg_claim = new();

  logic [2:0] ref_id, ref_prio;
  logic [4:0] act_d;
  always_comb begin
    logic [2:0] p [1:4];
    p[1] = priority_src1; p[2] = priority_src2; p[3] = priority_src3; p[4] = priority_src4;
    ref_id = 3'd0; ref_prio = threshold;
    for (int s = 1; s <= 4; s++)
      if (pending[s] && enables[s] && p[s] > ref_prio) begin
        ref_id = s[2:0]; ref_prio = p[s];
      end
  end

  always @(posedge PCLK) begin
    if (PRESETn) begin
      logic [2:0] p [1:4];
      logic [4:0] cand;
      int unsigned n;
      bit tie, mthr, men, p0;
      p[1] = priority_src1; p[2] = priority_src2; p[3] = priority_src3; p[4] = priority_src4;
      if (claim_id != ref_id)
        $error("[FCOV CHECK] plic: claim ID %0d, reference arbiter %0d (pending %b enables %b threshold %0d)",
               claim_id, ref_id, pending, enables, threshold);
      cand = '0; n = 0; tie = 0; mthr = 0; men = 0; p0 = 0;
      for (int s = 1; s <= 4; s++) begin
        if (pending[s] && enables[s] && p[s] > threshold) begin cand[s] = 1'b1; n++; end
        if (pending[s] && enables[s] && p[s] <= threshold && p[s] != 0) mthr = 1;
        if (pending[s] && !enables[s]) men = 1;
        if (pending[s] && enables[s] && p[s] == 0) p0 = 1;
      end
      for (int a = 1; a <= 4; a++)
        for (int b = a + 1; b <= 4; b++)
          if (cand[a] && cand[b] && p[a] == p[b]) tie = 1;
      if (cand != act_d && (n != 0 || mthr || men || p0))
        u_cg_arb.sample(ref_id, n, tie, mthr, men, p0);
      if (PSEL && PENABLE && PWRITE) begin
        case (PADDR)
          24'h000004: u_cg_cfg.sample(1, wdata, 3'd0, 1'b0);     // value being written
          24'h000008: u_cg_cfg.sample(2, wdata, 3'd0, 1'b0);
          24'h00000C: u_cg_cfg.sample(3, wdata, 3'd0, 1'b0);
          24'h000010: u_cg_cfg.sample(4, wdata, 3'd0, 1'b0);
          24'h200000: u_cg_cfg.sample(0, 3'd0, wdata, 1'b1);
          default: ;
        endcase
      end
      if (PSEL && PENABLE && !PWRITE && PADDR == 24'h200004)
        u_cg_claim.sample(claim_id);
    end
  end

  // candidate set of the previous cycle (an arbitration sample is taken when it changes)
  always_ff @(posedge PCLK or negedge PRESETn)
    if (!PRESETn) act_d <= '0;
    else begin
      logic [4:0] c;
      c = '0;
      if (pending[1] && enables[1] && priority_src1 > threshold) c[1] = 1'b1;
      if (pending[2] && enables[2] && priority_src2 > threshold) c[2] = 1'b1;
      if (pending[3] && enables[3] && priority_src3 > threshold) c[3] = 1'b1;
      if (pending[4] && enables[4] && priority_src4 > threshold) c[4] = 1'b1;
      act_d <= c;
    end
endmodule

module cov_bind_plic;
  timeunit 1ns; timeprecision 1ps;
  bind plic_apb plic_cov u_plic_cov (
    .PCLK(PCLK), .PRESETn(PRESETn), .pending(pending), .enables(enables),
    .priority_src1(priority_src1), .priority_src2(priority_src2), .priority_src3(priority_src3),
    .priority_src4(priority_src4), .threshold(threshold), .claim_id(claim_id), .MExtInt(MExtInt),
    .PSEL(PSEL), .PENABLE(PENABLE), .PWRITE(PWRITE), .PADDR(PADDR[23:0]), .wdata(PWDATA[2:0])
  );
endmodule
`endif
