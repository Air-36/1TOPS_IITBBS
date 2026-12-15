// =============================================================================
// csr unit bench (source/components/csr_file.v)
//
// Reference: the machine-mode CSR set of this core (RISC-V privileged spec, the subset the
// 1TOPS core implements, docs + csr_file.v header):
//   reads   mstatus misa mie mtvec mcounteren mcountinhibit mscratch mepc mcause mtval mip
//           mvendorid marchid mimpid mhartid (0) cycle[h] time[h] (= MTIME) instret[h]
//           mcycle[h] minstret[h]; any other address reads 0 (team decision, finding F-1)
//   writes  CSRRW/RS/RC(I) on the value read (CSRReadM is set for every CSR instruction in
//           the core, so the bench keeps CSRWriteM => CSRReadM, the integration contract)
//           mstatus: MIE, MPIE, MPP (0x1888); mie: MSIE/MTIE/MEIE (0x888); mepc[1:0] = 0;
//           misa / mip / read-only addresses ignore writes
//   trap    mepc = PCM[31:2]<<2, mcause, mtval, MPIE = MIE, MIE = 0, MPP = M; has priority
//           over mret and over a CSR write in the same cycle
//   mret    MIE = MPIE, MPIE = 1, MPP = M; priority over a CSR write
//   mcycle  +1 every cycle unless mcountinhibit[0]; a write of either half replaces the count
//   minstret +1 per ValidM & !TrapM unless mcountinhibit[2]; a write replaces the count
//   mip     {MEIP, MTIP, MSIP} = the interrupt inputs
// Open findings (warned once, not errors): F-2 mtvec keeps MODE 2/3, F-3 MPP writable to
// non-M values, F-9 mcountinhibit keeps bit 1. The reference follows the RTL there.
// =============================================================================
`timescale 1ns/1ps
interface csr_if (input logic clk);
  logic        reset;
  logic [11:0] CSRAdrM;
  logic [ 2:0] Funct3M;
  logic [31:0] SrcAM;
  logic [ 4:0] uimmM;
  logic [31:0] PCM;
  logic        CSRReadM, CSRWriteM;
  logic        MTimerInt, MSwInt, MExtInt;
  logic [63:0] MTIME_CLINT;
  logic        TrapM;
  logic [31:0] TrapCauseM, TrapValM;
  logic        mretM, ValidM;
  logic [31:0] CSRReadValM, mstatus, mie, mip, mtvec, mepc, mcause_out, mtval_out, mscratch_out;
  logic [63:0] cycle_cnt_out, instret_cnt_out;
  logic [31:0] mcountinhibit;     // internal (dut.mcountinhibit), for checks and coverage
  clocking dcb @(posedge clk);
    default output #1;
    output reset, CSRAdrM, Funct3M, SrcAM, uimmM, PCM, CSRReadM, CSRWriteM, MTimerInt, MSwInt, MExtInt,
           MTIME_CLINT, TrapM, TrapCauseM, TrapValM, mretM, ValidM;
  endclocking
  clocking mcb @(posedge clk);
    default input #1step;
    input reset, CSRAdrM, Funct3M, SrcAM, uimmM, PCM, CSRReadM, CSRWriteM, MTimerInt, MSwInt, MExtInt,
          MTIME_CLINT, TrapM, TrapCauseM, TrapValM, mretM, ValidM,
          CSRReadValM, mstatus, mie, mip, mtvec, mepc, mcause_out, mtval_out, mscratch_out,
          cycle_cnt_out, instret_cnt_out, mcountinhibit;
  endclocking
endinterface

package csr_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import unit_base_pkg::*;

  // CSR addresses exercised (implemented, then unimplemented / HPM samples)
  localparam int NCSR = 31;
  const bit [11:0] CSR_LIST [NCSR] = '{
    12'h300, 12'h301, 12'h304, 12'h305, 12'h306, 12'h320, 12'h340, 12'h341, 12'h342, 12'h343, 12'h344,
    12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hC00, 12'hC80, 12'hC01, 12'hC81, 12'hC02, 12'hC82,
    12'hB00, 12'hB80, 12'hB02, 12'hB82, 12'h7C0, 12'h3A0, 12'hB03, 12'hC03, 12'hB9F, 12'h5C0};
  function automatic int csr_index(bit [11:0] a);
    for (int i = 0; i < NCSR; i++) if (CSR_LIST[i] == a) return i;
    return -1;
  endfunction

  class csr_item extends unit_item #(virtual csr_if);
    rand bit        reset;
    rand bit [11:0] adr;
    rand bit [ 2:0] f3;
    rand bit [31:0] srca;
    rand bit [ 4:0] uimm;
    rand bit [31:0] pcm;
    rand bit        rd_en, wr_en;
    rand bit [ 2:0] irq;          // {MExtInt, MTimerInt, MSwInt}
    rand bit [63:0] mtime;
    rand bit        trap;
    rand bit [31:0] cause, tval;
    rand bit        mret, validm;
    // outputs
    bit [31:0] rdval, mstatus, mie, mip, mtvec, mepc, mcause, mtval, mscratch;
    bit [63:0] cyc, ins;
    bit [31:0] inh;
    constraint c_contract { wr_en -> rd_en; }
    constraint c_def { reset == 0; trap dist {0 := 9, 1 := 1}; mret dist {0 := 9, 1 := 1};
                       f3 inside {3'd1, 3'd2, 3'd3, 3'd5, 3'd6, 3'd7}; }
    `uvm_object_utils(csr_item)
    function new(string name = "csr_item");
      super.new(name);
    endfunction
    virtual task drive(virtual csr_if vif);
      @(vif.dcb);
      vif.dcb.reset <= reset; vif.dcb.CSRAdrM <= adr; vif.dcb.Funct3M <= f3; vif.dcb.SrcAM <= srca;
      vif.dcb.uimmM <= uimm; vif.dcb.PCM <= pcm; vif.dcb.CSRReadM <= rd_en; vif.dcb.CSRWriteM <= wr_en;
      vif.dcb.MExtInt <= irq[2]; vif.dcb.MTimerInt <= irq[1]; vif.dcb.MSwInt <= irq[0];
      vif.dcb.MTIME_CLINT <= mtime; vif.dcb.TrapM <= trap; vif.dcb.TrapCauseM <= cause;
      vif.dcb.TrapValM <= tval; vif.dcb.mretM <= mret; vif.dcb.ValidM <= validm;
    endtask
    virtual task sample(virtual csr_if vif);
      @(vif.mcb);
      reset = vif.mcb.reset; adr = vif.mcb.CSRAdrM; f3 = vif.mcb.Funct3M; srca = vif.mcb.SrcAM;
      uimm = vif.mcb.uimmM; pcm = vif.mcb.PCM; rd_en = vif.mcb.CSRReadM; wr_en = vif.mcb.CSRWriteM;
      irq = {vif.mcb.MExtInt, vif.mcb.MTimerInt, vif.mcb.MSwInt}; mtime = vif.mcb.MTIME_CLINT;
      trap = vif.mcb.TrapM; cause = vif.mcb.TrapCauseM; tval = vif.mcb.TrapValM; mret = vif.mcb.mretM;
      validm = vif.mcb.ValidM;
      rdval = vif.mcb.CSRReadValM; mstatus = vif.mcb.mstatus; mie = vif.mcb.mie; mip = vif.mcb.mip;
      mtvec = vif.mcb.mtvec; mepc = vif.mcb.mepc; mcause = vif.mcb.mcause_out; mtval = vif.mcb.mtval_out;
      mscratch = vif.mcb.mscratch_out; cyc = vif.mcb.cycle_cnt_out; ins = vif.mcb.instret_cnt_out;
      inh = vif.mcb.mcountinhibit;
      valid = !$isunknown({vif.mcb.reset, vif.mcb.CSRAdrM, vif.mcb.Funct3M, vif.mcb.CSRReadM,
                           vif.mcb.CSRWriteM, vif.mcb.TrapM, vif.mcb.mretM, vif.mcb.ValidM});
    endtask
  endclass

  // ---------------------------------------------------------------------------
  class csr_sb extends unit_scoreboard #(csr_item);
    `uvm_component_utils(csr_sb)
    // architectural state
    bit [31:0] mstatus, mie, mtvec, mscratch, mepc, mcause, mtval, mcounteren, mcountinhibit;
    bit [63:0] cyc, ins;
    bit        known;      // state defined (after the first reset)
    bit        f2, f3_, f9;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void do_reset();
      mstatus = 32'h0000_1800; mie = 0; mtvec = 0; mscratch = 0; mepc = 0; mcause = 0; mtval = 0;
      mcounteren = 0; mcountinhibit = 0; cyc = 0; ins = 0; known = 1'b1;
    endfunction

    function bit [31:0] rd(bit [11:0] a, bit [2:0] irq, bit [63:0] mtime);
      case (a)
        12'h300: return mstatus;
        12'h301: return 32'h4000_0100;                     // RV32I
        12'h304: return mie;
        12'h305: return mtvec;
        12'h306: return mcounteren;
        12'h320: return mcountinhibit;
        12'h340: return mscratch;
        12'h341: return mepc;
        12'h342: return mcause;
        12'h343: return mtval;
        12'h344: return {20'd0, irq[2], 3'd0, irq[1], 3'd0, irq[0], 3'd0};
        12'hC00, 12'hB00: return cyc[31:0];
        12'hC80, 12'hB80: return cyc[63:32];
        12'hC01: return mtime[31:0];
        12'hC81: return mtime[63:32];
        12'hC02, 12'hB02: return ins[31:0];
        12'hC82, 12'hB82: return ins[63:32];
        default: return 32'd0;                             // incl. F11-F14 (0) and unimplemented
      endcase
    endfunction

    function void finding(string id, string what);
      `uvm_warning({"FINDING ", id}, {what, " (open finding, see coverage_impl.md section 5; reported once)"})
    endfunction

    virtual function void check_item(csr_item t);
      bit [31:0] rv, src, wv;
      bit        cw;
      string     x;
      if (!t.valid) return;
      if (t.reset) begin
        do_reset();
        void'(expect_eq("mstatus after reset", t.mstatus, 32'h0000_1800));
        return;
      end
      if (!known) return;
      x = $sformatf("adr=%03h f3=%0d rd=%0b wr=%0b trap=%0b mret=%0b src=%08h", t.adr, t.f3, t.rd_en,
                    t.wr_en, t.trap, t.mret, t.srca);
      // ---- outputs of this cycle (state + combinational read) ----
      rv = t.rd_en ? rd(t.adr, t.irq, t.mtime) : 32'd0;
      void'(expect_eq("CSRReadValM", t.rdval, rv, x));
      void'(expect_eq("mstatus", t.mstatus, mstatus, x));
      void'(expect_eq("mie", t.mie, mie, x));
      void'(expect_eq("mtvec", t.mtvec, mtvec, x));
      void'(expect_eq("mepc", t.mepc, mepc, x));
      void'(expect_eq("mcause", t.mcause, mcause, x));
      void'(expect_eq("mtval", t.mtval, mtval, x));
      void'(expect_eq("mscratch", t.mscratch, mscratch, x));
      void'(expect_eq("mip", t.mip, {20'd0, t.irq[2], 3'd0, t.irq[1], 3'd0, t.irq[0], 3'd0}, x));
      void'(expect_eq("mcycle", t.cyc, cyc, x));
      void'(expect_eq("minstret", t.ins, ins, x));
      void'(expect_eq("mcountinhibit", t.inh, mcountinhibit, x));
      // ---- state update at the clock edge ----
      src = t.f3[2] ? {27'd0, t.uimm} : t.srca;
      case (t.f3[1:0])
        2'b01:   wv = src;
        2'b10:   wv = rv | src;
        2'b11:   wv = rv & ~src;
        default: wv = rv;
      endcase
      cw = t.wr_en && !t.trap && !t.mret;
      // counters (a counter write replaces the count; else it counts)
      if (cw && (t.adr == 12'hC00 || t.adr == 12'hB00))      cyc[31:0]  = wv;
      else if (cw && (t.adr == 12'hC80 || t.adr == 12'hB80)) cyc[63:32] = wv;
      else if (!mcountinhibit[0])                             cyc = cyc + 1;
      if (cw && (t.adr == 12'hC02 || t.adr == 12'hB02))      ins[31:0]  = wv;
      else if (cw && (t.adr == 12'hC82 || t.adr == 12'hB82)) ins[63:32] = wv;
      else if (!mcountinhibit[2] && t.validm && !t.trap)      ins = ins + 1;
      if (t.trap) begin
        mepc = {t.pcm[31:2], 2'b00};
        mcause = t.cause;
        mtval = t.tval;
        mstatus[7] = mstatus[3];
        mstatus[3] = 1'b0;
        mstatus[12:11] = 2'b11;
      end else if (t.mret) begin
        mstatus[3] = mstatus[7];
        mstatus[7] = 1'b1;
        mstatus[12:11] = 2'b11;
      end else if (t.wr_en) begin
        case (t.adr)
          12'h300: begin
            mstatus = (mstatus & ~32'h1888) | (wv & 32'h1888);
            if (wv[12:11] != 2'b11 && !f3_) begin f3_ = 1; finding("F-3", $sformatf("mstatus.MPP written %0d", wv[12:11])); end
          end
          12'h304: mie = wv & 32'h888;
          12'h305: begin
            mtvec = wv;
            if (wv[1] && !f2) begin f2 = 1; finding("F-2", $sformatf("mtvec MODE %0d kept", wv[1:0])); end
          end
          12'h306: mcounteren = wv;
          12'h320: begin
            mcountinhibit = wv;
            if (wv[1] && !f9) begin f9 = 1; finding("F-9", "mcountinhibit bit 1 (TM) kept"); end
          end
          12'h340: mscratch = wv;
          12'h341: mepc = {wv[31:2], 2'b00};
          12'h342: mcause = wv;
          12'h343: mtval = wv;
          default: ;
        endcase
      end
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  class csr_coverage extends uvm_subscriber #(csr_item);
    `uvm_component_utils(csr_coverage)
    covergroup cg_acc with function sample(int sel, bit [2:0] f3, bit wr);
      option.per_instance = 1;
      cp_csr: coverpoint sel { bins c[] = {[0:NCSR-1]}; }
      cp_f3: coverpoint f3 { bins f[] = {1, 2, 3, 5, 6, 7}; }
      cp_wr: coverpoint wr;
      x_csr_f3: cross cp_csr, cp_f3 iff (wr);              // every CSR written by every operation
      x_csr_rd: cross cp_csr, cp_wr;                        // read-only access and write access
    endgroup
    typedef enum int {WV_ZERO, WV_ONES, WV_OTHER} wv_e;
    covergroup cg_val with function sample(int sel, wv_e v);
      option.per_instance = 1;
      cp_csr: coverpoint sel { bins c[] = {[0:10], [21:24]}; }   // the writable CSRs
      cp_v: coverpoint v;
      x: cross cp_csr, cp_v;
    endgroup
    covergroup cg_trap with function sample(bit trap, bit mret, bit wr, bit mie_b, bit mpie_b, bit intr);
      option.per_instance = 1;
      cp_trap_mie: coverpoint mie_b iff (trap) { bins mie0 = {0}; bins mie1 = {1}; }
      cp_trap_kind: coverpoint intr iff (trap) { bins exc = {0}; bins irq = {1}; }
      cp_mret_mpie: coverpoint mpie_b iff (mret && !trap) { bins mpie0 = {0}; bins mpie1 = {1}; }
      cp_trap_wr: coverpoint wr iff (trap) { bins with_write = {1}; }          // trap wins
      cp_mret_wr: coverpoint wr iff (mret && !trap) { bins with_write = {1}; }  // mret wins
      cp_both: coverpoint mret iff (trap) { bins trap_and_mret = {1}; }         // trap wins
    endgroup
    typedef enum int {CE_CY_CARRY, CE_IR_CARRY, CE_CY_INHIBIT, CE_IR_INHIBIT, CE_IR_TRAP, CE_IR_BUBBLE,
                      CE_WR_CYL, CE_WR_CYH, CE_WR_IRL, CE_WR_IRH} ce_e;
    covergroup cg_cnt with function sample(ce_e e);
      option.per_instance = 1;
      cp_e: coverpoint e;
    endgroup
    covergroup cg_mip with function sample(bit [2:0] irq);
      option.per_instance = 1;
      cp_irq: coverpoint irq;                               // all 8 line combinations
    endgroup
    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_acc = new(); cg_val = new(); cg_trap = new(); cg_cnt = new(); cg_mip = new();
    endfunction
    function void write(csr_item t);
      int  s;
      bit  cw;
      bit [31:0] src;
      if (!t.valid || t.reset) return;
      s = csr_index(t.adr);
      cw = t.wr_en && !t.trap && !t.mret;
      if (s >= 0 && t.rd_en) cg_acc.sample(s, t.f3, cw);
      src = t.f3[2] ? {27'd0, t.uimm} : t.srca;
      if (s >= 0 && cw && t.f3[1:0] == 2'b01)
        cg_val.sample(s, (src == 0) ? WV_ZERO : (src == 32'hFFFF_FFFF) ? WV_ONES : WV_OTHER);
      cg_trap.sample(t.trap, t.mret, t.wr_en, t.mstatus[3], t.mstatus[7], t.cause[31]);
      if (t.cyc[31:0] == 32'hFFFF_FFFF && !cw && !t.inh[0]) cg_cnt.sample(CE_CY_CARRY);
      if (t.ins[31:0] == 32'hFFFF_FFFF && !cw && t.validm && !t.trap && !t.inh[2]) cg_cnt.sample(CE_IR_CARRY);
      if (t.inh[0]) cg_cnt.sample(CE_CY_INHIBIT);
      if (t.inh[2] && t.validm && !t.trap) cg_cnt.sample(CE_IR_INHIBIT);
      if (t.validm && t.trap) cg_cnt.sample(CE_IR_TRAP);
      if (!t.validm && !t.inh[2]) cg_cnt.sample(CE_IR_BUBBLE);
      if (cw && t.adr == 12'hB00) cg_cnt.sample(CE_WR_CYL);
      if (cw && t.adr == 12'hB80) cg_cnt.sample(CE_WR_CYH);
      if (cw && t.adr == 12'hB02) cg_cnt.sample(CE_WR_IRL);
      if (cw && t.adr == 12'hB82) cg_cnt.sample(CE_WR_IRH);
      cg_mip.sample(t.irq);
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("COVERAGE", $sformatf("csr: access %.1f%%  values %.1f%%  trap/mret %.1f%%  counters %.1f%%  mip %.1f%%",
                cg_acc.get_inst_coverage(), cg_val.get_inst_coverage(), cg_trap.get_inst_coverage(),
                cg_cnt.get_inst_coverage(), cg_mip.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  class csr_base_seq extends uvm_sequence #(csr_item);
    `uvm_object_utils(csr_base_seq)
    function new(string name = "csr_base_seq");
      super.new(name);
    endfunction
    // one idle cycle (no CSR access, no trap), counters running
    task idle(int n = 1, bit validm = 1);
      repeat (n) begin
        csr_item t = csr_item::type_id::create("t");
        start_item(t);
        if (!t.randomize() with { rd_en == 0; wr_en == 0; trap == 0; mret == 0; validm == local::validm; })
          `uvm_error("RAND", "csr idle randomize failed")
        finish_item(t);
      end
    endtask
    task do_reset();
      csr_item t = csr_item::type_id::create("t");
      start_item(t);
      if (!t.randomize() with { rd_en == 0; wr_en == 0; trap == 0; mret == 0; })
        `uvm_error("RAND", "csr reset randomize failed")
      t.reset = 1;                         // c_def keeps reset 0 in random items
      finish_item(t);
    endtask
    // CSR instruction in M: f3 = operation, src = rs1 value or uimm
    task csr_op(bit [11:0] a, bit [2:0] f3, bit [31:0] src, bit wr = 1, bit trap = 0, bit mret = 0);
      csr_item t = csr_item::type_id::create("t");
      start_item(t);
      if (!t.randomize() with { adr == a; f3 == local::f3; rd_en == 1; wr_en == wr;
                                trap == local::trap; mret == local::mret; })
        `uvm_error("RAND", "csr op randomize failed")
      t.f3 = f3;
      if (f3[2]) t.uimm = src[4:0]; else t.srca = src;
      finish_item(t);
    endtask
    task trap_op(bit [31:0] cause, bit [31:0] pc, bit [31:0] tval, bit wr = 0, bit mret = 0);
      csr_item t = csr_item::type_id::create("t");
      start_item(t);
      if (!t.randomize() with { trap == 1; mret == local::mret; rd_en == wr; wr_en == wr; validm == 1; })
        `uvm_error("RAND", "csr trap randomize failed")
      t.cause = cause; t.pcm = pc; t.tval = tval;
      finish_item(t);
    endtask
    task mret_op(bit wr = 0);
      csr_item t = csr_item::type_id::create("t");
      start_item(t);
      if (!t.randomize() with { trap == 0; mret == 1; rd_en == wr; wr_en == wr; validm == 1; })
        `uvm_error("RAND", "csr mret randomize failed")
      finish_item(t);
    endtask
  endclass

  class csr_directed_seq extends csr_base_seq;
    `uvm_object_utils(csr_directed_seq)
    function new(string name = "csr_directed_seq");
      super.new(name);
    endfunction
    task body();
      bit [2:0]  ops[6] = '{3'd1, 3'd2, 3'd3, 3'd5, 3'd6, 3'd7};
      bit [31:0] vals[3];
      do_reset();
      idle(3);
      // every CSR x every operation, written and read-only; values 0 / all ones / random
      for (int c = 0; c < NCSR; c++)
        foreach (ops[o]) begin
          vals = '{32'h0, 32'hFFFF_FFFF, $urandom()};
          foreach (vals[v]) csr_op(CSR_LIST[c], ops[o], vals[v], 1);
          csr_op(CSR_LIST[c], ops[o], 0, 0);
          csr_op(CSR_LIST[c], 3'd2, 0, 0);                  // read back
        end
      // trap entry with MIE 0 and 1, exception and interrupt; mret with MPIE 0 and 1
      csr_op(12'h300, 3'd1, 32'h0000_0008, 1);              // MIE = 1
      trap_op(32'h8000_0007, 32'h8000_0104, 32'h0);
      trap_op(32'h0000_0002, 32'h8000_0108, 32'hDEAD_BEEF); // MIE = 0 now
      mret_op();                                            // MPIE was 0
      mret_op();                                            // MPIE = 1 now
      csr_op(12'h300, 3'd1, 32'h0000_0000, 1);
      trap_op(32'h0000_000B, 32'h8000_0203, 32'h0);         // odd PC: mepc forced aligned
      // collisions: trap + CSR write, mret + CSR write, trap + mret
      csr_op(12'h340, 3'd1, 32'h1111_1111, 1, 1, 0);
      csr_op(12'h340, 3'd1, 32'h2222_2222, 1, 0, 1);
      trap_op(32'h8000_0003, 32'h8000_0300, 32'h0, 0, 1);
      trap_op(32'h0000_0004, 32'h8000_0304, 32'h8001_0001, 1, 0);
      // counters: carries, writes of both halves, inhibit, retire counting
      csr_op(12'hB00, 3'd1, 32'hFFFF_FFF8, 1);
      idle(16);
      csr_op(12'hB80, 3'd1, 32'h0000_00A5, 1);
      csr_op(12'hB02, 3'd1, 32'hFFFF_FFFC, 1);
      idle(8, 1);
      csr_op(12'hB82, 3'd1, 32'h0000_005A, 1);
      csr_op(12'h320, 3'd1, 32'h0000_0005, 1);              // inhibit cycle + instret
      idle(6, 1);
      csr_op(12'h320, 3'd1, 32'h0000_0000, 1);
      idle(4, 0);                                           // bubbles do not count
      trap_op(32'h0000_0002, 32'h8000_0400, 32'h0);         // trapped instruction does not count
      // writes of the read-only counter aliases (never reach the CSR file from the core)
      csr_op(12'hC00, 3'd2, 0, 0);
      csr_op(12'hC01, 3'd2, 0, 0);
      // reset in the middle of activity
      do_reset();
      idle(2);
    endtask
  endclass

  class csr_rand_seq extends csr_base_seq;
    `uvm_object_utils(csr_rand_seq)
    int unsigned n = 6000;
    function new(string name = "csr_rand_seq");
      super.new(name);
    endfunction
    task body();
      csr_item t;
      repeat (n) begin
        t = csr_item::type_id::create("t");
        start_item(t);
        if (!t.randomize() with {
              adr dist {12'h300 := 4, 12'h304 := 4, 12'h305 := 3, 12'h340 := 2, 12'h341 := 2, 12'h342 := 2,
                        12'h343 := 2, 12'h320 := 2, 12'h344 := 2, 12'hB00 := 1, 12'hB02 := 1,
                        12'hB80 := 1, 12'hB82 := 1, [0:12'hFFF] :/ 3};
              rd_en dist {1 := 1, 0 := 1};
              srca dist {32'h0 := 1, 32'hFFFF_FFFF := 1, [1 : 32'hFFFF_FFFE] :/ 6}; })
          `uvm_error("RAND", "csr_item randomize failed")
        finish_item(t);
      end
    endtask
  endclass

  typedef unit_env #(csr_item, virtual csr_if, csr_sb, csr_coverage) csr_env_t;

  class csr_test extends unit_test_base #(csr_env_t, csr_item);
    `uvm_component_utils(csr_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task body();
      csr_directed_seq s1 = csr_directed_seq::type_id::create("s1");
      csr_rand_seq     s2 = csr_rand_seq::type_id::create("s2");
      s1.start(env.agent.sqr);
      s2.start(env.agent.sqr);
    endtask
  endclass
endpackage

module csr_tb;
  import uvm_pkg::*;
  import csr_pkg::*;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  csr_if vif (clk);
  csr_file dut (
    .clk(clk), .reset(vif.reset), .CSRAdrM(vif.CSRAdrM), .Funct3M(vif.Funct3M), .SrcAM(vif.SrcAM),
    .uimmM(vif.uimmM), .PCM(vif.PCM), .CSRReadM(vif.CSRReadM), .CSRWriteM(vif.CSRWriteM),
    .CSRReadValM(vif.CSRReadValM), .MTimerInt(vif.MTimerInt), .MSwInt(vif.MSwInt), .MExtInt(vif.MExtInt),
    .MTIME_CLINT(vif.MTIME_CLINT), .TrapM(vif.TrapM), .TrapCauseM(vif.TrapCauseM), .TrapValM(vif.TrapValM),
    .mretM(vif.mretM), .ValidM(vif.ValidM), .mstatus(vif.mstatus), .mie(vif.mie), .mip(vif.mip),
    .mtvec(vif.mtvec), .mepc(vif.mepc), .mcause_out(vif.mcause_out), .mtval_out(vif.mtval_out),
    .mscratch_out(vif.mscratch_out), .cycle_cnt_out(vif.cycle_cnt_out), .instret_cnt_out(vif.instret_cnt_out));
  assign vif.mcountinhibit = dut.mcountinhibit;
  initial begin
    vif.reset = 1'b1; vif.CSRAdrM = '0; vif.Funct3M = '0; vif.SrcAM = '0; vif.uimmM = '0; vif.PCM = '0;
    vif.CSRReadM = 1'b0; vif.CSRWriteM = 1'b0; vif.MTimerInt = 1'b0; vif.MSwInt = 1'b0; vif.MExtInt = 1'b0;
    vif.MTIME_CLINT = '0; vif.TrapM = 1'b0; vif.TrapCauseM = '0; vif.TrapValM = '0; vif.mretM = 1'b0;
    vif.ValidM = 1'b0;
    uvm_config_db #(virtual csr_if)::set(null, "*", "vif", vif);
    run_test("csr_test");
  end
endmodule
