// =============================================================================
// subword unit bench (source/components/subword_unit.v)
//
// Reference (RV32I loads/stores on a little-endian 32-bit bus):
//   stores  SB: byte lane = offset, SH: lanes {off[1]*2 +: 2}, SW: all lanes. The unit
//           replicates the store data on every lane (documented contract: the slave takes
//           the lanes selected by the strobes); checked in full.
//   loads   LB/LBU: byte at offset, sign / zero extended; LH/LHU: halfword at off[1];
//           LW: the word. Reserved funct3 (011, 110, 111) pass the raw word (the decoder
//           makes them illegal; checked as the documented default).
// Misaligned halfword / word offsets are checked too (the unit computes them; the core
// traps before the bus, R14).
// =============================================================================
`timescale 1ns/1ps
interface subword_if (input logic clk);
  logic [ 2:0] funct3;
  logic [ 1:0] byte_offset;
  logic [31:0] write_data_in, raw_read_data;
  logic [ 3:0] byte_mask;
  logic [31:0] write_data_out, read_data_out;
  clocking dcb @(posedge clk);
    default output #1;
    output funct3, byte_offset, write_data_in, raw_read_data;
  endclocking
  clocking mcb @(posedge clk);
    default input #1step;
    input funct3, byte_offset, write_data_in, raw_read_data, byte_mask, write_data_out, read_data_out;
  endclocking
endinterface

package subword_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import unit_base_pkg::*;

  class subword_item extends unit_item #(virtual subword_if);
    rand bit [ 2:0] f3;
    rand bit [ 1:0] off;
    rand bit [31:0] wd, rd;
    bit [ 3:0] mask;
    bit [31:0] wd_out, rd_out;
    `uvm_object_utils(subword_item)
    function new(string name = "subword_item");
      super.new(name);
    endfunction
    virtual task drive(virtual subword_if vif);
      @(vif.dcb);
      vif.dcb.funct3 <= f3;
      vif.dcb.byte_offset <= off;
      vif.dcb.write_data_in <= wd;
      vif.dcb.raw_read_data <= rd;
    endtask
    virtual task sample(virtual subword_if vif);
      @(vif.mcb);
      f3 = vif.mcb.funct3; off = vif.mcb.byte_offset;
      wd = vif.mcb.write_data_in; rd = vif.mcb.raw_read_data;
      mask = vif.mcb.byte_mask; wd_out = vif.mcb.write_data_out; rd_out = vif.mcb.read_data_out;
      valid = !$isunknown({vif.mcb.funct3, vif.mcb.byte_offset, vif.mcb.write_data_in, vif.mcb.raw_read_data});
    endtask
  endclass

  class subword_sb extends unit_scoreboard #(subword_item);
    `uvm_component_utils(subword_sb)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void check_item(subword_item t);
      bit [3:0]  em;
      bit [31:0] ew, er;
      bit [7:0]  by;
      bit [15:0] hw;
      string ctx;
      if (!t.valid) return;
      ctx = $sformatf("f3=%b off=%0d wd=%08h rd=%08h", t.f3, t.off, t.wd, t.rd);
      case (t.f3[1:0])
        2'b00:   begin em = 4'b0001 << t.off;              ew = {4{t.wd[7:0]}};  end
        2'b01:   begin em = t.off[1] ? 4'b1100 : 4'b0011;  ew = {2{t.wd[15:0]}}; end
        default: begin em = 4'b1111;                       ew = t.wd;           end
      endcase
      by = t.rd[8*t.off +: 8];
      hw = t.rd[16*t.off[1] +: 16];
      case (t.f3)
        3'b000:  er = {{24{by[7]}}, by};
        3'b001:  er = {{16{hw[15]}}, hw};
        3'b100:  er = {24'd0, by};
        3'b101:  er = {16'd0, hw};
        default: er = t.rd;
      endcase
      void'(expect_eq("byte_mask", t.mask, em, ctx));
      void'(expect_eq("write_data_out", t.wd_out, ew, ctx));
      void'(expect_eq("read_data_out", t.rd_out, er, ctx));
      // the selected lanes carry the store data aligned (spec view of the same output)
      if (t.f3[1:0] == 2'b00)
        void'(expect_eq("SB lane", t.wd_out[8*t.off +: 8], t.wd[7:0], ctx));
      if (t.f3[1:0] == 2'b01)
        void'(expect_eq("SH lanes", t.wd_out[16*t.off[1] +: 16], t.wd[15:0], ctx));
    endfunction
  endclass

  class subword_coverage extends uvm_subscriber #(subword_item);
    `uvm_component_utils(subword_coverage)
    covergroup cg_all with function sample(bit [2:0] f3, bit [1:0] off);
      option.per_instance = 1;
      cp_f3: coverpoint f3 { bins f[] = {[0:7]}; }
      cp_off: coverpoint off;
      x_f3_off: cross cp_f3, cp_off;                         // 32 bins
    endgroup
    // sign of the selected byte / halfword for every signed and unsigned load and offset
    covergroup cg_ext with function sample(bit [2:0] f3, bit [1:0] off, bit msb);
      option.per_instance = 1;
      cp_f3: coverpoint f3 { bins lb = {0}; bins lh = {1}; bins lbu = {4}; bins lhu = {5}; }
      cp_off: coverpoint off;
      cp_msb: coverpoint msb;
      x_ext: cross cp_f3, cp_off, cp_msb {
        // halfword loads: lane chosen by off[1]; offsets 1 / 3 are misaligned (trapped in the core)
        ignore_bins h_odd = binsof(cp_f3) intersect {1, 5} && binsof(cp_off) intersect {1, 3};
      }
    endgroup
    covergroup cg_mask with function sample(bit [3:0] m);
      option.per_instance = 1;
      cp_m: coverpoint m { bins b[] = {4'b0001, 4'b0010, 4'b0100, 4'b1000, 4'b0011, 4'b1100, 4'b1111}; }
    endgroup
    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_all = new();
      cg_ext = new();
      cg_mask = new();
    endfunction
    function void write(subword_item t);
      if (!t.valid) return;
      cg_all.sample(t.f3, t.off);
      if (t.f3 inside {3'b000, 3'b100}) cg_ext.sample(t.f3, t.off, t.rd[8*t.off + 7]);
      if (t.f3 inside {3'b001, 3'b101}) cg_ext.sample(t.f3, t.off, t.rd[16*t.off[1] + 15]);
      cg_mask.sample(t.mask);
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("COVERAGE", $sformatf("subword: f3 x offset %.1f%%  extension %.1f%%  masks %.1f%%",
                cg_all.get_inst_coverage(), cg_ext.get_inst_coverage(), cg_mask.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  class subword_seq extends uvm_sequence #(subword_item);
    `uvm_object_utils(subword_seq)
    int unsigned n_rand = 2000;
    function new(string name = "subword_seq");
      super.new(name);
    endfunction
    task body();
      subword_item t;
      bit [31:0] pat[4] = '{32'h0000_0000, 32'hFFFF_FFFF, 32'h80FF_7F01, 32'h7F01_80FF};
      for (int f = 0; f < 8; f++)
        for (int o = 0; o < 4; o++)
          foreach (pat[p]) begin
            t = subword_item::type_id::create("t");
            start_item(t);
            t.f3 = f; t.off = o; t.rd = pat[p]; t.wd = $urandom();
            finish_item(t);
          end
      repeat (n_rand) begin
        t = subword_item::type_id::create("t");
        start_item(t);
        if (!t.randomize()) `uvm_error("RAND", "subword_item randomize failed")
        finish_item(t);
      end
    endtask
  endclass

  typedef unit_env #(subword_item, virtual subword_if, subword_sb, subword_coverage) subword_env_t;

  class subword_test extends unit_test_base #(subword_env_t, subword_item);
    `uvm_component_utils(subword_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task body();
      subword_seq s = subword_seq::type_id::create("s");
      s.start(env.agent.sqr);
    endtask
  endclass
endpackage

module subword_tb;
  import uvm_pkg::*;
  import subword_pkg::*;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  subword_if vif (clk);
  subword_unit dut (.funct3(vif.funct3), .byte_offset(vif.byte_offset), .write_data_in(vif.write_data_in),
                    .raw_read_data(vif.raw_read_data), .byte_mask(vif.byte_mask),
                    .write_data_out(vif.write_data_out), .read_data_out(vif.read_data_out));
  initial begin
    vif.funct3 = '0; vif.byte_offset = '0; vif.write_data_in = '0; vif.raw_read_data = '0;
    uvm_config_db #(virtual subword_if)::set(null, "*", "vif", vif);
    run_test("subword_test");
  end
endmodule
