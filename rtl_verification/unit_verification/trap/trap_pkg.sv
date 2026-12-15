// =============================================================================
// trap unit bench (source/components/trap_unit.v)
//
// Reference (RISC-V privileged spec, machine mode; priorities as documented in trap_unit.v,
// which follow spec table 3.7 for the causes this core raises):
//   interrupt  MIE & (mip & mie & {MEIP, MTIP, MSIP}) != 0 & TrapAllowedM; it is taken
//              before any exception of the same instruction; priority MEI > MSI > MTI;
//              mtval = 0; mcause bit 31 = 1
//   exception  sources gated by TrapAllowedM, access faults 5/7 by LSUFaultAllowedM;
//              priority 1 > 0 > 2 > 3 > 11 > 6 > 4 > 7 > 5; mtval: 1 PC, 0 target,
//              2 instruction word, 3 PC, 11 zero, 4/5/6/7 data address
//   vector     mtvec MODE 1 (vectored): interrupts to BASE + 4 * cause, exceptions to BASE;
//              MODE 0 and the reserved MODEs 2 / 3 (finding F-2): BASE
// =============================================================================
`timescale 1ns/1ps
interface trap_if (input logic clk);
  logic        IllegalInstrM, BreakpointFaultM, EcallFaultM, InstrMisalignedM;
  logic [31:0] MisalignTargetM, PCM, InstrM;
  logic        TrapAllowedM, InstrAccessFaultM, LoadAccessFaultM, StoreAccessFaultM, LSUFaultAllowedM;
  logic [31:0] DataAddrM;
  logic        LoadMisalignedM, StoreMisalignedM;
  logic [31:0] mstatus, mie, mip, mtvec;
  logic        TrapM, InterruptM;
  logic [31:0] TrapCauseM, TrapValM, TrapVectorM;
  clocking dcb @(posedge clk);
    default output #1;
    output IllegalInstrM, BreakpointFaultM, EcallFaultM, InstrMisalignedM, MisalignTargetM, PCM, InstrM,
           TrapAllowedM, InstrAccessFaultM, LoadAccessFaultM, StoreAccessFaultM, LSUFaultAllowedM,
           DataAddrM, LoadMisalignedM, StoreMisalignedM, mstatus, mie, mip, mtvec;
  endclocking
  clocking mcb @(posedge clk);
    default input #1step;
    input IllegalInstrM, BreakpointFaultM, EcallFaultM, InstrMisalignedM, MisalignTargetM, PCM, InstrM,
          TrapAllowedM, InstrAccessFaultM, LoadAccessFaultM, StoreAccessFaultM, LSUFaultAllowedM,
          DataAddrM, LoadMisalignedM, StoreMisalignedM, mstatus, mie, mip, mtvec,
          TrapM, InterruptM, TrapCauseM, TrapValM, TrapVectorM;
  endclocking
endinterface

package trap_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import unit_base_pkg::*;

  // exception sources in priority order (index 0 = highest)
  typedef enum int {X_IAF, X_MISJ, X_ILL, X_BRK, X_ECALL, X_SMIS, X_LMIS, X_SAF, X_LAF} xsrc_e;
  localparam int NX = 9;
  const int XCAUSE [NX] = '{1, 0, 2, 3, 11, 6, 4, 7, 5};

  class trap_item extends unit_item #(virtual trap_if);
    rand bit [NX-1:0] exc;        // bit i = source xsrc_e(i)
    rand bit          allowed, lsu_allowed;
    rand bit [31:0]   target, pc, instr, daddr;
    rand bit [ 2:0]   pend, en;   // {MEI, MTI, MSI} pending (mip) / enabled (mie)
    rand bit          mie_g;      // mstatus.MIE
    rand bit [31:0]   mtvec;
    rand bit [31:0]   noise_mip, noise_mie;   // other bits of mip / mie (must be ignored)
    bit        trapm, intm;
    bit [31:0] cause, tval, vec;
    constraint c_exc { exc dist {9'h000 := 3, [9'h001:9'h1FF] :/ 7}; }
    constraint c_noise { noise_mip dist {0 := 3, [1:32'hFFFF_FFFF] :/ 1};
                         noise_mie dist {0 := 3, [1:32'hFFFF_FFFF] :/ 1}; }
    `uvm_object_utils(trap_item)
    function new(string name = "trap_item");
      super.new(name);
    endfunction
    // noise in every bit other than MEIP/MTIP/MSIP: the unit must ignore it (R18c masks
    // mip & mie with 0x888; before R18c a noise bit set in both raised a cause-0 interrupt)
    function bit [31:0] mip_word();
      return (noise_mip & ~32'h888) | {20'd0, pend[2], 3'd0, pend[1], 3'd0, pend[0], 3'd0};
    endfunction
    function bit [31:0] mie_word();
      return (noise_mie & ~32'h888) | {20'd0, en[2], 3'd0, en[1], 3'd0, en[0], 3'd0};
    endfunction
    virtual task drive(virtual trap_if vif);
      @(vif.dcb);
      vif.dcb.InstrAccessFaultM <= exc[X_IAF]; vif.dcb.InstrMisalignedM <= exc[X_MISJ];
      vif.dcb.IllegalInstrM <= exc[X_ILL]; vif.dcb.BreakpointFaultM <= exc[X_BRK];
      vif.dcb.EcallFaultM <= exc[X_ECALL]; vif.dcb.StoreMisalignedM <= exc[X_SMIS];
      vif.dcb.LoadMisalignedM <= exc[X_LMIS]; vif.dcb.StoreAccessFaultM <= exc[X_SAF];
      vif.dcb.LoadAccessFaultM <= exc[X_LAF];
      vif.dcb.TrapAllowedM <= allowed; vif.dcb.LSUFaultAllowedM <= lsu_allowed;
      vif.dcb.MisalignTargetM <= target; vif.dcb.PCM <= pc; vif.dcb.InstrM <= instr; vif.dcb.DataAddrM <= daddr;
      vif.dcb.mstatus <= {28'd0, mie_g, 3'd0} | 32'h0000_1880;
      vif.dcb.mie <= mie_word(); vif.dcb.mip <= mip_word(); vif.dcb.mtvec <= mtvec;
    endtask
    virtual task sample(virtual trap_if vif);
      @(vif.mcb);
      exc[X_IAF] = vif.mcb.InstrAccessFaultM; exc[X_MISJ] = vif.mcb.InstrMisalignedM;
      exc[X_ILL] = vif.mcb.IllegalInstrM; exc[X_BRK] = vif.mcb.BreakpointFaultM;
      exc[X_ECALL] = vif.mcb.EcallFaultM; exc[X_SMIS] = vif.mcb.StoreMisalignedM;
      exc[X_LMIS] = vif.mcb.LoadMisalignedM; exc[X_SAF] = vif.mcb.StoreAccessFaultM;
      exc[X_LAF] = vif.mcb.LoadAccessFaultM;
      allowed = vif.mcb.TrapAllowedM; lsu_allowed = vif.mcb.LSUFaultAllowedM;
      target = vif.mcb.MisalignTargetM; pc = vif.mcb.PCM; instr = vif.mcb.InstrM; daddr = vif.mcb.DataAddrM;
      mie_g = vif.mcb.mstatus[3];
      pend = {vif.mcb.mip[11], vif.mcb.mip[7], vif.mcb.mip[3]};
      en   = {vif.mcb.mie[11], vif.mcb.mie[7], vif.mcb.mie[3]};
      noise_mip = vif.mcb.mip; noise_mie = vif.mcb.mie;
      mtvec = vif.mcb.mtvec;
      trapm = vif.mcb.TrapM; intm = vif.mcb.InterruptM;
      cause = vif.mcb.TrapCauseM; tval = vif.mcb.TrapValM; vec = vif.mcb.TrapVectorM;
      valid = !$isunknown({vif.mcb.TrapAllowedM, vif.mcb.LSUFaultAllowedM, exc, vif.mcb.mstatus,
                           vif.mcb.mie, vif.mcb.mip, vif.mcb.mtvec});
    endtask
    // ---- reference ----
    function bit [2:0] eff_pend(); return mie_g ? (pend & en) : 3'b000; endfunction
    function bit ref_int(); return allowed && (eff_pend() != 0); endfunction
    function int ref_int_cause();
      bit [2:0] p = pend & en;
      return p[2] ? 11 : p[0] ? 3 : 7;                 // MEI > MSI > MTI
    endfunction
    function bit src_active(int i);
      if (!exc[i]) return 1'b0;
      return (i == X_SAF || i == X_LAF) ? lsu_allowed : allowed;
    endfunction
    function int ref_exc_src();                        // -1: none
      for (int i = 0; i < NX; i++) if (src_active(i)) return i;
      return -1;
    endfunction
  endclass

  class trap_sb extends unit_scoreboard #(trap_item);
    `uvm_component_utils(trap_sb)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void check_item(trap_item t);
      bit        it, et;
      int        xs, c;
      bit [31:0] tv, base, vec;
      string     x;
      if (!t.valid) return;
      it = t.ref_int();
      xs = t.ref_exc_src();
      et = (xs >= 0);
      x = $sformatf("exc=%b allowed=%0b/%0b pend=%b en=%b MIE=%0b mtvec=%08h", t.exc, t.allowed, t.lsu_allowed,
                    t.pend, t.en, t.mie_g, t.mtvec);
      void'(expect_eq("TrapM", t.trapm, it || et, x));
      void'(expect_eq("InterruptM", t.intm, it, x));
      if (!(it || et)) return;
      base = {t.mtvec[31:2], 2'b00};
      if (it) begin
        c = t.ref_int_cause();
        tv = 32'd0;
        vec = (t.mtvec[1:0] == 2'b01) ? base + 4 * c : base;
      end else begin
        c = XCAUSE[xs];
        case (xs)
          X_IAF, X_BRK:  tv = t.pc;
          X_MISJ:        tv = t.target;
          X_ILL:         tv = t.instr;
          X_ECALL:       tv = 32'd0;
          default:       tv = t.daddr;
        endcase
        vec = base;
      end
      void'(expect_eq("TrapCauseM", t.cause, {it, 26'd0, c[4:0]}, x));
      void'(expect_eq("TrapValM", t.tval, tv, x));
      void'(expect_eq("TrapVectorM", t.vec, vec, x));
    endfunction
  endclass

  class trap_coverage extends uvm_subscriber #(trap_item);
    `uvm_component_utils(trap_coverage)
    // each exception source alone, allowed and blocked
    covergroup cg_single with function sample(int src, bit allowed);
      option.per_instance = 1;
      cp_src: coverpoint src { bins s[] = {[0:NX-1]}; }
      cp_al:  coverpoint allowed;
      x: cross cp_src, cp_al;
    endgroup
    // priority: the winning source x the next active one (higher x lower pairs: 36 bins)
    // pair code = winner * 9 + second (second always lower priority: 36 codes)
    covergroup cg_prio with function sample(int pair);
      option.per_instance = 1;
      cp_pair: coverpoint pair { bins p[] = {1, 2, 3, 4, 5, 6, 7, 8, 11, 12, 13, 14, 15, 16, 17, 21, 22, 23, 24, 25, 26, 31, 32, 33, 34, 35, 41, 42, 43, 44, 51, 52, 53, 61, 62, 71}; }
    endgroup
    covergroup cg_int with function sample(bit [2:0] eff, bit mie_g, bit allowed, bit with_exc, bit [1:0] mode);
      option.per_instance = 1;
      cp_eff: coverpoint eff { bins p[] = {[1:7]}; }                 // pending & enabled sets
      cp_mie: coverpoint mie_g;
      cp_al:  coverpoint allowed;
      cp_exc: coverpoint with_exc;
      cp_mode: coverpoint mode;
      x_eff_mie_al: cross cp_eff, cp_mie, cp_al;
      x_eff_exc: cross cp_eff, cp_exc;
      x_eff_mode: cross cp_eff, cp_mode;
    endgroup
    covergroup cg_mask with function sample(bit [2:0] pend, bit [2:0] en);
      option.per_instance = 1;
      cp_masked: coverpoint (pend != 0 && (pend & en) == 0) { bins pending_but_disabled = {1}; }
      cp_p_e: cross pend, en;                                         // 64 combinations
    endgroup
    covergroup cg_vec with function sample(bit [1:0] mode, bit intr);
      option.per_instance = 1;
      cp_mode: coverpoint mode;
      cp_int:  coverpoint intr;
      x: cross cp_mode, cp_int;
    endgroup
    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_single = new(); cg_prio = new(); cg_int = new(); cg_mask = new(); cg_vec = new();
    endfunction
    function void write(trap_item t);
      int w, s2;
      if (!t.valid) return;
      if ($countones(t.exc) == 1)
        for (int i = 0; i < NX; i++)
          if (t.exc[i]) cg_single.sample(i, (i == X_SAF || i == X_LAF) ? t.lsu_allowed : t.allowed);
      w = -1; s2 = -1;
      for (int i = 0; i < NX; i++)
        if (t.src_active(i)) begin
          if (w < 0) w = i;
          else if (s2 < 0) s2 = i;
        end
      if (w >= 0 && s2 >= 0 && !t.ref_int()) cg_prio.sample(w * NX + s2);
      if ((t.pend & t.en) != 0)
        cg_int.sample(t.pend & t.en, t.mie_g, t.allowed, t.ref_exc_src() >= 0, t.mtvec[1:0]);
      cg_mask.sample(t.pend, t.en);
      if (t.trapm) cg_vec.sample(t.mtvec[1:0], t.intm);
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("COVERAGE", $sformatf("trap: single %.1f%%  priority %.1f%%  interrupts %.1f%%  masks %.1f%%  vector %.1f%%",
                cg_single.get_inst_coverage(), cg_prio.get_inst_coverage(), cg_int.get_inst_coverage(),
                cg_mask.get_inst_coverage(), cg_vec.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  class trap_seq extends uvm_sequence #(trap_item);
    `uvm_object_utils(trap_seq)
    int unsigned n_rand = 5000;
    function new(string name = "trap_seq");
      super.new(name);
    endfunction
    task body();
      trap_item t;
      // every single source, allowed / blocked, with interrupts off
      for (int i = 0; i < NX; i++)
        for (int a = 0; a < 2; a++) begin
          t = trap_item::type_id::create("t");
          start_item(t);
          if (!t.randomize() with { exc == (9'b1 << i); allowed == a[0]; lsu_allowed == a[0]; mie_g == 0; })
            `uvm_error("RAND", "trap_item randomize failed")
          finish_item(t);
        end
      // every ordered pair of sources (priority)
      for (int i = 0; i < NX; i++)
        for (int j = i + 1; j < NX; j++) begin
          t = trap_item::type_id::create("t");
          start_item(t);
          if (!t.randomize() with { exc == ((9'b1 << i) | (9'b1 << j)); allowed == 1; lsu_allowed == 1; mie_g == 0; })
            `uvm_error("RAND", "trap_item randomize failed")
          finish_item(t);
        end
      // interrupts: pending x enabled x MIE x allowed x mtvec mode, with and without exceptions
      for (int p = 0; p < 8; p++)
        for (int e = 0; e < 8; e++)
          for (int g = 0; g < 2; g++)
            for (int a = 0; a < 2; a++)
              for (int m = 0; m < 4; m++) begin
                t = trap_item::type_id::create("t");
                start_item(t);
                if (!t.randomize() with { pend == p[2:0]; en == e[2:0]; mie_g == g[0]; allowed == a[0];
                                          mtvec[1:0] == m[1:0]; (m == 1) -> (exc != 0); })
                  `uvm_error("RAND", "trap_item randomize failed")
                finish_item(t);
              end
      repeat (n_rand) begin
        t = trap_item::type_id::create("t");
        start_item(t);
        if (!t.randomize()) `uvm_error("RAND", "trap_item randomize failed")
        finish_item(t);
      end
    endtask
  endclass

  typedef unit_env #(trap_item, virtual trap_if, trap_sb, trap_coverage) trap_env_t;

  class trap_test extends unit_test_base #(trap_env_t, trap_item);
    `uvm_component_utils(trap_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task body();
      trap_seq s = trap_seq::type_id::create("s");
      s.start(env.agent.sqr);
    endtask
  endclass
endpackage

module trap_tb;
  import uvm_pkg::*;
  import trap_pkg::*;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  trap_if vif (clk);
  trap_unit dut (
    .IllegalInstrM(vif.IllegalInstrM), .BreakpointFaultM(vif.BreakpointFaultM), .EcallFaultM(vif.EcallFaultM),
    .InstrMisalignedM(vif.InstrMisalignedM), .MisalignTargetM(vif.MisalignTargetM), .PCM(vif.PCM),
    .InstrM(vif.InstrM), .TrapAllowedM(vif.TrapAllowedM), .InstrAccessFaultM(vif.InstrAccessFaultM),
    .LoadAccessFaultM(vif.LoadAccessFaultM), .StoreAccessFaultM(vif.StoreAccessFaultM),
    .LSUFaultAllowedM(vif.LSUFaultAllowedM), .DataAddrM(vif.DataAddrM), .LoadMisalignedM(vif.LoadMisalignedM),
    .StoreMisalignedM(vif.StoreMisalignedM), .mstatus(vif.mstatus), .mie(vif.mie), .mip(vif.mip),
    .mtvec(vif.mtvec), .TrapM(vif.TrapM), .TrapCauseM(vif.TrapCauseM), .TrapValM(vif.TrapValM),
    .TrapVectorM(vif.TrapVectorM));
  assign vif.InterruptM = dut.InterruptM;       // internal (R12)
  initial begin
    {vif.IllegalInstrM, vif.BreakpointFaultM, vif.EcallFaultM, vif.InstrMisalignedM} = '0;
    {vif.TrapAllowedM, vif.InstrAccessFaultM, vif.LoadAccessFaultM, vif.StoreAccessFaultM} = '0;
    {vif.LSUFaultAllowedM, vif.LoadMisalignedM, vif.StoreMisalignedM} = '0;
    {vif.MisalignTargetM, vif.PCM, vif.InstrM, vif.DataAddrM} = '0;
    {vif.mstatus, vif.mie, vif.mip, vif.mtvec} = '0;
    uvm_config_db #(virtual trap_if)::set(null, "*", "vif", vif);
    run_test("trap_test");
  end
endmodule
