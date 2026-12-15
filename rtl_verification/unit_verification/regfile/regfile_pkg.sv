// =============================================================================
// regfile unit bench (source/components/reg_file.v)
//
// Contract: 32 x 32-bit, x0 reads 0 on every port (a write to x0 has no visible effect),
// two read ports + one debug read port, combinational reads, the write happens on the
// falling edge so a read of the register written in the same cycle returns the new value
// (the core relies on this for the distance-3 RAW: write in W, read in D).
// Registers are not reset: a register never written reads X, and the reference does not
// check it.
// =============================================================================
`timescale 1ns/1ps
interface regfile_if (input logic clk);
  logic        wr_en;
  logic [ 4:0] rd_addr1, rd_addr2, wr_addr, dbg_rd_addr;
  logic [31:0] wr_data;
  logic [31:0] rd_data1, rd_data2, dbg_rd_data;
  clocking dcb @(posedge clk);
    default output #1;
    output wr_en, rd_addr1, rd_addr2, wr_addr, dbg_rd_addr, wr_data;
  endclocking
  clocking mcb @(posedge clk);
    default input #1step;
    input wr_en, rd_addr1, rd_addr2, wr_addr, dbg_rd_addr, wr_data, rd_data1, rd_data2, dbg_rd_data;
  endclocking
endinterface

package regfile_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import unit_base_pkg::*;

  class regfile_item extends unit_item #(virtual regfile_if);
    rand bit        we;
    rand bit [ 4:0] wa, ra1, ra2, rad;
    rand bit [31:0] wd;
    bit [31:0] r1, r2, rdbg;
    `uvm_object_utils(regfile_item)
    function new(string name = "regfile_item");
      super.new(name);
    endfunction
    virtual task drive(virtual regfile_if vif);
      @(vif.dcb);
      vif.dcb.wr_en <= we; vif.dcb.wr_addr <= wa; vif.dcb.wr_data <= wd;
      vif.dcb.rd_addr1 <= ra1; vif.dcb.rd_addr2 <= ra2; vif.dcb.dbg_rd_addr <= rad;
    endtask
    virtual task sample(virtual regfile_if vif);
      @(vif.mcb);
      we = vif.mcb.wr_en; wa = vif.mcb.wr_addr; wd = vif.mcb.wr_data;
      ra1 = vif.mcb.rd_addr1; ra2 = vif.mcb.rd_addr2; rad = vif.mcb.dbg_rd_addr;
      r1 = vif.mcb.rd_data1; r2 = vif.mcb.rd_data2; rdbg = vif.mcb.dbg_rd_data;
      valid = !$isunknown({vif.mcb.wr_en, vif.mcb.wr_addr, vif.mcb.rd_addr1, vif.mcb.rd_addr2,
                           vif.mcb.dbg_rd_addr});
    endtask
  endclass

  class regfile_sb extends unit_scoreboard #(regfile_item);
    `uvm_component_utils(regfile_sb)
    bit [31:0] m [32];
    bit        known [32];
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    function void chk(string port, bit [4:0] a, bit [31:0] got, regfile_item t);
      string ctx = $sformatf("addr x%0d (we=%0b wa=x%0d wd=%08h)", a, t.we, t.wa, t.wd);
      if (a == 5'd0) void'(expect_eq({port, " x0"}, got, 32'd0, ctx));
      else if (known[a]) void'(expect_eq(port, got, m[a], ctx));
    endfunction
    virtual function void check_item(regfile_item t);
      if (!t.valid) return;
      // the write of this cycle happened on the falling edge, before this sample
      if (t.we && !$isunknown(t.wd)) begin
        m[t.wa] = t.wd;
        known[t.wa] = 1'b1;
      end
      chk("rd_data1", t.ra1, t.r1, t);
      chk("rd_data2", t.ra2, t.r2, t);
      chk("dbg_rd_data", t.rad, t.rdbg, t);
    endfunction
  endclass

  class regfile_coverage extends uvm_subscriber #(regfile_item);
    `uvm_component_utils(regfile_coverage)
    covergroup cg_ports with function sample(bit we, bit [4:0] wa, bit [4:0] a1, bit [4:0] a2, bit [4:0] ad);
      option.per_instance = 1;
      cp_wa:  coverpoint wa iff (we) { bins r[] = {[0:31]}; }       // incl. the x0 write attempt
      cp_a1:  coverpoint a1 { bins r[] = {[0:31]}; }
      cp_a2:  coverpoint a2 { bins r[] = {[0:31]}; }
      cp_ad:  coverpoint ad { bins r[] = {[0:31]}; }
    endgroup
    // read of the register written in the same cycle (write-through), per port, x0 included
    covergroup cg_rw with function sample(bit p1, bit p2, bit pd, bit x0);
      option.per_instance = 1;
      cp_p1: coverpoint p1 { bins hit = {1}; }
      cp_p2: coverpoint p2 { bins hit = {1}; }
      cp_pd: coverpoint pd { bins hit = {1}; }
      cp_all3: coverpoint (p1 && p2 && pd) { bins hit = {1}; }
      cp_x0: coverpoint x0 { bins hit = {1}; }                       // x0 write + read same cycle
    endgroup
    covergroup cg_data with function sample(bit we, bit [31:0] d);
      option.per_instance = 1;
      cp_d: coverpoint d iff (we) {
        bins zero = {32'h0}; bins ones = {32'hFFFF_FFFF}; bins a5 = {32'hA5A5_A5A5};
        bins five = {32'h5A5A_5A5A}; bins other = default;
      }
    endgroup
    covergroup cg_noen with function sample(bit hit);
      option.per_instance = 1;
      cp: coverpoint hit { bins disabled_same_addr = {1}; }         // wr_en 0, read of wr_addr
    endgroup
    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_ports = new(); cg_rw = new(); cg_data = new(); cg_noen = new();
    endfunction
    function void write(regfile_item t);
      bit w;
      if (!t.valid) return;
      cg_ports.sample(t.we, t.wa, t.ra1, t.ra2, t.rad);
      w = t.we;
      if (w && (t.wa == t.ra1 || t.wa == t.ra2 || t.wa == t.rad))
        cg_rw.sample(t.wa == t.ra1 && t.wa != 0, t.wa == t.ra2 && t.wa != 0, t.wa == t.rad && t.wa != 0,
                     t.wa == 0 && (t.ra1 == 0 || t.ra2 == 0));
      cg_data.sample(t.we, t.wd);
      if (!t.we && t.wa != 0 && t.wa == t.ra1) cg_noen.sample(1'b1);
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("COVERAGE", $sformatf("regfile: ports %.1f%%  write-through %.1f%%  data %.1f%%  no-enable %.1f%%",
                cg_ports.get_inst_coverage(), cg_rw.get_inst_coverage(), cg_data.get_inst_coverage(),
                cg_noen.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  class regfile_seq extends uvm_sequence #(regfile_item);
    `uvm_object_utils(regfile_seq)
    int unsigned n_rand = 3000;
    function new(string name = "regfile_seq");
      super.new(name);
    endfunction
    task op(bit we, bit [4:0] wa, bit [31:0] wd, bit [4:0] a1, bit [4:0] a2, bit [4:0] ad);
      regfile_item t = regfile_item::type_id::create("t");
      start_item(t);
      t.we = we; t.wa = wa; t.wd = wd; t.ra1 = a1; t.ra2 = a2; t.rad = ad;
      finish_item(t);
    endtask
    task body();
      bit [31:0] pats[4] = '{32'h0, 32'hFFFF_FFFF, 32'hA5A5_A5A5, 32'h5A5A_5A5A};
      // fill every register (x0 included: the write must have no effect)
      for (int r = 0; r < 32; r++) op(1, r, 32'h1000_0000 + r, 0, 0, 0);
      // read every register on every port
      for (int r = 0; r < 32; r++) op(0, 0, 0, r, 31 - r, r);
      // write-through on each port and on all three, every register, every pattern
      for (int r = 0; r < 32; r++) begin
        op(1, r, pats[r % 4], r, 0, 0);
        op(1, r, pats[(r + 1) % 4], 0, r, 0);
        op(1, r, pats[(r + 2) % 4], 0, 0, r);
        op(1, r, pats[(r + 3) % 4], r, r, r);
        op(0, r, 32'hDEAD_BEEF, r, r, r);              // wr_en low: no write
      end
      // back-to-back writes to one register, read in between
      for (int k = 0; k < 8; k++) op(1, 5'd7, $urandom(), 5'd7, 5'd6, 5'd7);
      repeat (n_rand) begin
        regfile_item t = regfile_item::type_id::create("t");
        start_item(t);
        if (!t.randomize() with { we dist {1 := 3, 0 := 1};
                                  (ra1 == wa) dist {1 := 1, 0 := 3};
                                  wd dist {32'h0 := 1, 32'hFFFF_FFFF := 1, [32'h1 : 32'hFFFF_FFFE] :/ 8}; })
          `uvm_error("RAND", "regfile_item randomize failed")
        finish_item(t);
      end
    endtask
  endclass

  typedef unit_env #(regfile_item, virtual regfile_if, regfile_sb, regfile_coverage) regfile_env_t;

  class regfile_test extends unit_test_base #(regfile_env_t, regfile_item);
    `uvm_component_utils(regfile_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task body();
      regfile_seq s = regfile_seq::type_id::create("s");
      s.start(env.agent.sqr);
    endtask
  endclass
endpackage

module regfile_tb;
  import uvm_pkg::*;
  import regfile_pkg::*;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  regfile_if vif (clk);
  reg_file #(.DATA_WIDTH(32)) dut (
    .clk(clk), .wr_en(vif.wr_en), .rd_addr1(vif.rd_addr1), .rd_addr2(vif.rd_addr2), .wr_addr(vif.wr_addr),
    .wr_data(vif.wr_data), .rd_data1(vif.rd_data1), .rd_data2(vif.rd_data2),
    .dbg_rd_addr(vif.dbg_rd_addr), .dbg_rd_data(vif.dbg_rd_data));
  initial begin
    vif.wr_en = 1'b0; vif.wr_addr = '0; vif.wr_data = '0;
    vif.rd_addr1 = '0; vif.rd_addr2 = '0; vif.dbg_rd_addr = '0;
    uvm_config_db #(virtual regfile_if)::set(null, "*", "vif", vif);
    run_test("regfile_test");
  end
endmodule
