// =============================================================================
// unit_base_pkg - shared UVM building blocks of the core unit benches
//
// Every unit bench (unit_verification/<unit>/) has the same shape:
//
//   <unit>_item       extends unit_item #(virtual <unit>_if)
//                     drive(vif)  : applies one cycle of stimulus (clocking block dcb)
//                     sample(vif) : waits for the next sample point and records inputs and
//                                   outputs (clocking block mcb, input #1step)
//   <unit>_sb         extends unit_scoreboard #(<unit>_item)   reference model + checks
//   <unit>_coverage   extends uvm_subscriber #(<unit>_item)    functional coverage
//   <unit>_*_seq      sequences (directed sweeps + constrained random)
//   <unit>_test       extends unit_test_base                   runs the sequences
//
// Timing (all benches, 10 ns clock): stimulus is applied 1 ns after a rising edge (dcb), the
// monitor samples every rising edge (mcb, #1step), so one sample holds the inputs applied in
// the cycle that ends at that edge, the combinational outputs they produce, and the
// registered outputs as they were during that cycle. Sequential references therefore
// check first and update their state second.
//
// The reference models are written from the specifications (RISC-V unprivileged and
// privileged specs, AMBA 3 AHB-Lite) and the documented micro-architecture contract of
// each block, not copied from the RTL equations.
// =============================================================================
`ifndef UNIT_BASE_PKG_SV
`define UNIT_BASE_PKG_SV
package unit_base_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // ---------------------------------------------------------------------------
  // item: knows how to drive and sample its own interface
  // ---------------------------------------------------------------------------
  virtual class unit_item #(type VIF = int) extends uvm_sequence_item;
    // 1 when the sample holds defined inputs (the scoreboard and coverage skip the rest)
    bit valid = 1'b1;
    function new(string name = "unit_item");
      super.new(name);
    endfunction
    pure virtual task drive(VIF vif);
    pure virtual task sample(VIF vif);
  endclass

  // ---------------------------------------------------------------------------
  // driver / monitor / agent (parameterised by item and virtual interface type)
  // ---------------------------------------------------------------------------
  class unit_driver #(type REQ = uvm_sequence_item, type VIF = int) extends uvm_driver #(REQ);
    typedef unit_driver #(REQ, VIF) this_t;
    `uvm_component_param_utils(this_t)
    VIF vif;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db #(VIF)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", "virtual interface 'vif' not set")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        seq_item_port.get_next_item(req);
        req.drive(vif);
        seq_item_port.item_done();
      end
    endtask
  endclass

  class unit_monitor #(type REQ = uvm_sequence_item, type VIF = int) extends uvm_monitor;
    typedef unit_monitor #(REQ, VIF) this_t;
    `uvm_component_param_utils(this_t)
    VIF vif;
    uvm_analysis_port #(REQ) ap;
    int unsigned n_samples;
    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      if (!uvm_config_db #(VIF)::get(this, "", "vif", vif))
        `uvm_fatal("NOVIF", "virtual interface 'vif' not set")
    endfunction
    task run_phase(uvm_phase phase);
      REQ t;
      forever begin
        t = REQ::type_id::create("t");
        t.sample(vif);
        n_samples++;
        ap.write(t);
      end
    endtask
  endclass

  class unit_agent #(type REQ = uvm_sequence_item, type VIF = int) extends uvm_agent;
    typedef unit_agent #(REQ, VIF) this_t;
    `uvm_component_param_utils(this_t)
    uvm_sequencer #(REQ)    sqr;
    unit_driver  #(REQ, VIF) drv;
    unit_monitor #(REQ, VIF) mon;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      sqr = uvm_sequencer #(REQ)::type_id::create("sqr", this);
      drv = unit_driver #(REQ, VIF)::type_id::create("drv", this);
      mon = unit_monitor #(REQ, VIF)::type_id::create("mon", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  // scoreboard base: check counting, error limit, end-of-test verdict
  // ---------------------------------------------------------------------------
  class unit_scoreboard #(type T = uvm_sequence_item) extends uvm_scoreboard;
    typedef unit_scoreboard #(T) this_t;
    `uvm_component_param_utils(this_t)
    uvm_analysis_imp #(T, this_t) analysis_export;
    int unsigned n_samples, n_checks, n_errors;
    int unsigned max_errors = 30;      // detailed messages printed, the count keeps going
    function new(string name, uvm_component parent);
      super.new(name, parent);
      analysis_export = new("analysis_export", this);
    endfunction
    function void write(T t);
      n_samples++;
      check_item(t);
    endfunction
    // implemented by each unit (not 'check': uvm_component::check() exists in UVM 1.1)
    virtual function void check_item(T t);
    endfunction
    // compare helper (up to 64 bits); returns 1 on a match
    function bit expect_eq(string what, logic [63:0] act, logic [63:0] exp, string ctx = "");
      n_checks++;
      if (act !== exp) begin
        n_errors++;
        if (n_errors <= max_errors)
          `uvm_error("MISMATCH", $sformatf("%s: got 0x%0h, expected 0x%0h  %s", what, act, exp, ctx))
        return 1'b0;
      end
      return 1'b1;
    endfunction
    // property helper
    function bit expect_true(string what, bit cond, string ctx = "");
      n_checks++;
      if (!cond) begin
        n_errors++;
        if (n_errors <= max_errors)
          `uvm_error("CHECK", $sformatf("%s  %s", what, ctx))
        return 1'b0;
      end
      return 1'b1;
    endfunction
    function void report_phase(uvm_phase phase);
      super.report_phase(phase);
      `uvm_info("SB_SUMMARY", $sformatf("%s: samples %0d, checks %0d, errors %0d",
                get_full_name(), n_samples, n_checks, n_errors), UVM_NONE)
      if (n_checks == 0)
        `uvm_error("SB_EMPTY", "the scoreboard made no checks (stimulus or monitor broken)")
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  // environment: agent + scoreboard + coverage
  // ---------------------------------------------------------------------------
  class unit_env #(type REQ = uvm_sequence_item, type VIF = int,
                   type SB = uvm_component, type COV = uvm_component) extends uvm_env;
    typedef unit_env #(REQ, VIF, SB, COV) this_t;
    `uvm_component_param_utils(this_t)
    unit_agent #(REQ, VIF) agent;
    SB  sb;
    COV cov;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      agent = unit_agent #(REQ, VIF)::type_id::create("agent", this);
      sb    = SB::type_id::create("sb", this);
      cov   = COV::type_id::create("cov", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      agent.mon.ap.connect(sb.analysis_export);
      agent.mon.ap.connect(cov.analysis_export);
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  // test base: builds the env, runs body() under an objection, drains a few cycles
  // ---------------------------------------------------------------------------
  class unit_test_base #(type ENV = uvm_env, type REQ = uvm_sequence_item) extends uvm_test;
    typedef unit_test_base #(ENV, REQ) this_t;
    `uvm_component_param_utils(this_t)
    ENV env;
    time drain = 50ns;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      env = ENV::type_id::create("env", this);
    endfunction
    // implemented by each test: start sequences on env.agent.sqr
    virtual task body();
    endtask
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      body();
      #(drain);
      phase.drop_objection(this);
    endtask
    function void report_phase(uvm_phase phase);
      uvm_report_server rs = uvm_report_server::get_server();
      super.report_phase(phase);
      if (rs.get_severity_count(UVM_ERROR) == 0 && rs.get_severity_count(UVM_FATAL) == 0)
        `uvm_info("TEST_RESULT", $sformatf("%s PASSED", get_type_name()), UVM_NONE)
      else
        `uvm_info("TEST_RESULT", $sformatf("%s FAILED", get_type_name()), UVM_NONE)
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  // helpers shared by the sequences
  // ---------------------------------------------------------------------------
  // 32-bit operand corner classes (same classes as coverage/fcov/cov_pkg vclass)
  typedef enum int {VC_ZERO, VC_ONE, VC_ALL1, VC_MAXPOS, VC_MINNEG, VC_POS, VC_NEG} vcls_e;

  function automatic vcls_e vcls(logic [31:0] v);
    if (v == 32'h0000_0000) return VC_ZERO;
    if (v == 32'h0000_0001) return VC_ONE;
    if (v == 32'hFFFF_FFFF) return VC_ALL1;
    if (v == 32'h7FFF_FFFF) return VC_MAXPOS;
    if (v == 32'h8000_0000) return VC_MINNEG;
    return v[31] ? VC_NEG : VC_POS;
  endfunction

  // a value of a given class (random inside POS / NEG)
  function automatic logic [31:0] vcls_value(vcls_e c);
    logic [31:0] r;
    case (c)
      VC_ZERO:   return 32'h0000_0000;
      VC_ONE:    return 32'h0000_0001;
      VC_ALL1:   return 32'hFFFF_FFFF;
      VC_MAXPOS: return 32'h7FFF_FFFF;
      VC_MINNEG: return 32'h8000_0000;
      VC_POS: begin
        r = $urandom();
        r[31] = 1'b0;
        if (r == 32'h0 || r == 32'h1 || r == 32'h7FFF_FFFF) r = 32'h1234_5678;
        return r;
      end
      default: begin
        r = $urandom();
        r[31] = 1'b1;
        if (r == 32'hFFFF_FFFF || r == 32'h8000_0000) r = 32'h9876_5432;
        return r;
      end
    endcase
  endfunction

  // relation of two 32-bit operands as seen by signed and unsigned compares
  typedef enum int {REL_EQ, REL_LT_BOTH, REL_LT_S_ONLY, REL_LT_U_ONLY, REL_GT_BOTH} rel_e;
  function automatic rel_e rel(logic [31:0] a, logic [31:0] b);
    bit ls, lu;
    if (a == b) return REL_EQ;
    ls = ($signed(a) < $signed(b));
    lu = (a < b);
    if (ls && lu)  return REL_LT_BOTH;
    if (ls)        return REL_LT_S_ONLY;
    if (lu)        return REL_LT_U_ONLY;
    return REL_GT_BOTH;
  endfunction
  // an operand pair in a given relation
  function automatic void rel_pair(rel_e r, output logic [31:0] a, output logic [31:0] b);
    logic [31:0] x, y;
    x = $urandom(); y = $urandom();
    case (r)
      REL_EQ:        begin a = x; b = x; end
      REL_LT_BOTH:   begin x[31] = y[31]; if (x == y) y = y ^ 32'h1;
                           if (x < y) begin a = x; b = y; end else begin a = y; b = x; end end
      REL_LT_S_ONLY: begin x[31] = 1'b1; y[31] = 1'b0; a = x; b = y; end   // a < 0 <= b
      REL_LT_U_ONLY: begin x[31] = 1'b0; y[31] = 1'b1; a = x; b = y; end   // a >= 0 > b
      default:       begin x[31] = y[31]; if (x == y) y = y ^ 32'h1;
                           if (x > y) begin a = x; b = y; end else begin a = y; b = x; end end
    endcase
  endfunction

endpackage
`endif
