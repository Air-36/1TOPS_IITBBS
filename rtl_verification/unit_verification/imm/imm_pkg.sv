// =============================================================================
// imm unit bench (source/components/imm_extend.v)
//
// Reference: the RV32I immediate formats (unprivileged spec, figure "types of immediate"):
//   ImmSrc 00 I: sext(inst[31:20])
//   ImmSrc 01 S: sext({inst[31:25], inst[11:7]})
//   ImmSrc 10 B: sext({inst[31], inst[7], inst[30:25], inst[11:8], 1'b0})
//   ImmSrc 11 J: sext({inst[31], inst[19:12], inst[20], inst[30:21], 1'b0})
// (U-type immediates bypass this unit: datapath uses InstrE[31:12] directly.)
// Stimulus: every format x value class (0, smallest positive, largest positive, most
// negative, -1 / -2, other), a walking one over every instruction bit 7..31 per format,
// and random words.
// =============================================================================
`timescale 1ns/1ps
interface imm_if (input logic clk);
  logic [31:7] instr;
  logic [ 1:0] immsrc;
  logic [31:0] immext;
  clocking dcb @(posedge clk);
    default output #1;
    output instr, immsrc;
  endclocking
  clocking mcb @(posedge clk);
    default input #1step;
    input instr, immsrc, immext;
  endclocking
endinterface

package imm_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import unit_base_pkg::*;

  typedef enum int {IC_ZERO, IC_MINPOS, IC_MAXPOS, IC_MINNEG, IC_MINUS, IC_POS, IC_NEG} immcls_e;

  // spec immediate of a full instruction word
  function automatic bit [31:0] spec_imm(bit [31:0] i, bit [1:0] t);
    case (t)
      2'd0: return {{20{i[31]}}, i[31:20]};
      2'd1: return {{20{i[31]}}, i[31:25], i[11:7]};
      2'd2: return {{19{i[31]}}, i[31], i[7], i[30:25], i[11:8], 1'b0};
      default: return {{11{i[31]}}, i[31], i[19:12], i[20], i[30:21], 1'b0};
    endcase
  endfunction

  // instruction bits [31:7] that carry immediate v in format t (other bits random)
  function automatic bit [31:0] place_imm(bit [31:0] v, bit [1:0] t);
    bit [31:0] i = $urandom();
    case (t)
      2'd0: i[31:20] = v[11:0];
      2'd1: begin i[31:25] = v[11:5]; i[11:7] = v[4:0]; end
      2'd2: begin i[31] = v[12]; i[7] = v[11]; i[30:25] = v[10:5]; i[11:8] = v[4:1]; end
      default: begin i[31] = v[20]; i[19:12] = v[19:12]; i[20] = v[11]; i[30:21] = v[10:1]; end
    endcase
    return i;
  endfunction

  // value classes per format (B / J offsets are even)
  function automatic immcls_e imm_cls(bit [31:0] v, bit [1:0] t);
    bit [31:0] maxpos, minneg, minpos, minus;
    case (t)
      2'd0, 2'd1: begin maxpos = 32'd2047;    minneg = -32'sd2048;    minpos = 1; minus = -32'sd1; end
      2'd2:       begin maxpos = 32'd4094;    minneg = -32'sd4096;    minpos = 2; minus = -32'sd2; end
      default:    begin maxpos = 32'd1048574; minneg = -32'sd1048576; minpos = 2; minus = -32'sd2; end
    endcase
    if (v == 0)      return IC_ZERO;
    if (v == minpos) return IC_MINPOS;
    if (v == maxpos) return IC_MAXPOS;
    if (v == minneg) return IC_MINNEG;
    if (v == minus)  return IC_MINUS;
    return v[31] ? IC_NEG : IC_POS;
  endfunction

  function automatic bit [31:0] cls_value(immcls_e c, bit [1:0] t);
    bit [31:0] maxpos, minneg, minpos, minus, r;
    int        bits;
    case (t)
      2'd0, 2'd1: begin maxpos = 32'd2047;    minneg = -32'sd2048;    minpos = 1; minus = -32'sd1; bits = 12; end
      2'd2:       begin maxpos = 32'd4094;    minneg = -32'sd4096;    minpos = 2; minus = -32'sd2; bits = 13; end
      default:    begin maxpos = 32'd1048574; minneg = -32'sd1048576; minpos = 2; minus = -32'sd2; bits = 21; end
    endcase
    case (c)
      IC_ZERO:   return 0;
      IC_MINPOS: return minpos;
      IC_MAXPOS: return maxpos;
      IC_MINNEG: return minneg;
      IC_MINUS:  return minus;
      IC_POS:    begin r = (maxpos >> 1) + ((t >= 2) ? 2 : 1); return r; end
      default:   begin r = minneg + ((t >= 2) ? 32'd6 : 32'd3);  return r; end
    endcase
  endfunction

  class imm_item extends unit_item #(virtual imm_if);
    rand bit [31:0] instr;
    rand bit [ 1:0] immsrc;
    bit [31:0] immext;
    `uvm_object_utils(imm_item)
    function new(string name = "imm_item");
      super.new(name);
    endfunction
    virtual task drive(virtual imm_if vif);
      @(vif.dcb);
      vif.dcb.instr  <= instr[31:7];
      vif.dcb.immsrc <= immsrc;
    endtask
    virtual task sample(virtual imm_if vif);
      @(vif.mcb);
      instr  = {vif.mcb.instr, 7'b0};
      immsrc = vif.mcb.immsrc;
      immext = vif.mcb.immext;
      valid  = !$isunknown({vif.mcb.instr, vif.mcb.immsrc});
    endtask
  endclass

  class imm_sb extends unit_scoreboard #(imm_item);
    `uvm_component_utils(imm_sb)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void check_item(imm_item t);
      if (!t.valid) return;
      void'(expect_eq("immext", t.immext, spec_imm(t.instr, t.immsrc),
                      $sformatf("instr=%08h immsrc=%0d", t.instr, t.immsrc)));
    endfunction
  endclass

  class imm_coverage extends uvm_subscriber #(imm_item);
    `uvm_component_utils(imm_coverage)
    covergroup cg_val with function sample(bit [1:0] t, immcls_e c);
      option.per_instance = 1;
      cp_t: coverpoint t { bins i = {0}; bins s = {1}; bins b = {2}; bins j = {3}; }
      cp_c: coverpoint c;
      x_t_c: cross cp_t, cp_c;
    endgroup
    // a single instruction bit set (walking one): every bit 7..31 in every format, so each
    // bit is shown to land in its immediate position (or nowhere)
    covergroup cg_walk with function sample(bit [1:0] t, int pos);
      option.per_instance = 1;
      cp_t: coverpoint t { bins i = {0}; bins s = {1}; bins b = {2}; bins j = {3}; }
      cp_pos: coverpoint pos { bins p[] = {[7:31]}; }
      x_t_pos: cross cp_t, cp_pos;
    endgroup
    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_val = new();
      cg_walk = new();
    endfunction
    function void write(imm_item t);
      bit [31:7] f;
      if (!t.valid) return;
      cg_val.sample(t.immsrc, imm_cls(spec_imm(t.instr, t.immsrc), t.immsrc));
      f = t.instr[31:7];
      if (f != 0 && (f & (f - 1)) == 0)
        for (int p = 7; p < 32; p++)
          if (t.instr[p]) cg_walk.sample(t.immsrc, p);
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("COVERAGE", $sformatf("imm: values %.1f%%  walking-one %.1f%%",
                cg_val.get_inst_coverage(), cg_walk.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  class imm_seq extends uvm_sequence #(imm_item);
    `uvm_object_utils(imm_seq)
    int unsigned n_rand = 2000;
    function new(string name = "imm_seq");
      super.new(name);
    endfunction
    task send(bit [31:0] i, bit [1:0] t);
      imm_item x = imm_item::type_id::create("x");
      start_item(x);
      x.instr = i; x.immsrc = t;
      finish_item(x);
    endtask
    task body();
      for (int t = 0; t < 4; t++) begin
        for (int c = 0; c < 7; c++)
          repeat (2) send(place_imm(cls_value(immcls_e'(c), t), t), t);
        for (int p = 7; p < 32; p++) send(32'h1 << p, t);
        send(32'h0, t);
        send(32'hFFFF_FF80, t);
      end
      repeat (n_rand) begin
        imm_item x = imm_item::type_id::create("x");
        start_item(x);
        if (!x.randomize()) `uvm_error("RAND", "imm_item randomize failed")
        finish_item(x);
      end
    endtask
  endclass

  typedef unit_env #(imm_item, virtual imm_if, imm_sb, imm_coverage) imm_env_t;

  class imm_test extends unit_test_base #(imm_env_t, imm_item);
    `uvm_component_utils(imm_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task body();
      imm_seq s = imm_seq::type_id::create("s");
      s.start(env.agent.sqr);
    endtask
  endclass
endpackage

module imm_tb;
  import uvm_pkg::*;
  import imm_pkg::*;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  imm_if vif (clk);
  imm_extend dut (.instr(vif.instr), .immsrc(vif.immsrc), .immext(vif.immext));
  initial begin
    vif.instr = '0; vif.immsrc = '0;
    uvm_config_db #(virtual imm_if)::set(null, "*", "vif", vif);
    run_test("imm_test");
  end
endmodule
