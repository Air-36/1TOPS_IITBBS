// =============================================================================
// core_agents.svh - interrupt agent and control agent (resets, debugger freezes)
// =============================================================================

// pipeline / bus states the control agent can aim a reset or a freeze at
typedef enum int {
  ST_ANY, ST_IFU_WAIT, ST_LSU_RD_WAIT, ST_LSU_WR_WAIT, ST_LSU_HELD, ST_LSU_DONE, ST_TRAP_M, ST_MRET_M,
  ST_EXT_STALL, ST_IN_HANDLER, ST_BOOTCYCLE, ST_ERR_RESP, ST_REDIRECT, ST_INT_PENDING,
  ST_LOAD_D, ST_MIE_ON
} cstate_e;

// current states (bit i = cstate_e(i)) seen through the probe clocking block
function automatic bit [31:0] probe_states(virtual core_probe_if vif);
  bit [31:0] s = 32'h1;
  bit dpw = (vif.pcb.HWSTRB != 4'h0);
  if (vif.pcb.IFUStallF === 1'b1)                                  s[ST_IFU_WAIT]    = 1;
  if (vif.pcb.LSUBusyM === 1'b1 && vif.pcb.HREADY !== 1'b1 && !dpw) s[ST_LSU_RD_WAIT] = 1;
  if (vif.pcb.LSUBusyM === 1'b1 && vif.pcb.HREADY !== 1'b1 && dpw)  s[ST_LSU_WR_WAIT] = 1;
  if (vif.pcb.LSUCommitM === 1'b1)                                 s[ST_LSU_HELD]    = 1;
  // LSUDoneM lasts one cycle and an event starts one cycle after it is seen: aim at the
  // transfer that completes now while M is held (freeze or ERROR), LSUDoneM is 1 next cycle
  if (vif.pcb.LSUBusyM === 1'b1 && vif.pcb.HREADY === 1'b1 &&
      (vif.pcb.ExternalStall === 1'b1 || vif.pcb.HRESP === 1'b1))  s[ST_LSU_DONE]    = 1;
  if (vif.pcb.TrapM === 1'b1)                                      s[ST_TRAP_M]      = 1;
  if (vif.pcb.mretM === 1'b1 && vif.pcb.ValidM === 1'b1)           s[ST_MRET_M]      = 1;
  if (vif.pcb.ExternalStall === 1'b1)                              s[ST_EXT_STALL]   = 1;
  if (vif.pcb.PCM >= L_HANDLER && vif.pcb.PCM <= L_HANDLER_E)      s[ST_IN_HANDLER]  = 1;
  if (vif.pcb.BootCycle === 1'b1)                                  s[ST_BOOTCYCLE]   = 1;
  if (vif.pcb.HRESP === 1'b1)                                      s[ST_ERR_RESP]    = 1;
  if (vif.pcb.PCSrcE === 1'b1)                                     s[ST_REDIRECT]    = 1;
  if (vif.pcb.mstatus[3] && ((vif.pcb.mip & vif.pcb.mie & 32'h888) != 0)) s[ST_INT_PENDING] = 1;
  // a load in D: next cycle it is in E with its consumer possibly in D (use stall)
  if (vif.pcb.ValidD === 1'b1 && vif.pcb.InstrD[6:0] == 7'h03)     s[ST_LOAD_D]      = 1;
  if (vif.pcb.mstatus[3] === 1'b1)                                 s[ST_MIE_ON]      = 1;
  return s;
endfunction

// ---------------------------------------------------------------------------
// control agent: core / bus resets and debugger freezes
// ---------------------------------------------------------------------------
class ctl_item extends uvm_sequence_item;
  `uvm_object_utils(ctl_item)
  rand bit          is_reset;          // 1 reset, 0 freeze (ExternalStall)
  rand bit          core_only;         // reset: the bus keeps running
  rand cstate_e     target;
  rand int unsigned delay;             // cycles before the event is armed
  rand int unsigned max_wait;          // cycles to wait for the target state
  rand int unsigned len;               // reset / freeze length in cycles
  rand bit          dbgboot;
  rand int unsigned vec_sel;           // 0 IRAM entry, 1 boot-ROM trampoline, 2 other
  // filled by the driver
  bit [31:0]        states_at;         // states at the cycle the event started
  bit [31:0]        vector;
  constraint c_def {
    delay inside {[20:2000]}; max_wait inside {[50:3000]};
    is_reset -> len inside {[1:40]};
    !is_reset -> len dist {1 := 3, [2:15] :/ 4, [16:63] :/ 2, [64:200] :/ 1};
    vec_sel inside {[0:2]};
  }
  function new(string name = "ctl_item");
    super.new(name);
  endfunction
endclass

class ctl_driver extends uvm_driver #(ctl_item);
  `uvm_component_utils(ctl_driver)
  virtual core_ctl_if   vif;
  virtual core_probe_if pvif;
  uvm_analysis_port #(ctl_item) ap;
  bit is_reset_driver;
  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction
  task run_phase(uvm_phase phase);
    ctl_item it;
    bit [31:0] st;
    int unsigned w;
    forever begin
      seq_item_port.get_next_item(it);
      repeat ((it.delay > 0) ? it.delay : 1) @(pvif.pcb);   // >= 1: a new drive must not merge with the last
      w = 0;
      st = probe_states(pvif);
      while (!st[it.target] && w < it.max_wait) begin
        @(pvif.pcb);
        st = probe_states(pvif);
        w++;
      end
      it.states_at = st;
      if (it.is_reset) begin
        it.vector = (it.vec_sel == 1) ? L_TRAMP_ROM : (it.vec_sel == 2) ? L_TRAMP_OTH : L_ENTRY;
        vif.cb.core_rst_n <= 1'b0;
        if (!it.core_only) vif.cb.bus_rst_n <= 1'b0;
        vif.cb.DbgBoot <= it.dbgboot;
        vif.cb.ResetVector <= it.vector;
        repeat (it.len) @(vif.cb);
        @(vif.cb);
        vif.cb.core_rst_n <= 1'b1;
        vif.cb.bus_rst_n <= 1'b1;
        `uvm_info("CTL", $sformatf("%s reset for %0d cycles at states %h, boot %s 0x%08h",
                  it.core_only ? "core-only" : "full", it.len, st, it.dbgboot ? "debugger" : "vector",
                  it.dbgboot ? L_ENTRY : it.vector), UVM_LOW)
      end else begin
        vif.cb.ExternalStall <= 1'b1;
        repeat (it.len) @(vif.cb);
        vif.cb.ExternalStall <= 1'b0;
      end
      ap.write(it);
      seq_item_port.item_done();
    end
  endtask
endclass

class ctl_agent extends uvm_agent;
  `uvm_component_utils(ctl_agent)
  uvm_sequencer #(ctl_item) rst_sqr, stall_sqr;
  ctl_driver rst_drv, stall_drv;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    rst_sqr   = uvm_sequencer #(ctl_item)::type_id::create("rst_sqr", this);
    stall_sqr = uvm_sequencer #(ctl_item)::type_id::create("stall_sqr", this);
    rst_drv   = ctl_driver::type_id::create("rst_drv", this);
    stall_drv = ctl_driver::type_id::create("stall_drv", this);
  endfunction
  function void connect_phase(uvm_phase phase);
    rst_drv.seq_item_port.connect(rst_sqr.seq_item_export);
    stall_drv.seq_item_port.connect(stall_sqr.seq_item_export);
  endfunction
endclass

// resets aimed at pipeline / bus states: one reset per (state, kind) pair, so each seed
// covers every state with a core-only and a full reset; boot sources rotate (debugger,
// 0x1000 vector, IRAM entry, other vector). Order, delays and lengths are random.
class reset_seq extends uvm_sequence #(ctl_item);
  `uvm_object_utils(reset_seq)
  int unsigned n = 24;
  int unsigned core_only_pct = 50;     // used only when n exceeds the (state, kind) pairs
  int unsigned delay_min = 100, delay_max = 800;
  function new(string name = "reset_seq");
    super.new(name);
  endfunction
  task body();
    cstate_e   st [12] = '{ST_ANY, ST_IFU_WAIT, ST_LSU_RD_WAIT, ST_LSU_WR_WAIT, ST_LSU_HELD, ST_LSU_DONE,
                           ST_TRAP_M, ST_MRET_M, ST_EXT_STALL, ST_IN_HANDLER, ST_BOOTCYCLE, ST_ERR_RESP};
    int        order [$];
    int        boot0;
    ctl_item   it;
    for (int k = 0; k < 24; k++) order.push_back(k);
    order.shuffle();
    boot0 = $urandom_range(3, 0);
    for (int i = 0; i < n; i++) begin
      int k = order[i % 24];
      it = ctl_item::type_id::create("it");
      start_item(it);
      if (!it.randomize() with { is_reset == 1; delay inside {[delay_min:delay_max]}; max_wait inside {[1000:3000]}; })
        `uvm_error("RAND", "reset item")
      it.target    = st[k % 12];
      if (it.target == ST_BOOTCYCLE) it.delay = 0;             // right after the previous reset
      it.core_only = (i < 24) ? (k / 12) : ($urandom_range(99, 0) < core_only_pct);
      it.dbgboot   = ((boot0 + i) % 4 == 0);
      it.vec_sel   = ((boot0 + i) % 4 == 0) ? 0 : ((boot0 + i) % 4 - 1);   // 0 IRAM, 1 ROM, 2 other
      finish_item(it);
    end
  endtask
endclass

// debugger freezes: every target state x every length bucket in turn (1, 2-15, 16-63,
// 64-200 cycles), aimed at bus / trap / redirect / use-stall states; gaps random
class stall_seq extends uvm_sequence #(ctl_item);
  `uvm_object_utils(stall_seq)
  int unsigned n = 40;
  int unsigned gap_min = 40, gap_max = 500;
  function new(string name = "stall_seq");
    super.new(name);
  endfunction
  task body();
    cstate_e st [11] = '{ST_ANY, ST_IFU_WAIT, ST_LSU_RD_WAIT, ST_LSU_WR_WAIT, ST_LSU_HELD, ST_LSU_DONE,
                         ST_TRAP_M, ST_REDIRECT, ST_INT_PENDING, ST_MRET_M, ST_LOAD_D};
    int unsigned lmin [4] = '{1, 2, 16, 64};
    int unsigned lmax [4] = '{1, 15, 63, 200};
    int          s0 = $urandom_range(10, 0);
    ctl_item     it;
    for (int i = 0; i < n; i++) begin
      int k = (i + s0) % 11;
      int b = (i / 11) % 4;
      it = ctl_item::type_id::create("it");
      start_item(it);
      if (!it.randomize() with { is_reset == 0; delay inside {[gap_min:gap_max]}; max_wait inside {[20:2000]}; })
        `uvm_error("RAND", "stall item")
      it.target = st[k];
      it.len = $urandom_range(lmax[b], lmin[b]);
      finish_item(it);
    end
  endtask
endclass

// ---------------------------------------------------------------------------
// interrupt agent: random requests, PC-triggered requests, acknowledge by the handler
// ---------------------------------------------------------------------------
class irq_item extends uvm_sequence_item;
  `uvm_object_utils(irq_item)
  rand bit [2:0]    mask;              // {MEI, MTI, MSI}
  rand int unsigned delay;
  rand bit          glitch;            // drop again after glitch_len cycles (no acknowledge)
  rand int unsigned glitch_len;
  cstate_e          target = ST_ANY;   // raise when the core is in this state (or after max_wait)
  int unsigned      max_wait = 2000;
  bit [31:0]        states_at;
  constraint c_def { mask != 0; delay inside {[20:2000]}; glitch_len inside {[1:6]}; }
  function new(string name = "irq_item");
    super.new(name);
  endfunction
endclass

class irq_driver extends uvm_driver #(irq_item);
  `uvm_component_utils(irq_driver)
  virtual core_irq_if   vif;
  virtual core_probe_if pvif;
  uvm_analysis_imp #(ahb_xfer, irq_driver) bus_imp;
  uvm_analysis_port #(irq_item) ap;
  core_cfg   cfg;
  bit [31:0] trig_pc [$];
  bit [ 2:0] trig_mask [$];
  bit        trig_fired [$];
  bit [ 2:0] lines;                    // {MEI, MTI, MSI}
  bit [ 2:0] ack_pending;
  int unsigned n_raise, n_ack, n_trig, n_glitch;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
    ap = new("ap", this);
  endfunction

  // the handler acknowledges by writing 1 << cause to L_IRQ_ACK
  function void write(ahb_xfer x);
    if (x.prot[0] && x.write && !x.resp && x.addr == L_IRQ_ACK) begin
      if (x.wdata[11]) ack_pending[2] = 1'b1;
      if (x.wdata[7])  ack_pending[1] = 1'b1;
      if (x.wdata[3])  ack_pending[0] = 1'b1;
      n_ack++;
    end
  endfunction

  function void drive_lines();
    vif.cb.MExtInt   <= lines[2];
    vif.cb.MTimerInt <= lines[1];
    vif.cb.MSwInt    <= lines[0];
  endfunction

  // background: MTIME, acknowledges, PC triggers
  task background();
    bit [63:0] mtime = 64'h0000_0000_FFFF_F000;    // crosses the 32-bit boundary early
    bit        was_rst;
    forever begin
      @(pvif.pcb);
      mtime = mtime + 1;
      vif.cb.MTIME <= mtime;
      if (pvif.pcb.core_rst_n !== 1'b1) begin
        if (!was_rst) foreach (trig_fired[i]) trig_fired[i] = 1'b0;    // re-armed after a reset
        was_rst = 1'b1;
        continue;
      end
      was_rst = 1'b0;
      if (ack_pending != 0) begin
        lines &= ~ack_pending;
        ack_pending = 0;
        drive_lines();
      end
      foreach (trig_pc[i])
        if (!trig_fired[i] && pvif.pcb.PCE == trig_pc[i]) begin
          trig_fired[i] = 1'b1;
          lines |= trig_mask[i];
          drive_lines();
          n_trig++;
          begin
            irq_item t = irq_item::type_id::create("t");
            t.mask = trig_mask[i];
            t.states_at = probe_states(pvif);
            ap.write(t);
          end
        end
    end
  endtask

  task run_phase(uvm_phase phase);
    irq_item it;
    lines = 0;
    drive_lines();
    fork background(); join_none
    forever begin
      seq_item_port.get_next_item(it);
      repeat (it.delay) @(pvif.pcb);
      begin
        int unsigned w = 0;
        it.states_at = probe_states(pvif);
        while (!it.states_at[it.target] && w < it.max_wait) begin
          @(pvif.pcb);
          it.states_at = probe_states(pvif);
          w++;
        end
      end
      lines |= it.mask;
      drive_lines();
      n_raise++;
      if (it.glitch) begin
        n_glitch++;
        repeat (it.glitch_len) @(pvif.pcb);
        lines &= ~it.mask;
        drive_lines();
      end
      ap.write(it);
      seq_item_port.item_done();
    end
  endtask

  function void report_phase(uvm_phase phase);
    `uvm_info("IRQ", $sformatf("requests %0d (glitches %0d), PC triggers fired %0d of %0d, acknowledges %0d",
              n_raise, n_glitch, n_trig, trig_pc.size(), n_ack), UVM_LOW)
  endfunction
endclass

class irq_agent extends uvm_agent;
  `uvm_component_utils(irq_agent)
  uvm_sequencer #(irq_item) sqr;
  irq_driver drv;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    sqr = uvm_sequencer #(irq_item)::type_id::create("sqr", this);
    drv = irq_driver::type_id::create("drv", this);
  endfunction
  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass

// interrupt requests: every line combination x every context in turn (running with MIE
// on / off, IFU wait, LSU wait, freeze, in the handler, during / right after a reset); then
// random; glitches (dropped before service) at glitch_pct
class irq_random_seq extends uvm_sequence #(irq_item);
  `uvm_object_utils(irq_random_seq)
  int unsigned n = 60;
  int unsigned gap_min = 60, gap_max = 700, glitch_pct = 10;
  bit          has_resets;             // resets come early in the test: aim at them first
  function new(string name = "irq_random_seq");
    super.new(name);
  endfunction
  task body();
    cstate_e ctx [7] = '{ST_BOOTCYCLE, ST_MIE_ON, ST_ANY, ST_IFU_WAIT, ST_LSU_RD_WAIT, ST_EXT_STALL, ST_IN_HANDLER};
    int      c0 = has_resets ? 0 : 1;      // no resets in this test: no requests aimed at one
    irq_item it;
    for (int i = 0; i < n; i++) begin
      it = irq_item::type_id::create("it");
      start_item(it);
      if (!it.randomize() with { delay inside {[gap_min:gap_max]};
                                 glitch dist {1 := glitch_pct, 0 := 100 - glitch_pct}; })
        `uvm_error("RAND", "irq item")
      if (i < 7 * (7 - c0)) begin
        it.mask = (i % 7) + 1;
        it.target = ctx[c0 + (i / 7)];
        if (it.target == ST_BOOTCYCLE) it.max_wait = 20000;    // until the next reset
      end
      finish_item(it);
    end
  endtask
endclass
