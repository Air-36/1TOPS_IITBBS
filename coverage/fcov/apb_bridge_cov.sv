// =============================================================================
// apb_bridge_cov - AHB-Lite to APB bridge (checklist 6.6)
// Bound into ahbapbbridge. PSEL order in the SoC: 0 CLINT, 1 PLIC, 2 UART, 3 SPI, 4 GPIO,
// 5 SYSCTRL. A byte / halfword write to PLIC, SPI or GPIO is reported (finding F-5: those
// slaves have no PSTRB and write the whole word).
// =============================================================================
`ifndef APB_BRIDGE_COV_SV
`define APB_BRIDGE_COV_SV
module apb_bridge_cov #(parameter int PERIPHS = 6) (
  input logic               HCLK, HRESETn,
  input logic [PERIPHS-1:0] PSEL,
  input logic               PENABLE, PWRITE,
  input logic [ 3:0]        PSTRB,
  input logic [ 1:0]        HTRANS,
  input logic               HREADY,
  input logic [PERIPHS-1:0] HSEL
);
  timeunit 1ns; timeprecision 1ps;

  covergroup cg_xfer with function sample(int unsigned idx, bit wr, bit sub, bit next_pending);
    option.per_instance = 1;
    option.name = "apb_transfers";
    cp_p: coverpoint idx { bins p[] = {[0:5]}; }
    cp_wr: coverpoint wr { bins read = {0}; bins write = {1}; }
    x_p_wr: cross cp_p, cp_wr;
    // byte / halfword writes reach the slaves that honour PSTRB (CLINT, UART byte lane, SYSCTRL)
    cp_sub: coverpoint idx iff (wr && sub) { bins clint = {0}; bins uart = {2}; bins sysctrl = {5};
                                            ignore_bins f5 = {1, 3, 4}; }
    // a new AHB transfer is presented while the APB access is still running
    cp_next: coverpoint next_pending { bins hit = {1}; }
  endgroup

  cg_xfer u_cg_xfer = new();
  bit     f5_seen;

  always @(posedge HCLK) begin
    if (HRESETn && PENABLE && |PSEL) begin
      int unsigned idx;
      idx = 0;
      for (int i = 0; i < PERIPHS; i++) if (PSEL[i]) idx = i;
      if (PSEL & (PSEL - 1))
        $error("[FCOV CHECK] apb: more than one PSEL active (%b)", PSEL);
      u_cg_xfer.sample(idx, PWRITE, PWRITE && PSTRB != 4'hF, HTRANS[1] && |HSEL);
      if (PWRITE && PSTRB != 4'hF && idx inside {1, 3, 4} && !f5_seen) begin
        f5_seen = 1'b1;
`ifdef FCOV_FINDINGS_FATAL
        $error("[FCOV FINDING F-5] apb: PSTRB %b write to slave %0d, which ignores PSTRB", PSTRB, idx);
`else
        $warning("[FCOV FINDING F-5] apb: PSTRB %b write to slave %0d, which ignores PSTRB (reported once; see coverage_impl.md)", PSTRB, idx);
`endif
      end
    end
  end
endmodule

module cov_bind_apb_bridge;
  timeunit 1ns; timeprecision 1ps;
  bind ahbapbbridge apb_bridge_cov #(.PERIPHS(PERIPHS)) u_apb_bridge_cov (
    .HCLK(HCLK), .HRESETn(HRESETn), .PSEL(PSEL), .PENABLE(PENABLE), .PWRITE(PWRITE), .PSTRB(PSTRB),
    .HTRANS(HTRANS), .HREADY(HREADY), .HSEL(HSEL)
  );
endmodule
`endif
