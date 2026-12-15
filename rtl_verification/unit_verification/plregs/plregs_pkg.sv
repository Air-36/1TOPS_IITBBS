// =============================================================================
// plregs unit bench: the four pipeline registers (source/components/pl_reg_*.v)
//
// Contract (datapath.v): asynchronous reset to a bubble; a synchronous clear (FlushE /
// FlushM) also loads a bubble and wins over the stall; a stall holds; otherwise every field
// moves to the next stage unchanged. The bubble is all zeros with the instruction word
// 0x00000013 (nop) in D->E and E->M; pl_reg_mw has no clear.
// F->D (pl_reg_fd): a flush or a cycle without fetch data (IFU_DataPhase = 0) loads a
// bubble (ValidD = 0, nop); a fetch that completed with an AHB ERROR enters as a nop with
// ValidD = 1 and InstrAccessFaultD = 1 (R10); otherwise the fetched word, its PC and PC+4.
// The fields are driven as packed vectors (MSB = first port of the module).
// =============================================================================
`timescale 1ns/1ps
interface plregs_if (input logic clk);
  localparam int DE_W = 252, EM_W = 261, MW_W = 233;
  logic            rst;
  logic            de_clr, de_stall, em_clr, em_stall, mw_stall;
  logic [DE_W-1:0] de_in, de_out;
  logic [EM_W-1:0] em_in, em_out;
  logic [MW_W-1:0] mw_in, mw_out;
  logic            fd_stall, fd_flush, fd_dp, fd_err;
  logic [31:0]     fd_instr, fd_pc, fd_pc4;
  logic [31:0]     fd_instr_o, fd_pc_o, fd_pc4_o;
  logic            fd_valid_o, fd_iaf_o;
  clocking dcb @(posedge clk);
    default output #1;
    output rst, de_clr, de_stall, em_clr, em_stall, mw_stall, de_in, em_in, mw_in,
           fd_stall, fd_flush, fd_dp, fd_err, fd_instr, fd_pc, fd_pc4;
  endclocking
  clocking mcb @(posedge clk);
    default input #1step;
    input rst, de_clr, de_stall, em_clr, em_stall, mw_stall, de_in, em_in, mw_in, de_out, em_out, mw_out,
          fd_stall, fd_flush, fd_dp, fd_err, fd_instr, fd_pc, fd_pc4,
          fd_instr_o, fd_pc_o, fd_pc4_o, fd_valid_o, fd_iaf_o;
  endclocking
endinterface

package plregs_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import unit_base_pkg::*;
  localparam int DE_W = 252, EM_W = 261, MW_W = 233;

  class plregs_item extends unit_item #(virtual plregs_if);
    rand bit            rst, de_clr, de_stall, em_clr, em_stall, mw_stall;
    rand bit [DE_W-1:0] de_in;
    rand bit [EM_W-1:0] em_in;
    rand bit [MW_W-1:0] mw_in;
    rand bit            fd_stall, fd_flush, fd_dp, fd_err;
    rand bit [31:0]     fd_instr, fd_pc, fd_pc4;
    bit [DE_W-1:0] de_out;
    bit [EM_W-1:0] em_out;
    bit [MW_W-1:0] mw_out;
    bit [31:0]     fd_instr_o, fd_pc_o, fd_pc4_o;
    bit            fd_valid_o, fd_iaf_o;
    constraint c_ctl { rst dist {0 := 30, 1 := 1};
                       de_clr dist {0 := 4, 1 := 1}; de_stall dist {0 := 3, 1 := 1};
                       em_clr dist {0 := 4, 1 := 1}; em_stall dist {0 := 3, 1 := 1}; mw_stall dist {0 := 3, 1 := 1};
                       fd_stall dist {0 := 3, 1 := 1}; fd_flush dist {0 := 4, 1 := 1};
                       fd_dp dist {1 := 3, 0 := 1}; fd_err dist {0 := 4, 1 := 1}; }
    `uvm_object_utils(plregs_item)
    function new(string name = "plregs_item");
      super.new(name);
    endfunction
    virtual task drive(virtual plregs_if vif);
      @(vif.dcb);
      vif.dcb.rst <= rst; vif.dcb.de_clr <= de_clr; vif.dcb.de_stall <= de_stall;
      vif.dcb.em_clr <= em_clr; vif.dcb.em_stall <= em_stall; vif.dcb.mw_stall <= mw_stall;
      vif.dcb.de_in <= de_in; vif.dcb.em_in <= em_in; vif.dcb.mw_in <= mw_in;
      vif.dcb.fd_stall <= fd_stall; vif.dcb.fd_flush <= fd_flush; vif.dcb.fd_dp <= fd_dp; vif.dcb.fd_err <= fd_err;
      vif.dcb.fd_instr <= fd_instr; vif.dcb.fd_pc <= fd_pc; vif.dcb.fd_pc4 <= fd_pc4;
    endtask
    virtual task sample(virtual plregs_if vif);
      @(vif.mcb);
      rst = vif.mcb.rst; de_clr = vif.mcb.de_clr; de_stall = vif.mcb.de_stall;
      em_clr = vif.mcb.em_clr; em_stall = vif.mcb.em_stall; mw_stall = vif.mcb.mw_stall;
      de_in = vif.mcb.de_in; em_in = vif.mcb.em_in; mw_in = vif.mcb.mw_in;
      de_out = vif.mcb.de_out; em_out = vif.mcb.em_out; mw_out = vif.mcb.mw_out;
      fd_stall = vif.mcb.fd_stall; fd_flush = vif.mcb.fd_flush; fd_dp = vif.mcb.fd_dp; fd_err = vif.mcb.fd_err;
      fd_instr = vif.mcb.fd_instr; fd_pc = vif.mcb.fd_pc; fd_pc4 = vif.mcb.fd_pc4;
      fd_instr_o = vif.mcb.fd_instr_o; fd_pc_o = vif.mcb.fd_pc_o; fd_pc4_o = vif.mcb.fd_pc4_o;
      fd_valid_o = vif.mcb.fd_valid_o; fd_iaf_o = vif.mcb.fd_iaf_o;
      valid = !$isunknown({vif.mcb.rst, vif.mcb.de_clr, vif.mcb.de_stall, vif.mcb.em_clr, vif.mcb.em_stall,
                           vif.mcb.mw_stall, vif.mcb.fd_stall, vif.mcb.fd_flush, vif.mcb.fd_dp, vif.mcb.fd_err});
    endtask
  endclass

  class plregs_sb extends unit_scoreboard #(plregs_item);
    `uvm_component_utils(plregs_sb)
    localparam bit [DE_W-1:0] DE_BUBBLE = 32'h0000_0013;
    localparam bit [EM_W-1:0] EM_BUBBLE = 32'h0000_0013;
    bit [DE_W-1:0] de;
    bit [EM_W-1:0] em;
    bit [MW_W-1:0] mw;
    bit [97:0]     fd;        // {instr, pc, pc4, valid, iaf}
    bit            known;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void check_item(plregs_item t);
      string x;
      if (!t.valid) return;
      if (t.rst) begin
        de = DE_BUBBLE; em = EM_BUBBLE; mw = '0; fd = {32'h13, 32'd0, 32'd0, 1'b0, 1'b0}; known = 1;
      end
      if (!known) return;
      x = $sformatf("rst=%0b de clr/stall=%0b%0b em clr/stall=%0b%0b mw stall=%0b fd stall/flush/dp/err=%0b%0b%0b%0b",
                    t.rst, t.de_clr, t.de_stall, t.em_clr, t.em_stall, t.mw_stall, t.fd_stall, t.fd_flush, t.fd_dp, t.fd_err);
      void'(expect_true("pl_reg_de output", t.de_out === de, $sformatf("%s got %h exp %h", x, t.de_out, de)));
      void'(expect_true("pl_reg_em output", t.em_out === em, $sformatf("%s got %h exp %h", x, t.em_out, em)));
      void'(expect_true("pl_reg_mw output", t.mw_out === mw, $sformatf("%s got %h exp %h", x, t.mw_out, mw)));
      void'(expect_eq("pl_reg_fd InstrD", t.fd_instr_o, fd[97:66], x));
      void'(expect_eq("pl_reg_fd PCD", t.fd_pc_o, fd[65:34], x));
      void'(expect_eq("pl_reg_fd PCPlus4D", t.fd_pc4_o, fd[33:2], x));
      void'(expect_eq("pl_reg_fd ValidD", t.fd_valid_o, fd[1], x));
      void'(expect_eq("pl_reg_fd InstrAccessFaultD", t.fd_iaf_o, fd[0], x));
      if (t.rst) return;                       // asynchronous reset held over the edge
      // the clock edge
      if (t.de_clr) de = DE_BUBBLE; else if (!t.de_stall) de = t.de_in;
      if (t.em_clr) em = EM_BUBBLE; else if (!t.em_stall) em = t.em_in;
      if (!t.mw_stall) mw = t.mw_in;
      if (t.fd_flush) fd = {32'h13, 32'd0, 32'd0, 1'b0, 1'b0};
      else if (!t.fd_stall) begin
        if (t.fd_dp) fd = {t.fd_err ? 32'h13 : t.fd_instr, t.fd_pc, t.fd_pc4, 1'b1, t.fd_err};
        else         fd = {32'h13, 32'd0, 32'd0, 1'b0, 1'b0};
      end
    endfunction
  endclass

  class plregs_coverage extends uvm_subscriber #(plregs_item);
    `uvm_component_utils(plregs_coverage)
    covergroup cg_ctl with function sample(bit [2:0] de, bit [2:0] em, bit [1:0] mw, bit [4:0] fd);
      option.per_instance = 1;
      cp_de: coverpoint de;        // {rst, clr, stall}: every combination
      cp_em: coverpoint em;
      cp_mw: coverpoint mw;        // {rst, stall}
      cp_fd: coverpoint fd;        // {rst, flush, stall, data phase, error}
    endgroup
    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_ctl = new();
    endfunction
    function void write(plregs_item t);
      if (!t.valid) return;
      cg_ctl.sample({t.rst, t.de_clr, t.de_stall}, {t.rst, t.em_clr, t.em_stall}, {t.rst, t.mw_stall},
                    {t.rst, t.fd_flush, t.fd_stall, t.fd_dp, t.fd_err});
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("COVERAGE", $sformatf("plregs: control combinations %.1f%%", cg_ctl.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  class plregs_seq extends uvm_sequence #(plregs_item);
    `uvm_object_utils(plregs_seq)
    int unsigned n_rand = 3000;
    function new(string name = "plregs_seq");
      super.new(name);
    endfunction
    task body();
      plregs_item t;
      // reset first, then every control combination of every register, then random
      t = plregs_item::type_id::create("t");
      start_item(t);
      if (!t.randomize() with { rst == 1; }) `uvm_error("RAND", "plregs randomize failed")
      finish_item(t);
      for (int c = 0; c < 64; c++) begin
        t = plregs_item::type_id::create("t");
        start_item(t);
        if (!t.randomize() with { rst == c[5]; de_clr == c[1]; de_stall == c[0]; em_clr == c[1]; em_stall == c[0];
                                  mw_stall == c[0]; fd_flush == c[4]; fd_stall == c[3]; fd_dp == c[2]; fd_err == c[1]; })
          `uvm_error("RAND", "plregs randomize failed")
        finish_item(t);
      end
      repeat (n_rand) begin
        t = plregs_item::type_id::create("t");
        start_item(t);
        if (!t.randomize()) `uvm_error("RAND", "plregs randomize failed")
        finish_item(t);
      end
    endtask
  endclass

  typedef unit_env #(plregs_item, virtual plregs_if, plregs_sb, plregs_coverage) plregs_env_t;

  class plregs_test extends unit_test_base #(plregs_env_t, plregs_item);
    `uvm_component_utils(plregs_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task body();
      plregs_seq s = plregs_seq::type_id::create("s");
      s.start(env.agent.sqr);
    endtask
  endclass
endpackage

module plregs_tb;
  import uvm_pkg::*;
  import plregs_pkg::*;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  plregs_if vif (clk);
  pl_reg_de de (.clk(clk), .reset(vif.rst), .clr(vif.de_clr), .StallE(vif.de_stall),
    .RegWriteD(vif.de_in[251]), .RegWriteE(vif.de_out[251]),
    .MemWriteD(vif.de_in[250]), .MemWriteE(vif.de_out[250]),
    .JumpD(vif.de_in[249]), .JumpE(vif.de_out[249]),
    .JalrD(vif.de_in[248]), .JalrE(vif.de_out[248]),
    .BranchD(vif.de_in[247]), .BranchE(vif.de_out[247]),
    .ALUSrcD(vif.de_in[246]), .ALUSrcE(vif.de_out[246]),
    .ResultSrcD(vif.de_in[245:243]), .ResultSrcE(vif.de_out[245:243]),
    .ALUControlD(vif.de_in[242:239]), .ALUControlE(vif.de_out[242:239]),
    .ReadData1D(vif.de_in[238:207]), .ReadData1E(vif.de_out[238:207]),
    .ReadData2D(vif.de_in[206:175]), .ReadData2E(vif.de_out[206:175]),
    .PCD(vif.de_in[174:143]), .PCE(vif.de_out[174:143]),
    .PCPlus4D(vif.de_in[142:111]), .PCPlus4E(vif.de_out[142:111]),
    .Rs1D(vif.de_in[110:106]), .Rs1E(vif.de_out[110:106]),
    .Rs2D(vif.de_in[105:101]), .Rs2E(vif.de_out[105:101]),
    .RdD(vif.de_in[100:96]), .RdE(vif.de_out[100:96]),
    .ImmExtD(vif.de_in[95:64]), .ImmExtE(vif.de_out[95:64]),
    .funct3D(vif.de_in[63:61]), .funct3E(vif.de_out[63:61]),
    .InstrD_31_12(vif.de_in[60:41]), .InstrE_31_12(vif.de_out[60:41]),
    .InstrD_5(vif.de_in[40]), .InstrE_5(vif.de_out[40]),
    .CSRReadD(vif.de_in[39]), .CSRReadE(vif.de_out[39]),
    .CSRWriteD(vif.de_in[38]), .CSRWriteE(vif.de_out[38]),
    .mretD(vif.de_in[37]), .mretE(vif.de_out[37]),
    .ecallD(vif.de_in[36]), .ecallE(vif.de_out[36]),
    .ebreakD(vif.de_in[35]), .ebreakE(vif.de_out[35]),
    .IllegalInstrD(vif.de_in[34]), .IllegalInstrE(vif.de_out[34]),
    .FenceID(vif.de_in[33]), .FenceIE(vif.de_out[33]),
    .ValidD(vif.de_in[32]), .ValidE(vif.de_out[32]),
    .InstrD(vif.de_in[31:0]), .InstrE(vif.de_out[31:0]));
  pl_reg_em em (.clk(clk), .reset(vif.rst), .clr(vif.em_clr), .StallM(vif.em_stall),
    .RegWriteE(vif.em_in[260]), .RegWriteM(vif.em_out[260]),
    .MemWriteE(vif.em_in[259]), .MemWriteM(vif.em_out[259]),
    .ResultSrcE(vif.em_in[258:256]), .ResultSrcM(vif.em_out[258:256]),
    .ALUResultE(vif.em_in[255:224]), .ALUResultM(vif.em_out[255:224]),
    .WriteDataE(vif.em_in[223:192]), .WriteDataM(vif.em_out[223:192]),
    .PCPlus4E(vif.em_in[191:160]), .PCPlus4M(vif.em_out[191:160]),
    .RdE(vif.em_in[159:155]), .RdM(vif.em_out[159:155]),
    .PCE(vif.em_in[154:123]), .PCM(vif.em_out[154:123]),
    .lAuiPCE(vif.em_in[122:91]), .lAuiPCM(vif.em_out[122:91]),
    .funct3E(vif.em_in[90:88]), .funct3M(vif.em_out[90:88]),
    .SrcAE(vif.em_in[87:56]), .SrcAM(vif.em_out[87:56]),
    .uimmE(vif.em_in[55:51]), .uimmM(vif.em_out[55:51]),
    .CSRAdrE(vif.em_in[50:39]), .CSRAdrM(vif.em_out[50:39]),
    .CSRReadE(vif.em_in[38]), .CSRReadM(vif.em_out[38]),
    .CSRWriteE(vif.em_in[37]), .CSRWriteM(vif.em_out[37]),
    .mretE(vif.em_in[36]), .mretM(vif.em_out[36]),
    .ecallE(vif.em_in[35]), .ecallM(vif.em_out[35]),
    .ebreakE(vif.em_in[34]), .ebreakM(vif.em_out[34]),
    .IllegalInstrE(vif.em_in[33]), .IllegalInstrM(vif.em_out[33]),
    .ValidE(vif.em_in[32]), .ValidM(vif.em_out[32]),
    .InstrE(vif.em_in[31:0]), .InstrM(vif.em_out[31:0]));
  pl_reg_mw mw (.clk(clk), .reset(vif.rst), .StallW(vif.mw_stall),
    .RegWriteM(vif.mw_in[232]), .RegWriteW(vif.mw_out[232]),
    .ResultSrcM(vif.mw_in[231:229]), .ResultSrcW(vif.mw_out[231:229]),
    .ALUResultM(vif.mw_in[228:197]), .ALUResultW(vif.mw_out[228:197]),
    .ReadDataM(vif.mw_in[196:165]), .ReadDataW(vif.mw_out[196:165]),
    .PCPlus4M(vif.mw_in[164:133]), .PCPlus4W(vif.mw_out[164:133]),
    .RdM(vif.mw_in[132:128]), .RdW(vif.mw_out[132:128]),
    .PCM(vif.mw_in[127:96]), .PCW(vif.mw_out[127:96]),
    .WriteDataM(vif.mw_in[95:64]), .WriteDataW(vif.mw_out[95:64]),
    .lAuiPCM(vif.mw_in[63:32]), .lAuiPCW(vif.mw_out[63:32]),
    .CSRReadValM(vif.mw_in[31:0]), .CSRReadValW(vif.mw_out[31:0]));
  pl_reg_fd fd (.clk(clk), .reset(vif.rst), .StallD(vif.fd_stall), .FlushD(vif.fd_flush),
    .IFU_DataPhase(vif.fd_dp), .FetchErrF(vif.fd_err), .InstrF(vif.fd_instr), .PCF(vif.fd_pc),
    .PCPlus4F(vif.fd_pc4), .InstrD(vif.fd_instr_o), .PCD(vif.fd_pc_o), .PCPlus4D(vif.fd_pc4_o),
    .ValidD(vif.fd_valid_o), .InstrAccessFaultD(vif.fd_iaf_o));
  initial begin
    vif.rst = 1'b1;
    {vif.de_clr, vif.de_stall, vif.em_clr, vif.em_stall, vif.mw_stall} = '0;
    vif.de_in = '0; vif.em_in = '0; vif.mw_in = '0;
    {vif.fd_stall, vif.fd_flush, vif.fd_dp, vif.fd_err} = '0;
    vif.fd_instr = '0; vif.fd_pc = '0; vif.fd_pc4 = '0;
    uvm_config_db #(virtual plregs_if)::set(null, "*", "vif", vif);
    run_test("plregs_test");
  end
endmodule
