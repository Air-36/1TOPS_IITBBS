// =============================================================================
// ahb_mux_cov - core / debugger AHB arbitration (ahb_mux; M0 = core, M1 = debugger)
// sel: 0 none, 1 M0, 2 M1, 3 held M0, 4 held M1.
// =============================================================================
`ifndef AHB_MUX_COV_SV
`define AHB_MUX_COV_SV
module ahb_mux_cov (
  input logic       HCLK, HRESETn,
  input logic       m0_req, m1_req,
  input logic [2:0] sel,
  input logic       cap0, cap1, lock, S_HREADY, S_HRESP,
  input logic       dp_vld, dp_own, m0_wait, m1_wait
);
  timeunit 1ns; timeprecision 1ps;

  covergroup cg_arb with function sample(bit both, logic [2:0] s, bit c0, bit c1, bit locked,
                                         bit err_m0, bit err_m1, bit w0, bit w1);
    option.per_instance = 1;
    option.name = "debug_bus_mux";
    cp_both: coverpoint both { bins contention = {1}; }
    cp_sel: coverpoint s iff (both) { bins m1_wins = {3'd2}; bins held_m0 = {3'd3}; bins held_m1 = {3'd4};
                                      ignore_bins o = {3'd0, 3'd1, 3'd5, 3'd6, 3'd7}; }
    cp_cap0: coverpoint c0 { bins hit = {1}; }          // core request parked behind the debugger
    cp_cap1: coverpoint c1 { bins hit = {1}; }          // debugger request parked behind the core
    cp_held0: coverpoint s { bins h0 = {3'd3}; bins h1 = {3'd4}; ignore_bins o = {[0:2], [5:7]}; }
    cp_lock: coverpoint locked { bins hit = {1}; }      // selection frozen during a wait state
    cp_err0: coverpoint err_m0 { bins hit = {1}; }      // ERROR routed to the core
    cp_err1: coverpoint err_m1 { bins hit = {1}; }      // ERROR routed to the debugger
    cp_w0: coverpoint w0 { bins hit = {1}; }            // core waits for its parked transfer
    cp_w1: coverpoint w1 { bins hit = {1}; }
  endgroup
  cg_arb u_cg_arb = new();

  always @(posedge HCLK) begin
    if (HRESETn) begin
      bit both, e0, e1;
      both = m0_req && m1_req;
      e0   = dp_vld && !dp_own && S_HRESP && S_HREADY;
      e1   = dp_vld &&  dp_own && S_HRESP && S_HREADY;
      if (both || cap0 || cap1 || lock || e0 || e1 || m0_wait || m1_wait || sel == 3'd3 || sel == 3'd4)
        u_cg_arb.sample(both, sel, cap0, cap1, lock, e0, e1, m0_wait, m1_wait);
    end
  end
endmodule

module cov_bind_ahb_mux;
  timeunit 1ns; timeprecision 1ps;
  bind ahb_mux ahb_mux_cov u_ahb_mux_cov (
    .HCLK(HCLK), .HRESETn(HRESETn), .m0_req(m0_req), .m1_req(m1_req), .sel(sel),
    .cap0(cap0), .cap1(cap1), .lock(lock), .S_HREADY(S_HREADY), .S_HRESP(S_HRESP),
    .dp_vld(dp_vld), .dp_own(dp_own), .m0_wait(m0_wait), .m1_wait(m1_wait)
  );
endmodule
`endif
