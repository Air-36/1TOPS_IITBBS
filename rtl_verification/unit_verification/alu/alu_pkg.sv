// =============================================================================
// alu unit bench (source/components/alu.v)
//
// Reference: RV32I integer semantics of each operation, on the control encoding the
// ALU decoder documents (alu_decoder.v): 0 ADD, 1 SUB, 2 AND, 3 OR, 4 SLL, 5 SLT, 6 SLTU,
// 7 XOR, 8 SRA, 9 SRL, 10-15 unused (result 0). Shifts use b[4:0] only. Flags (used by the
// branch unit): zero = (result == 0), less = a <s b, less_u = a <u b.
// =============================================================================
`timescale 1ns/1ps
interface alu_if (input logic clk);
  logic [31:0] a, b;
  logic [ 3:0] alu_ctrl;
  logic [31:0] alu_out;
  logic        zero, less, less_u;
  clocking dcb @(posedge clk);
    default output #1;
    output a, b, alu_ctrl;
  endclocking
  clocking mcb @(posedge clk);
    default input #1step;
    input a, b, alu_ctrl, alu_out, zero, less, less_u;
  endclocking
endinterface

package alu_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import unit_base_pkg::*;

  class alu_item extends unit_item #(virtual alu_if);
    rand bit [31:0] a, b;
    rand bit [ 3:0] ctrl;
    bit [31:0] out;
    bit        zero, less, less_u;
    constraint c_ctrl { ctrl dist {[0:9] :/ 95, [10:15] :/ 5}; }
    `uvm_object_utils(alu_item)
    function new(string name = "alu_item");
      super.new(name);
    endfunction
    virtual task drive(virtual alu_if vif);
      @(vif.dcb);
      vif.dcb.a <= a;
      vif.dcb.b <= b;
      vif.dcb.alu_ctrl <= ctrl;
    endtask
    virtual task sample(virtual alu_if vif);
      @(vif.mcb);
      a = vif.mcb.a; b = vif.mcb.b; ctrl = vif.mcb.alu_ctrl;
      out = vif.mcb.alu_out; zero = vif.mcb.zero; less = vif.mcb.less; less_u = vif.mcb.less_u;
      valid = !$isunknown({vif.mcb.a, vif.mcb.b, vif.mcb.alu_ctrl});
    endtask
  endclass

  // ---------------------------------------------------------------------------
  class alu_sb extends unit_scoreboard #(alu_item);
    `uvm_component_utils(alu_sb)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    static function bit [31:0] ref_out(bit [31:0] a, bit [31:0] b, bit [3:0] c);
      case (c)
        4'd0: return a + b;
        4'd1: return a - b;
        4'd2: return a & b;
        4'd3: return a | b;
        4'd4: return a << b[4:0];
        4'd5: return {31'd0, $signed(a) < $signed(b)};
        4'd6: return {31'd0, a < b};
        4'd7: return a ^ b;
        4'd8: return $unsigned($signed(a) >>> b[4:0]);
        4'd9: return a >> b[4:0];
        default: return 32'd0;
      endcase
    endfunction
    virtual function void check_item(alu_item t);
      bit [31:0] e;
      string ctx;
      if (!t.valid) return;
      e = ref_out(t.a, t.b, t.ctrl);
      ctx = $sformatf("ctrl=%0d a=%08h b=%08h", t.ctrl, t.a, t.b);
      void'(expect_eq("alu_out", t.out, e, ctx));
      void'(expect_eq("zero",    t.zero, (e == 32'd0), ctx));
      void'(expect_eq("less",    t.less, ($signed(t.a) < $signed(t.b)), ctx));
      void'(expect_eq("less_u",  t.less_u, (t.a < t.b), ctx));
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  class alu_coverage extends uvm_subscriber #(alu_item);
    `uvm_component_utils(alu_coverage)

    // every operation with every operand-class pair (the corners of checklist 4.4)
    covergroup cg_ops with function sample(bit [3:0] c, vcls_e ca, vcls_e cb, bit zres);
      option.per_instance = 1;
      cp_op: coverpoint c { bins op[] = {[0:9]}; bins unused[] = {[10:15]}; }
      cp_a:  coverpoint ca;
      cp_b:  coverpoint cb;
      cp_z:  coverpoint zres;
      x_op_a_b: cross cp_op, cp_a, cp_b { ignore_bins unused = binsof(cp_op.unused); }
      x_op_zero: cross cp_op, cp_z {
        // an unused code always gives 0
        ignore_bins unused_nz = binsof(cp_op.unused) && binsof(cp_z) intersect {0};
      }
    endgroup

    // overflow / carry of ADD and SUB (signed overflow, unsigned carry or borrow)
    covergroup cg_arith with function sample(bit [3:0] c, bit ovf, bit cy);
      option.per_instance = 1;
      cp_op:  coverpoint c { bins add = {0}; bins sub = {1}; }
      cp_ovf: coverpoint ovf;
      cp_cy:  coverpoint cy;
      x_all:  cross cp_op, cp_ovf, cp_cy;
    endgroup

    // shifts: amount 0 / 1 / 31 / other x sign of a; amount register with upper bits set
    covergroup cg_shift with function sample(bit [3:0] c, bit [4:0] sh, bit neg, bit upper);
      option.per_instance = 1;
      cp_op:  coverpoint c { bins sll = {4}; bins sra = {8}; bins srl = {9}; }
      cp_amt: coverpoint sh { bins zero = {0}; bins one = {1}; bins mid = {[2:30]}; bins max = {31}; }
      cp_neg: coverpoint neg;
      cp_up:  coverpoint upper;
      x_op_amt_neg: cross cp_op, cp_amt, cp_neg;
      x_op_up:      cross cp_op, cp_up;
    endgroup

    // signed / unsigned relation of the operands (what the flags report)
    covergroup cg_rel with function sample(rel_e r, bit [3:0] c);
      option.per_instance = 1;
      cp_rel: coverpoint r;
      cp_op:  coverpoint c { bins sub = {1}; bins slt = {5}; bins sltu = {6}; }
      x_rel_op: cross cp_rel, cp_op;
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_ops   = new();
      cg_arith = new();
      cg_shift = new();
      cg_rel   = new();
    endfunction

    function void write(alu_item t);
      bit [32:0] s;
      if (!t.valid) return;
      cg_ops.sample(t.ctrl, vcls(t.a), vcls(t.b), t.out == 32'd0);
      if (t.ctrl == 4'd0) begin
        s = {1'b0, t.a} + {1'b0, t.b};
        cg_arith.sample(0, (t.a[31] == t.b[31]) && (s[31] != t.a[31]), s[32]);
      end
      if (t.ctrl == 4'd1) begin
        s = {1'b0, t.a} - {1'b0, t.b};
        cg_arith.sample(1, (t.a[31] != t.b[31]) && (s[31] != t.a[31]), s[32]);
      end
      if (t.ctrl inside {4'd4, 4'd8, 4'd9})
        cg_shift.sample(t.ctrl, t.b[4:0], t.a[31], t.b[31:5] != 27'd0);
      cg_rel.sample(rel(t.a, t.b), t.ctrl);
    endfunction

    function void report_phase(uvm_phase phase);
      `uvm_info("COVERAGE", $sformatf("alu: ops %.1f%%  arith %.1f%%  shift %.1f%%  rel %.1f%%",
                cg_ops.get_inst_coverage(), cg_arith.get_inst_coverage(),
                cg_shift.get_inst_coverage(), cg_rel.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  class alu_base_seq extends uvm_sequence #(alu_item);
    `uvm_object_utils(alu_base_seq)
    function new(string name = "alu_base_seq");
      super.new(name);
    endfunction
    task send(bit [31:0] a, bit [31:0] b, bit [3:0] c);
      alu_item t = alu_item::type_id::create("t");
      start_item(t);
      t.a = a; t.b = b; t.ctrl = c;
      finish_item(t);
    endtask
  endclass

  // every control code x every operand-class pair (16 x 49)
  class alu_corner_seq extends alu_base_seq;
    `uvm_object_utils(alu_corner_seq)
    function new(string name = "alu_corner_seq");
      super.new(name);
    endfunction
    task body();
      for (int c = 0; c < 16; c++)
        for (int x = 0; x < 7; x++)
          for (int y = 0; y < 7; y++)
            send(vcls_value(vcls_e'(x)), vcls_value(vcls_e'(y)), c);
    endtask
  endclass

  // shift amounts, signs, upper bits of the amount register; ADD/SUB overflow and carry
  class alu_shift_arith_seq extends alu_base_seq;
    `uvm_object_utils(alu_shift_arith_seq)
    function new(string name = "alu_shift_arith_seq");
      super.new(name);
    endfunction
    task body();
      bit [3:0]  ops[3] = '{4'd4, 4'd8, 4'd9};
      bit [4:0]  amts[4] = '{5'd0, 5'd1, 5'd17, 5'd31};
      bit [31:0] a, b;
      foreach (ops[i])
        foreach (amts[j])
          for (int neg = 0; neg < 2; neg++)
            for (int up = 0; up < 2; up++) begin
              bit [26:0] u;
              u = $urandom_range(32'h07FF_FFFF, 1);
              a = $urandom(); a[31] = neg[0];
              b = up ? {u, amts[j]} : {27'd0, amts[j]};
              send(a, b, ops[i]);
            end
      // ADD: none / overflow / carry / both
      send(32'h0000_0001, 32'h0000_0002, 0);
      send(32'h7FFF_FFFF, 32'h0000_0001, 0);
      send(32'hFFFF_FFFF, 32'h0000_0001, 0);
      send(32'h8000_0000, 32'h8000_0000, 0);
      // SUB: none / overflow / borrow / both
      send(32'h0000_0005, 32'h0000_0003, 1);
      send(32'h7FFF_FFFF, 32'hFFFF_FFFF, 1);
      send(32'h0000_0000, 32'h0000_0001, 1);
      send(32'h8000_0000, 32'h0000_0001, 1);
      send(32'h0000_0000, 32'h8000_0000, 1);
      // each signed / unsigned relation for SUB, SLT, SLTU
      for (int r = 0; r < 5; r++)
        for (int k = 0; k < 3; k++) begin
          bit [3:0] c;
          c = (k == 0) ? 4'd1 : (k == 1) ? 4'd5 : 4'd6;
          rel_pair(rel_e'(r), a, b);
          send(a, b, c);
        end
    endtask
  endclass

  class alu_rand_seq extends alu_base_seq;
    `uvm_object_utils(alu_rand_seq)
    int unsigned n = 3000;
    function new(string name = "alu_rand_seq");
      super.new(name);
    endfunction
    task body();
      alu_item t;
      repeat (n) begin
        t = alu_item::type_id::create("t");
        start_item(t);
        if (!t.randomize() with {
              a dist {32'h0 := 2, 32'h1 := 2, 32'hFFFF_FFFF := 2, 32'h7FFF_FFFF := 2,
                      32'h8000_0000 := 2, [32'h2 : 32'hFFFF_FFFE] :/ 90};
              b dist {32'h0 := 2, 32'h1 := 2, 32'hFFFF_FFFF := 2, 32'h7FFF_FFFF := 2,
                      32'h8000_0000 := 2, [32'h2 : 32'hFFFF_FFFE] :/ 90}; })
          `uvm_error("RAND", "alu_item randomize failed")
        finish_item(t);
      end
    endtask
  endclass

  typedef unit_env #(alu_item, virtual alu_if, alu_sb, alu_coverage) alu_env_t;

  class alu_test extends unit_test_base #(alu_env_t, alu_item);
    `uvm_component_utils(alu_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task body();
      alu_corner_seq      s1 = alu_corner_seq::type_id::create("s1");
      alu_shift_arith_seq s2 = alu_shift_arith_seq::type_id::create("s2");
      alu_rand_seq        s3 = alu_rand_seq::type_id::create("s3");
      s1.start(env.agent.sqr);
      s2.start(env.agent.sqr);
      s3.start(env.agent.sqr);
    endtask
  endclass
endpackage

module alu_tb;
  import uvm_pkg::*;
  import alu_pkg::*;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  alu_if vif (clk);
  alu #(.WIDTH(32)) dut (
    .a(vif.a), .b(vif.b), .alu_ctrl(vif.alu_ctrl),
    .alu_out(vif.alu_out), .zero(vif.zero), .less(vif.less), .less_u(vif.less_u));
  initial begin
    vif.a = '0; vif.b = '0; vif.alu_ctrl = '0;
    uvm_config_db #(virtual alu_if)::set(null, "*", "vif", vif);
    run_test("alu_test");
  end
endmodule
