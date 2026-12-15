// =============================================================================
// core_checker.svh - pipeline event monitor and the reference-model scoreboard
// =============================================================================
typedef enum int {EV_RETIRE, EV_TRAP, EV_RESET_ASSERT, EV_RESET_RELEASE} cev_kind_e;

class core_event extends uvm_sequence_item;
  `uvm_object_utils(core_event)
  cev_kind_e       kind;
  longint unsigned cyc;
  bit [31:0]       pc, instr;
  // retire: write-back seen one cycle later
  bit              rf_we;
  bit [ 4:0]       rd;
  bit [31:0]       result;
  // trap
  bit              intr;
  bit [31:0]       cause, tval, vector, mip;
  // CSR state one cycle after the event (after its update)
  bit [31:0]       mstatus, mie, mtvec, mepc, mcause, mtval, mscratch;
  bit [63:0]       instret;
  // reset release
  bit              dbgboot;
  bit [31:0]       resetvector;
  bit [31:0]       gpr [32];
  function new(string name = "core_event");
    super.new(name);
  endfunction
endclass

// ---------------------------------------------------------------------------
// monitor: one event per retired instruction / trap / reset edge, in pipeline order
// ---------------------------------------------------------------------------
class core_monitor extends uvm_monitor;
  `uvm_component_utils(core_monitor)
  virtual core_probe_if vif;
  uvm_analysis_port #(core_event) ap;
  longint unsigned cyc;
  int unsigned n_retire, n_trap, n_reset;
  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction
  task run_phase(uvm_phase phase);
    core_event pend, e;
    bit        in_rst;
    in_rst = 1'b0;
    forever begin
      @(vif.pcb);
      cyc++;
      if (vif.pcb.core_rst_n !== 1'b1) begin
        if (!in_rst) begin
          e = core_event::type_id::create("e");
          e.kind = EV_RESET_ASSERT; e.cyc = cyc;
          ap.write(e);
          n_reset++;
        end
        in_rst = 1'b1;
        pend = null;
        continue;
      end
      if (in_rst) begin
        e = core_event::type_id::create("e");
        e.kind = EV_RESET_RELEASE; e.cyc = cyc;
        e.dbgboot = vif.pcb.DbgBoot; e.resetvector = vif.pcb.ResetVector;
        for (int i = 0; i < 32; i++) e.gpr[i] = vif.gpr[i];
        ap.write(e);
        in_rst = 1'b0;
      end
      // the event of the previous cycle: its write-back and the CSRs after it
      if (pend != null) begin
        pend.rf_we = vif.pcb.RegWriteW; pend.rd = vif.pcb.RdW; pend.result = vif.pcb.ResultW;
        pend.mstatus = vif.pcb.mstatus; pend.mie = vif.pcb.mie; pend.mtvec = vif.pcb.mtvec;
        pend.mepc = vif.pcb.mepc; pend.mcause = vif.pcb.mcause; pend.mtval = vif.pcb.mtval;
        pend.mscratch = vif.pcb.mscratch; pend.instret = vif.pcb.instret;
        ap.write(pend);
        pend = null;
      end
      if (vif.pcb.InstrRetired === 1'b1) begin
        pend = core_event::type_id::create("pend");
        pend.kind = EV_RETIRE; pend.cyc = cyc; pend.pc = vif.pcb.PCM; pend.instr = vif.pcb.InstrM;
        n_retire++;
      end else if (vif.pcb.TrapM === 1'b1) begin
        pend = core_event::type_id::create("pend");
        pend.kind = EV_TRAP; pend.cyc = cyc; pend.pc = vif.pcb.PCM; pend.instr = vif.pcb.InstrM;
        pend.intr = vif.pcb.InterruptM; pend.cause = vif.pcb.TrapCauseM; pend.tval = vif.pcb.TrapValM;
        pend.vector = vif.pcb.TrapVectorM; pend.mip = vif.pcb.mip;
        n_trap++;
      end
    end
  endtask
  function void report_phase(uvm_phase phase);
    `uvm_info("CORE_MON", $sformatf("retired %0d, traps %0d, resets %0d", n_retire, n_trap, n_reset), UVM_LOW)
  endfunction
endclass

// ---------------------------------------------------------------------------
// scoreboard: the core against rv_iss, event by event
// ---------------------------------------------------------------------------
class core_scoreboard extends uvm_component;
  `uvm_component_utils(core_scoreboard)
  uvm_tlm_analysis_fifo #(core_event) ev_fifo;
  uvm_tlm_analysis_fifo #(ahb_xfer)   bus_fifo;
  virtual core_probe_if vif;
  core_cfg cfg;
  rv_iss   iss;
  ahb_mem  pristine;        // program image
  ahb_mem  slave_mem;       // the slave's memory (restored on reset)
  ahb_xfer dq [$];          // data-side transfers not yet matched
  longint unsigned release_cyc;
  bit      synced, lost, in_reset;
  int unsigned n_retire, n_trap_exc, n_trap_int, n_err, n_loads, n_stores, n_nondet, n_stale;
  int unsigned max_err = 25;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ev_fifo = new("ev_fifo", this);
    bus_fifo = new("bus_fifo", this);
  endfunction

  function void fail(string what);
    n_err++;
    if (n_err <= max_err) `uvm_error("CORE_SB", what)
  endfunction

  function string ctx(core_event e);
    return $sformatf("[cycle %0d pc %08h instr %08h]", e.cyc, e.pc, e.instr);
  endfunction

  // the next data-side transfer must be this access
  function void match_mem(core_event e, iss_step_t r, bit expect_err);
    ahb_xfer x;
    bit [3:0] st;
    if (dq.size() == 0) begin
      fail($sformatf("%s %s of 0x%08h: no bus transfer seen", ctx(e), r.mem_w ? "store" : "load", r.mem_a));
      return;
    end
    x = dq.pop_front();
    if (x.addr !== r.mem_a || x.write !== r.mem_w || x.size !== r.mem_sz)
      fail($sformatf("%s expected %s 0x%08h size %0d, bus: %s", ctx(e), r.mem_w ? "WR" : "RD", r.mem_a,
                     r.mem_sz, x.convert2string()));
    if (x.resp !== expect_err)
      fail($sformatf("%s bus response %s, expected %s (%s)", ctx(e), x.resp ? "ERROR" : "OKAY",
                     expect_err ? "ERROR" : "OKAY", x.convert2string()));
    if (r.mem_w && !expect_err) begin
      st = r.mem_strb;
      if (x.strb !== st) fail($sformatf("%s HWSTRB %b, expected %b", ctx(e), x.strb, st));
      for (int i = 0; i < 4; i++)
        if (st[i] && x.wdata[8*i +: 8] !== r.mem_wd[8*i +: 8])
          fail($sformatf("%s store byte %0d = %02h, expected %02h", ctx(e), i, x.wdata[8*i +: 8], r.mem_wd[8*i +: 8]));
      n_stores++;
    end
    if (!r.mem_w && !expect_err) begin
      if (x.rdata !== r.mem_rd)
        fail($sformatf("%s memory word 0x%08h: bus read %08h, model %08h (memories diverged)", ctx(e),
                       r.mem_a & ~32'h3, x.rdata, r.mem_rd));
      n_loads++;
    end
  endfunction

  function void check_csrs(core_event e);
    if (e.mstatus !== iss.mstatus) fail($sformatf("%s mstatus %08h, model %08h", ctx(e), e.mstatus, iss.mstatus));
    if (e.mie     !== iss.mie)     fail($sformatf("%s mie %08h, model %08h", ctx(e), e.mie, iss.mie));
    if (e.mtvec   !== iss.mtvec)   fail($sformatf("%s mtvec %08h, model %08h", ctx(e), e.mtvec, iss.mtvec));
    if (e.mepc    !== iss.mepc)    fail($sformatf("%s mepc %08h, model %08h", ctx(e), e.mepc, iss.mepc));
    if (e.mcause  !== iss.mcause)  fail($sformatf("%s mcause %08h, model %08h", ctx(e), e.mcause, iss.mcause));
    if (e.mtval   !== iss.mtval)   fail($sformatf("%s mtval %08h, model %08h", ctx(e), e.mtval, iss.mtval));
    if (e.mscratch !== iss.mscratch) fail($sformatf("%s mscratch %08h, model %08h", ctx(e), e.mscratch, iss.mscratch));
    if (cfg.check_instret && e.instret !== iss.minstret)
      fail($sformatf("%s minstret %0d, model %0d", ctx(e), e.instret, iss.minstret));
  endfunction

  function void restore_memories();
    slave_mem.copy_from(pristine);
    iss.mem = pristine.words;
    iss.fill = pristine.fill;
  endfunction

  function void on_bus(ahb_xfer x);
    if (!x.prot[0]) return;                            // instruction fetches: not matched
    if (in_reset || x.cyc_addr <= release_cyc) begin
      // a transfer the core issued before its reset: the slave completed it anyway; undo
      // its effect on the memory (the program restarts from the image)
      n_stale++;
      if (x.write && !x.resp)
        slave_mem.wr_word(x.addr, pristine.rd(x.addr));
      return;
    end
    dq.push_back(x);
  endfunction

  function void on_event(core_event e);
    iss_step_t r;
    case (e.kind)
      EV_RESET_ASSERT: begin
        in_reset = 1'b1;
        dq.delete();
        restore_memories();
      end
      EV_RESET_RELEASE: begin
        in_reset = 1'b0;
        release_cyc = e.cyc;
        iss.reset(e.dbgboot ? L_ENTRY : e.resetvector);
        for (int i = 1; i < 32; i++) iss.x[i] = $isunknown(e.gpr[i]) ? 32'h0 : e.gpr[i];
        iss.x[0] = 0;
        restore_memories();
        dq.delete();
        synced = 1'b1;
        lost = 1'b0;
      end
      EV_RETIRE: begin
        if (!synced || lost) return;
        n_retire++;
        if (e.pc !== iss.pc) begin
          fail($sformatf("%s retired, but the model is at %08h (control flow differs; checking stops until the next reset)",
                         ctx(e), iss.pc));
          lost = 1'b1;
          return;
        end
        iss.ext_val = e.result;
        iss.step(r);
        if (r.instr !== e.instr)
          fail($sformatf("%s fetched word differs: memory holds %08h", ctx(e), r.instr));
        if (r.trap) begin
          fail($sformatf("%s retired, the model raises exception cause %0d (tval %08h)", ctx(e), r.cause, r.tval));
          lost = 1'b1;
          return;
        end
        if (r.nondet) n_nondet++;
        if (r.wr) begin
          if (!(e.rf_we && e.rd == r.rd && e.result === r.val))
            fail($sformatf("%s writes x%0d = %08h, core: RegWriteW %0b x%0d = %08h", ctx(e), r.rd, r.val,
                           e.rf_we, e.rd, e.result));
        end else if (e.rf_we && e.rd != 5'd0)
          fail($sformatf("%s core writes x%0d = %08h, the instruction writes no register", ctx(e), e.rd, e.result));
        if (r.mem) match_mem(e, r, 1'b0);
        check_csrs(e);
      end
      EV_TRAP: begin
        if (!synced || lost) return;
        if (e.pc !== iss.pc) begin
          fail($sformatf("%s trap (cause %08h) taken here, but the model is at %08h", ctx(e), e.cause, iss.pc));
          lost = 1'b1;
          return;
        end
        if (e.intr) begin
          int c;
          n_trap_int++;
          iss.mip = e.mip;
          c = iss.pending_cause();
          if (!iss.mstatus[3] || c < 0 || e.cause !== (32'h8000_0000 | c) || e.tval !== 32'h0)
            fail($sformatf("%s interrupt cause %08h tval %08h: model MIE %0b, mip %08h, mie %08h, expected cause %0d",
                           ctx(e), e.cause, e.tval, iss.mstatus[3], e.mip, iss.mie, c));
          iss.take_interrupt(e.cause[4:0]);
        end else begin
          n_trap_exc++;
          iss.ext_val = 32'h0;
          iss.step(r);
          if (!r.trap) begin
            fail($sformatf("%s exception cause %0d tval %08h, the model retires the instruction", ctx(e),
                           e.cause, e.tval));
            lost = 1'b1;
            return;
          end
          if (r.cause !== e.cause || r.tval !== e.tval)
            fail($sformatf("%s exception cause %0d tval %08h, model cause %0d tval %08h", ctx(e), e.cause,
                           e.tval, r.cause, r.tval));
          if (r.mem) match_mem(e, r, 1'b1);              // access fault: the errored transfer
        end
        if (e.vector !== iss.pc)
          fail($sformatf("%s trap vector %08h, model %08h", ctx(e), e.vector, iss.pc));
        check_csrs(e);
      end
    endcase
  endfunction

  task run_phase(uvm_phase phase);
    ahb_xfer   x;
    core_event e;
    forever begin
      @(vif.pcb);
      #2ns;                                             // every monitor of this edge has written
      while (bus_fifo.try_get(x)) on_bus(x);
      while (ev_fifo.try_get(e)) on_event(e);
    end
  endtask

  function void report_phase(uvm_phase phase);
    `uvm_info("CORE_SB", $sformatf("checked: retired %0d, exceptions %0d, interrupts %0d, loads %0d, stores %0d, values taken from the core %0d, stale transfers %0d, errors %0d",
              n_retire, n_trap_exc, n_trap_int, n_loads, n_stores, n_nondet, n_stale, n_err), UVM_NONE)
    foreach (iss.notes[i]) `uvm_warning("FINDING", {iss.notes[i], " (open finding, coverage_impl.md section 5)"})
    if (n_retire < 100) `uvm_error("CORE_SB", $sformatf("only %0d instructions checked", n_retire))
    if (dq.size() > 0 && !lost)
      `uvm_error("CORE_SB", $sformatf("%0d data transfers on the bus were never matched to an instruction (first: %s)",
                 dq.size(), dq[0].convert2string()))
  endfunction
endclass
