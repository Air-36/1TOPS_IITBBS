// =============================================================================
// hazard unit bench (source/components/hazard.v)
//
// Reference: the pipeline-control policy of the 5-stage core as documented in hazard.v and
// datapath.v, written as rules (not as the RTL's equations):
//   forwarding   a source register (not x0) written by the instruction in M is taken
//                from M (newest), else from W; never from a stage that does not write
//   use stall    the instruction in E is a load (ResultSrc 1) or a CSR read (4), writes a
//                register other than x0, and the instruction in D reads it: hold F and D one
//                cycle and send a bubble into E
//   redirect     a taken branch / jump / FENCE.I in E (PCSrcE), a trap or an mret in M:
//                flush D and E (and M for trap / mret); a redirect cancels a use stall of
//                F / D (the dependent instruction is on the wrong path)
//   freeze       an LSU wait (LSUStallM) or a debugger halt (ExternalStall) holds every
//                stage and blocks every flush
//   fetch wait   IFUStallF holds F only (a redirect overrides it)
//   StallIFU     the fetch unit's stall: freeze or use stall
// Also checked as invariants: no forwarding of x0 or from a non-writing stage, stall
// cascade W => M => E => D => F, a stage is never stalled and flushed in the same cycle.
// =============================================================================
`timescale 1ns/1ps
interface hazard_if (input logic clk);
  logic [4:0] Rs1D, Rs2D, Rs1E, Rs2E, RdE, RdM, RdW;
  logic       RegWriteM, RegWriteW;
  logic [2:0] ResultSrcE;
  logic       PCSrcE, TrapM, mretM, LSUStallM, IFUStallF, ExternalStall;
  logic [1:0] ForwardAE, ForwardBE;
  logic       StallF, StallD, StallIFU, StallE, StallM, StallW, FlushD, FlushE, FlushM;
  clocking dcb @(posedge clk);
    default output #1;
    output Rs1D, Rs2D, Rs1E, Rs2E, RdE, RdM, RdW, RegWriteM, RegWriteW, ResultSrcE,
           PCSrcE, TrapM, mretM, LSUStallM, IFUStallF, ExternalStall;
  endclocking
  clocking mcb @(posedge clk);
    default input #1step;
    input Rs1D, Rs2D, Rs1E, Rs2E, RdE, RdM, RdW, RegWriteM, RegWriteW, ResultSrcE,
          PCSrcE, TrapM, mretM, LSUStallM, IFUStallF, ExternalStall,
          ForwardAE, ForwardBE, StallF, StallD, StallIFU, StallE, StallM, StallW, FlushD, FlushE, FlushM;
  endclocking
endinterface

package hazard_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import unit_base_pkg::*;

  class hazard_item extends unit_item #(virtual hazard_if);
    rand bit [4:0] rs1d, rs2d, rs1e, rs2e, rde, rdm, rdw;
    rand bit       rwm, rww;
    rand bit [2:0] rse;
    rand bit [6:0] ctl;        // {PCSrcE, TrapM, mretM, LSUStallM, IFUStallF, ExternalStall, spare}
    bit [1:0] fa, fb;
    bit sF, sD, sIFU, sE, sM, sW, fD, fE, fM;
    constraint c_ctl { ctl[0] == 1'b0; ctl[6:1] dist {6'h00 := 6, [6'h01:6'h3F] :/ 4}; }
    // selectors bias the register numbers towards matches (0: match M / E, 1: match W)
    rand bit [1:0] s1e, s2e, s1d, s2d;
    constraint c_sel  { s1e dist {0 := 3, 1 := 3, [2:3] :/ 4}; s2e dist {0 := 3, 1 := 3, [2:3] :/ 4};
                        s1d dist {0 := 3, [1:3] :/ 4};          s2d dist {0 := 3, [1:3] :/ 4}; }
    constraint c_regs { (s1e == 0) -> (rs1e == rdm); (s1e == 1) -> (rs1e == rdw);
                        (s2e == 0) -> (rs2e == rdm); (s2e == 1) -> (rs2e == rdw);
                        (s1d == 0) -> (rs1d == rde); (s2d == 0) -> (rs2d == rde);
                        rse dist {3'd1 := 3, 3'd4 := 2, [0:7] :/ 5}; }
    `uvm_object_utils(hazard_item)
    function new(string name = "hazard_item");
      super.new(name);
    endfunction
    virtual task drive(virtual hazard_if vif);
      @(vif.dcb);
      vif.dcb.Rs1D <= rs1d; vif.dcb.Rs2D <= rs2d; vif.dcb.Rs1E <= rs1e; vif.dcb.Rs2E <= rs2e;
      vif.dcb.RdE <= rde; vif.dcb.RdM <= rdm; vif.dcb.RdW <= rdw;
      vif.dcb.RegWriteM <= rwm; vif.dcb.RegWriteW <= rww; vif.dcb.ResultSrcE <= rse;
      vif.dcb.PCSrcE <= ctl[6]; vif.dcb.TrapM <= ctl[5]; vif.dcb.mretM <= ctl[4];
      vif.dcb.LSUStallM <= ctl[3]; vif.dcb.IFUStallF <= ctl[2]; vif.dcb.ExternalStall <= ctl[1];
    endtask
    virtual task sample(virtual hazard_if vif);
      @(vif.mcb);
      rs1d = vif.mcb.Rs1D; rs2d = vif.mcb.Rs2D; rs1e = vif.mcb.Rs1E; rs2e = vif.mcb.Rs2E;
      rde = vif.mcb.RdE; rdm = vif.mcb.RdM; rdw = vif.mcb.RdW;
      rwm = vif.mcb.RegWriteM; rww = vif.mcb.RegWriteW; rse = vif.mcb.ResultSrcE;
      ctl = {vif.mcb.PCSrcE, vif.mcb.TrapM, vif.mcb.mretM, vif.mcb.LSUStallM, vif.mcb.IFUStallF,
             vif.mcb.ExternalStall, 1'b0};
      fa = vif.mcb.ForwardAE; fb = vif.mcb.ForwardBE;
      sF = vif.mcb.StallF; sD = vif.mcb.StallD; sIFU = vif.mcb.StallIFU; sE = vif.mcb.StallE;
      sM = vif.mcb.StallM; sW = vif.mcb.StallW; fD = vif.mcb.FlushD; fE = vif.mcb.FlushE; fM = vif.mcb.FlushM;
      valid = !$isunknown({vif.mcb.Rs1D, vif.mcb.Rs2D, vif.mcb.Rs1E, vif.mcb.Rs2E, vif.mcb.RdE,
                           vif.mcb.RdM, vif.mcb.RdW, vif.mcb.RegWriteM, vif.mcb.RegWriteW,
                           vif.mcb.ResultSrcE, ctl});
    endtask
    function bit pcsrc(); return ctl[6]; endfunction
    function bit trap();  return ctl[5]; endfunction
    function bit mret();  return ctl[4]; endfunction
    function bit lsu();   return ctl[3]; endfunction
    function bit ifu();   return ctl[2]; endfunction
    function bit ext();   return ctl[1]; endfunction
    function bit use_stall();
      return (rse == 3'd1 || rse == 3'd4) && rde != 5'd0 && (rs1d == rde || rs2d == rde);
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  class hazard_sb extends unit_scoreboard #(hazard_item);
    `uvm_component_utils(hazard_sb)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    function bit [1:0] fwd(bit [4:0] rs, bit [4:0] rdm, bit rwm, bit [4:0] rdw, bit rww);
      if (rs == 5'd0)            return 2'b00;
      if (rwm && rdm == rs)      return 2'b10;     // newest value: M
      if (rww && rdw == rs)      return 2'b01;
      return 2'b00;
    endfunction
    virtual function void check_item(hazard_item t);
      bit freeze, redirect, uses;
      bit eF, eD, eIFU, eE, eM, eW, efD, efE, efM;
      string x;
      if (!t.valid) return;
      freeze   = t.lsu() || t.ext();
      redirect = t.pcsrc() || t.trap() || t.mret();
      uses     = t.use_stall();
      x = $sformatf("rs1D=%0d rs2D=%0d rs1E=%0d rs2E=%0d rdE=%0d rdM=%0d(%0b) rdW=%0d(%0b) rsE=%0d ctl[pc,tr,mr,lsu,ifu,ext]=%b",
                    t.rs1d, t.rs2d, t.rs1e, t.rs2e, t.rde, t.rdm, t.rwm, t.rdw, t.rww, t.rse, t.ctl[6:1]);
      // forwarding
      void'(expect_eq("ForwardAE", t.fa, fwd(t.rs1e, t.rdm, t.rwm, t.rdw, t.rww), x));
      void'(expect_eq("ForwardBE", t.fb, fwd(t.rs2e, t.rdm, t.rwm, t.rdw, t.rww), x));
      // stalls and flushes
      eW = freeze;  eM = freeze;  eE = freeze;
      eD   = freeze || (uses && !redirect);
      eF   = freeze || ((t.ifu() || uses) && !redirect);
      eIFU = freeze || uses;
      efD  = !freeze && redirect;
      efE  = !freeze && (redirect || uses);
      efM  = !freeze && (t.trap() || t.mret());
      void'(expect_eq("StallF", t.sF, eF, x));
      void'(expect_eq("StallD", t.sD, eD, x));
      void'(expect_eq("StallIFU", t.sIFU, eIFU, x));
      void'(expect_eq("StallE", t.sE, eE, x));
      void'(expect_eq("StallM", t.sM, eM, x));
      void'(expect_eq("StallW", t.sW, eW, x));
      void'(expect_eq("FlushD", t.fD, efD, x));
      void'(expect_eq("FlushE", t.fE, efE, x));
      void'(expect_eq("FlushM", t.fM, efM, x));
      // invariants
      void'(expect_true("x0 forwarded", !((t.fa != 0 && t.rs1e == 0) || (t.fb != 0 && t.rs2e == 0)), x));
      void'(expect_true("forward from a non-writing stage",
                        !((t.fa == 2'b10 && !t.rwm) || (t.fa == 2'b01 && !t.rww) ||
                          (t.fb == 2'b10 && !t.rwm) || (t.fb == 2'b01 && !t.rww)), x));
      void'(expect_true("stall cascade W=>M=>E=>D=>F broken",
                        (!t.sW || t.sM) && (!t.sM || t.sE) && (!t.sE || t.sD) && (!t.sD || t.sF), x));
      void'(expect_true("a stage stalled and flushed together",
                        !((t.sD && t.fD) || (t.sE && t.fE) || (t.sM && t.fM)), x));
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  class hazard_coverage extends uvm_subscriber #(hazard_item);
    `uvm_component_utils(hazard_coverage)
    typedef enum int {FW_NONE, FW_W, FW_M, FW_M_OVER_W, FW_X0_BLOCKED, FW_NOWRITE_BLOCKED} fwk_e;

    function fwk_e fkind(bit [4:0] rs, bit [4:0] rdm, bit rwm, bit [4:0] rdw, bit rww);
      if (rs == 0 && ((rwm && rdm == 0) || (rww && rdw == 0))) return FW_X0_BLOCKED;
      if (rs != 0 && rwm && rdm == rs && rww && rdw == rs)     return FW_M_OVER_W;
      if (rs != 0 && rwm && rdm == rs)                         return FW_M;
      if (rs != 0 && rww && rdw == rs)                         return FW_W;
      if (rs != 0 && ((!rwm && rdm == rs) || (!rww && rdw == rs))) return FW_NOWRITE_BLOCKED;
      return FW_NONE;
    endfunction

    covergroup cg_fwd with function sample(fwk_e a, fwk_e b);
      option.per_instance = 1;
      cp_a: coverpoint a;
      cp_b: coverpoint b;
      x_ab: cross cp_a, cp_b {
        ignore_bins blocked = binsof(cp_a) intersect {FW_X0_BLOCKED, FW_NOWRITE_BLOCKED} ||
                              binsof(cp_b) intersect {FW_X0_BLOCKED, FW_NOWRITE_BLOCKED};
        // impossible: "M and W both match" on one operand means RdM == RdW == rs; the other
        // operand then matches both too, or neither
        ignore_bins mw_one_side = (binsof(cp_a) intersect {FW_M_OVER_W} && binsof(cp_b) intersect {FW_M, FW_W}) ||
                                  (binsof(cp_b) intersect {FW_M_OVER_W} && binsof(cp_a) intersect {FW_M, FW_W});
      }
    endgroup

    typedef enum int {US_RS1, US_RS2, US_BOTH} uop_e;
    covergroup cg_use with function sample(bit [2:0] rse, uop_e o, bit redirect, bit freeze);
      option.per_instance = 1;
      cp_p: coverpoint rse { bins load = {1}; bins csr = {4}; }
      cp_o: coverpoint o;
      cp_r: coverpoint redirect;
      cp_f: coverpoint freeze;
      x_p_o: cross cp_p, cp_o;
      x_p_r_f: cross cp_p, cp_r, cp_f;
    endgroup
    covergroup cg_use_none with function sample(bit rd0_match, bit other_prod);
      option.per_instance = 1;
      cp_rd0: coverpoint rd0_match { bins hit = {1}; }      // load to x0, D reads x0: no stall
      cp_prod: coverpoint other_prod { bins hit = {1}; }    // ALU / link / upper producer: no stall
    endgroup
    // every combination of the control inputs (redirect sources, stall sources, use stall)
    covergroup cg_ctl with function sample(bit [6:0] c);
      option.per_instance = 1;
      cp_c: coverpoint c;                                     // {pc, trap, mret, lsu, ifu, ext, use}
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_fwd = new(); cg_use = new(); cg_use_none = new(); cg_ctl = new();
    endfunction

    function void write(hazard_item t);
      bit u;
      if (!t.valid) return;
      cg_fwd.sample(fkind(t.rs1e, t.rdm, t.rwm, t.rdw, t.rww), fkind(t.rs2e, t.rdm, t.rwm, t.rdw, t.rww));
      u = t.use_stall();
      if (u)
        cg_use.sample(t.rse, (t.rs1d == t.rde && t.rs2d == t.rde) ? US_BOTH : (t.rs1d == t.rde) ? US_RS1 : US_RS2,
                      t.pcsrc() || t.trap() || t.mret(), t.lsu() || t.ext());
      if ((t.rse == 1 || t.rse == 4) && t.rde == 0 && (t.rs1d == 0 || t.rs2d == 0))
        cg_use_none.sample(1'b1, 1'b0);
      if (!(t.rse inside {3'd1, 3'd4}) && t.rde != 0 && (t.rs1d == t.rde || t.rs2d == t.rde))
        cg_use_none.sample(1'b0, 1'b1);
      cg_ctl.sample({t.ctl[6:1], u});
    endfunction

    function void report_phase(uvm_phase phase);
      `uvm_info("COVERAGE", $sformatf("hazard: forwarding %.1f%%  use stall %.1f%%  no-stall cases %.1f%%  control combos %.1f%%",
                cg_fwd.get_inst_coverage(), cg_use.get_inst_coverage(), cg_use_none.get_inst_coverage(),
                cg_ctl.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  class hazard_seq extends uvm_sequence #(hazard_item);
    `uvm_object_utils(hazard_seq)
    int unsigned n_rand = 5000;
    function new(string name = "hazard_seq");
      super.new(name);
    endfunction
    task body();
      hazard_item t;
      // every control combination x {no use stall, load-use, CSR-use} x forwarding pattern
      for (int c = 0; c < 64; c++)
        for (int u = 0; u < 3; u++)
          for (int f = 0; f < 6; f++) begin
            t = hazard_item::type_id::create("t");
            start_item(t);
            if (!t.randomize() with {
                  ctl == {c[5:0], 1'b0};
                  if (u == 0) { !(rse inside {1, 4}); }
                  if (u == 1) { rse == 1; rde != 0; rs1d == rde; }
                  if (u == 2) { rse == 4; rde != 0; rs2d == rde; }
                  if (f == 0) { rs1e != 0; rwm == 1; rdm == rs1e; rww == 1; rdw == rs1e; }   // M over W
                  if (f == 1) { rs1e != 0; rwm == 0; rww == 1; rdw == rs1e; rs2e != 0; rdm == rs2e; }
                  if (f == 2) { rs1e == 0; rwm == 1; rdm == 0; rs2e == 0; rww == 1; rdw == 0; }  // x0
                  if (f == 3) { rs1e != 0; rwm == 0; rdm == rs1e; rs2e != 0; rww == 0; rdw == rs2e; }
                  if (f == 4) { rs2e != 0; rwm == 1; rdm == rs2e; rww == 1; rdw == rs2e; rs1e != 0; rs1e != rdm; rs1e != rdw; }
                  if (f == 5) { rs1e != 0; rs2e == rs1e; rww == 1; rdw == rs1e; rwm == 1; rdm != rs1e; } })
              `uvm_error("RAND", "hazard_item randomize failed")
            finish_item(t);
          end
      // every pair of forwarding kinds on rs1 / rs2 (0 none, 1 from W, 2 from M, 3 M and W
      // both match: M wins); pairs that need one register to be two kinds at once are skipped
      for (int ka = 0; ka < 4; ka++)
        for (int kb = 0; kb < 4; kb++) begin
          if ((ka == 3) != (kb == 3) && ka != 0 && kb != 0) continue;
          t = hazard_item::type_id::create("t");
          start_item(t);
          if (!t.randomize() with {
                ctl == 7'd0; rs1e != 0; rs2e != 0;
                if (ka == 0) { !(rwm && rdm == rs1e); !(rww && rdw == rs1e); }
                if (ka == 1) { !(rwm && rdm == rs1e); rww; rdw == rs1e; }
                if (ka == 2) { rwm; rdm == rs1e; !(rww && rdw == rs1e); }
                if (ka == 3) { rwm; rww; rdm == rs1e; rdw == rs1e; }
                if (kb == 0) { !(rwm && rdm == rs2e); !(rww && rdw == rs2e); }
                if (kb == 1) { !(rwm && rdm == rs2e); rww; rdw == rs2e; }
                if (kb == 2) { rwm; rdm == rs2e; !(rww && rdw == rs2e); }
                if (kb == 3) { rwm; rww; rdm == rs2e; rdw == rs2e; } })
            `uvm_error("RAND", $sformatf("hazard_item randomize failed (forwarding pair %0d/%0d)", ka, kb))
          finish_item(t);
        end
      // use stall on rs1 / rs2 / both, from a load and a CSR read, and the no-stall cases
      for (int p = 0; p < 2; p++)
        for (int o = 0; o < 3; o++) begin
          t = hazard_item::type_id::create("t");
          start_item(t);
          if (!t.randomize() with { ctl == 7'd0; rse == ((p == 0) ? 3'd1 : 3'd4); rde != 0;
                                    if (o == 0) { rs1d == rde; rs2d != rde; }
                                    if (o == 1) { rs2d == rde; rs1d != rde; }
                                    if (o == 2) { rs1d == rde; rs2d == rde; } })
            `uvm_error("RAND", "hazard_item randomize failed")
          finish_item(t);
        end
      repeat (n_rand) begin
        t = hazard_item::type_id::create("t");
        start_item(t);
        if (!t.randomize()) `uvm_error("RAND", "hazard_item randomize failed")
        finish_item(t);
      end
    endtask
  endclass

  typedef unit_env #(hazard_item, virtual hazard_if, hazard_sb, hazard_coverage) hazard_env_t;

  class hazard_test extends unit_test_base #(hazard_env_t, hazard_item);
    `uvm_component_utils(hazard_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task body();
      hazard_seq s = hazard_seq::type_id::create("s");
      s.start(env.agent.sqr);
    endtask
  endclass
endpackage

module hazard_tb;
  import uvm_pkg::*;
  import hazard_pkg::*;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  hazard_if vif (clk);
  hazard dut (
    .Rs1D(vif.Rs1D), .Rs2D(vif.Rs2D), .Rs1E(vif.Rs1E), .Rs2E(vif.Rs2E), .RdE(vif.RdE),
    .RdM(vif.RdM), .RdW(vif.RdW), .RegWriteM(vif.RegWriteM), .RegWriteW(vif.RegWriteW),
    .ResultSrcE(vif.ResultSrcE), .PCSrcE(vif.PCSrcE), .TrapM(vif.TrapM), .mretM(vif.mretM),
    .LSUStallM(vif.LSUStallM), .IFUStallF(vif.IFUStallF), .ExternalStall(vif.ExternalStall),
    .ForwardAE(vif.ForwardAE), .ForwardBE(vif.ForwardBE),
    .StallF(vif.StallF), .StallD(vif.StallD), .StallIFU(vif.StallIFU), .StallE(vif.StallE),
    .StallM(vif.StallM), .StallW(vif.StallW), .FlushD(vif.FlushD), .FlushE(vif.FlushE), .FlushM(vif.FlushM));
  initial begin
    {vif.Rs1D, vif.Rs2D, vif.Rs1E, vif.Rs2E, vif.RdE, vif.RdM, vif.RdW} = '0;
    {vif.RegWriteM, vif.RegWriteW, vif.ResultSrcE} = '0;
    {vif.PCSrcE, vif.TrapM, vif.mretM, vif.LSUStallM, vif.IFUStallF, vif.ExternalStall} = '0;
    uvm_config_db #(virtual hazard_if)::set(null, "*", "vif", vif);
    run_test("hazard_test");
  end
endmodule
