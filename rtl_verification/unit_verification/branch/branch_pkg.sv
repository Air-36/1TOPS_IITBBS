// =============================================================================
// branch unit bench (source/components/branching_unit.v)
//
// Two instances are checked in every cycle:
//   dut_d  branching_unit alone, flags driven directly (all 8 x 8 funct3 x flag patterns)
//   dut_c  branching_unit fed by an alu computing SUB (as in the core: branches use
//          ALUOp 01), operands a / b driven: checked against the RV32I branch conditions
//          BEQ/BNE/BLT/BGE/BLTU/BGEU on the operands themselves; funct3 010/011 never branch
// =============================================================================
`timescale 1ns/1ps
interface branch_if (input logic clk);
  logic [2:0]  funct3;
  logic        zero, less, less_u;      // direct flags (dut_d)
  logic        br_d;
  logic [31:0] a, b;                    // operands (dut_c)
  logic        br_c;
  clocking dcb @(posedge clk);
    default output #1;
    output funct3, zero, less, less_u, a, b;
  endclocking
  clocking mcb @(posedge clk);
    default input #1step;
    input funct3, zero, less, less_u, br_d, a, b, br_c;
  endclocking
endinterface

package branch_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import unit_base_pkg::*;

  class branch_item extends unit_item #(virtual branch_if);
    rand bit [2:0]  f3;
    rand bit [2:0]  flags;        // {zero, less, less_u}
    rand bit [31:0] a, b;
    bit br_d, br_c;
    `uvm_object_utils(branch_item)
    function new(string name = "branch_item");
      super.new(name);
    endfunction
    virtual task drive(virtual branch_if vif);
      @(vif.dcb);
      vif.dcb.funct3 <= f3;
      vif.dcb.zero   <= flags[2];
      vif.dcb.less   <= flags[1];
      vif.dcb.less_u <= flags[0];
      vif.dcb.a <= a;
      vif.dcb.b <= b;
    endtask
    virtual task sample(virtual branch_if vif);
      @(vif.mcb);
      f3 = vif.mcb.funct3;
      flags = {vif.mcb.zero, vif.mcb.less, vif.mcb.less_u};
      a = vif.mcb.a; b = vif.mcb.b;
      br_d = vif.mcb.br_d; br_c = vif.mcb.br_c;
      valid = !$isunknown({f3, flags, a, b});
    endtask
  endclass

  class branch_sb extends unit_scoreboard #(branch_item);
    `uvm_component_utils(branch_sb)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    // RV32I branch conditions on the operands
    static function bit spec_taken(bit [2:0] f3, bit [31:0] a, bit [31:0] b);
      case (f3)
        3'b000: return a == b;
        3'b001: return a != b;
        3'b100: return $signed(a) <  $signed(b);
        3'b101: return $signed(a) >= $signed(b);
        3'b110: return a <  b;
        3'b111: return a >= b;
        default: return 1'b0;      // reserved encodings are illegal: never branch
      endcase
    endfunction
    // the flag contract of the branch unit (flags of a SUB: zero = equal)
    static function bit flag_taken(bit [2:0] f3, bit z, bit l, bit lu);
      case (f3)
        3'b000: return z;
        3'b001: return !z;
        3'b100: return l;
        3'b101: return !l;
        3'b110: return lu;
        3'b111: return !lu;
        default: return 1'b0;
      endcase
    endfunction
    virtual function void check_item(branch_item t);
      if (!t.valid) return;
      void'(expect_eq("branch (flags)", t.br_d, flag_taken(t.f3, t.flags[2], t.flags[1], t.flags[0]),
                      $sformatf("f3=%b flags=%b", t.f3, t.flags)));
      void'(expect_eq("branch (alu-fed)", t.br_c, spec_taken(t.f3, t.a, t.b),
                      $sformatf("f3=%b a=%08h b=%08h", t.f3, t.a, t.b)));
    endfunction
  endclass

  class branch_coverage extends uvm_subscriber #(branch_item);
    `uvm_component_utils(branch_coverage)
    covergroup cg_flags with function sample(bit [2:0] f3, bit [2:0] flags);
      option.per_instance = 1;
      cp_f3: coverpoint f3 { bins f[] = {[0:7]}; }
      cp_fl: coverpoint flags { bins f[] = {[0:7]}; }
      x_f3_fl: cross cp_f3, cp_fl;                          // exhaustive 64
    endgroup
    covergroup cg_ops with function sample(bit [2:0] f3, rel_e r, bit taken);
      option.per_instance = 1;
      cp_f3: coverpoint f3 { bins beq = {0}; bins bne = {1}; bins blt = {4}; bins bge = {5};
                             bins bltu = {6}; bins bgeu = {7}; bins rsvd[] = {2, 3}; }
      cp_rel: coverpoint r;
      cp_taken: coverpoint taken;
      x_f3_rel: cross cp_f3, cp_rel;
      x_f3_taken: cross cp_f3, cp_taken { ignore_bins rsvd_taken = binsof(cp_f3.rsvd) && binsof(cp_taken) intersect {1}; }
    endgroup
    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_flags = new();
      cg_ops = new();
    endfunction
    function void write(branch_item t);
      if (!t.valid) return;
      cg_flags.sample(t.f3, t.flags);
      cg_ops.sample(t.f3, rel(t.a, t.b), t.br_c);
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("COVERAGE", $sformatf("branch: flags %.1f%%  ops %.1f%%",
                cg_flags.get_inst_coverage(), cg_ops.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  class branch_seq extends uvm_sequence #(branch_item);
    `uvm_object_utils(branch_seq)
    int unsigned n_rand = 1000;
    function new(string name = "branch_seq");
      super.new(name);
    endfunction
    task body();
      branch_item t;
      bit [31:0] a, b;
      // exhaustive: funct3 x flags x operand relation
      for (int f = 0; f < 8; f++)
        for (int fl = 0; fl < 8; fl++)
          for (int r = 0; r < 5; r++) begin
            t = branch_item::type_id::create("t");
            start_item(t);
            rel_pair(rel_e'(r), a, b);
            t.f3 = f; t.flags = fl; t.a = a; t.b = b;
            finish_item(t);
          end
      repeat (n_rand) begin
        t = branch_item::type_id::create("t");
        start_item(t);
        if (!t.randomize() with { a[31:8] dist {24'h0 := 1, 24'hFFFFFF := 1, [24'h1:24'hFFFFFE] :/ 3};
                                  (b == a) dist {1 := 1, 0 := 3}; })
          `uvm_error("RAND", "branch_item randomize failed")
        finish_item(t);
      end
    endtask
  endclass

  typedef unit_env #(branch_item, virtual branch_if, branch_sb, branch_coverage) branch_env_t;

  class branch_test extends unit_test_base #(branch_env_t, branch_item);
    `uvm_component_utils(branch_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task body();
      branch_seq s = branch_seq::type_id::create("s");
      s.start(env.agent.sqr);
    endtask
  endclass
endpackage

module branch_tb;
  import uvm_pkg::*;
  import branch_pkg::*;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  branch_if vif (clk);
  wire [31:0] diff;
  wire        z_c, l_c, lu_c;
  branching_unit dut_d (.funct3(vif.funct3), .Zero(vif.zero), .Less(vif.less), .LessU(vif.less_u),
                        .Branch(vif.br_d));
  alu #(.WIDTH(32)) alu_c (.a(vif.a), .b(vif.b), .alu_ctrl(4'b0001), .alu_out(diff),
                           .zero(z_c), .less(l_c), .less_u(lu_c));
  branching_unit dut_c (.funct3(vif.funct3), .Zero(z_c), .Less(l_c), .LessU(lu_c), .Branch(vif.br_c));
  initial begin
    vif.funct3 = '0; vif.zero = 1'b0; vif.less = 1'b0; vif.less_u = 1'b0; vif.a = '0; vif.b = '0;
    uvm_config_db #(virtual branch_if)::set(null, "*", "vif", vif);
    run_test("branch_test");
  end
endmodule
