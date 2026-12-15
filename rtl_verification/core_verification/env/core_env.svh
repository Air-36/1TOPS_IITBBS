// =============================================================================
// core_env.svh - environment coverage, the environment, and the tests
// =============================================================================
`uvm_analysis_imp_decl(_ctl)
`uvm_analysis_imp_decl(_irq)
`uvm_analysis_imp_decl(_bus)

// ---------------------------------------------------------------------------
// coverage of what happened around the core (complements coverage/fcov/core_cov.sv, which
// is bound inside the core and samples the pipeline itself)
// ---------------------------------------------------------------------------
class core_env_coverage extends uvm_component;
  `uvm_component_utils(core_env_coverage)
  uvm_analysis_imp_ctl #(ctl_item, core_env_coverage) ctl_imp;
  uvm_analysis_imp_irq #(irq_item, core_env_coverage) irq_imp;
  uvm_analysis_imp_bus #(ahb_xfer, core_env_coverage) bus_imp;

  typedef enum int {WB_0, WB_1, WB_2_3, WB_4_7, WB_8_15, WB_16_UP} wb_e;
  function wb_e wbk(int unsigned n);
    if (n == 0) return WB_0;
    if (n == 1) return WB_1;
    if (n <= 3) return WB_2_3;
    if (n <= 7) return WB_4_7;
    if (n <= 15) return WB_8_15;
    return WB_16_UP;
  endfunction
  typedef enum int {BS_DEBUGGER, BS_ROM, BS_IRAM, BS_OTHER} bsrc_e;

  // reset: kind x the state the core was in x where it boots
  covergroup cg_reset with function sample(bit core_only, cstate_e st, bsrc_e b, int unsigned len);
    option.per_instance = 1;
    cp_kind: coverpoint core_only { bins full = {0}; bins core_only = {1}; }
    cp_st: coverpoint st {
      bins s[] = {ST_ANY, ST_IFU_WAIT, ST_LSU_RD_WAIT, ST_LSU_WR_WAIT, ST_LSU_HELD, ST_LSU_DONE, ST_TRAP_M,
                  ST_MRET_M, ST_EXT_STALL, ST_IN_HANDLER, ST_BOOTCYCLE, ST_ERR_RESP};
      ignore_bins other = {ST_REDIRECT, ST_INT_PENDING, ST_LOAD_D, ST_MIE_ON};
    }
    cp_boot: coverpoint b;
    cp_len: coverpoint len { bins one = {1}; bins short_ = {[2:5]}; bins long_ = {[6:$]}; }
    x_kind_st: cross cp_kind, cp_st;
    x_kind_boot: cross cp_kind, cp_boot;
  endgroup

  // debugger freeze: state at the start x length
  covergroup cg_stall with function sample(cstate_e st, int unsigned len);
    option.per_instance = 1;
    cp_st: coverpoint st {
      bins s[] = {ST_ANY, ST_IFU_WAIT, ST_LSU_RD_WAIT, ST_LSU_WR_WAIT, ST_LSU_HELD, ST_LSU_DONE, ST_TRAP_M,
                  ST_REDIRECT, ST_INT_PENDING, ST_MRET_M, ST_LOAD_D};
      ignore_bins other = {ST_EXT_STALL, ST_IN_HANDLER, ST_BOOTCYCLE, ST_ERR_RESP, ST_MIE_ON};
    }
    cp_len: coverpoint len { bins one = {1}; bins short_ = {[2:15]}; bins long_ = {[16:63]}; bins very_long = {[64:$]}; }
    x: cross cp_st, cp_len;
  endgroup

  // interrupt requests: which lines x what the core was doing
  typedef enum int {IC_RUN, IC_MIE_OFF, IC_IFU_WAIT, IC_LSU_WAIT, IC_EXT_STALL, IC_IN_HANDLER, IC_RESET} ictx_e;
  covergroup cg_irq with function sample(bit [2:0] mask, ictx_e c, bit glitch);
    option.per_instance = 1;
    cp_mask: coverpoint mask { bins m[] = {[1:7]}; }
    cp_ctx: coverpoint c;
    cp_glitch: coverpoint glitch { bins held = {0}; bins dropped_unserved = {1}; }
    x_mask_ctx: cross cp_mask, cp_ctx {
      ignore_bins multi_rare = binsof(cp_mask) intersect {3, 5, 6, 7} && binsof(cp_ctx) intersect {IC_RESET};
    }
  endgroup

  // bus transfers at the core port
  covergroup cg_bus with function sample(bit data, bit wr, bit [2:0] sz, wb_e w, bit err, bit b2b);
    option.per_instance = 1;
    cp_own:  coverpoint data { bins fetch = {0}; bins data = {1}; }
    cp_wr:   coverpoint wr;
    cp_sz:   coverpoint sz { bins b = {0}; bins h = {1}; bins w = {2}; }
    cp_w:    coverpoint w;
    cp_err:  coverpoint err;
    cp_b2b:  coverpoint b2b;
    x_own_w: cross cp_own, cp_w;
    x_data:  cross cp_wr, cp_sz, cp_w iff (data);
    x_err:   cross cp_own, cp_wr, cp_err { ignore_bins fetch_wr = binsof(cp_own.fetch) && binsof(cp_wr) intersect {1}; }
    x_b2b:   cross cp_own, cp_b2b;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ctl_imp = new("ctl_imp", this);
    irq_imp = new("irq_imp", this);
    bus_imp = new("bus_imp", this);
    cg_reset = new(); cg_stall = new(); cg_irq = new(); cg_bus = new();
  endfunction

  function void write_ctl(ctl_item t);
    cstate_e st = t.states_at[t.target] ? t.target : ST_ANY;
    if (t.is_reset)
      cg_reset.sample(t.core_only, st, t.dbgboot ? BS_DEBUGGER : (t.vec_sel == 1) ? BS_ROM :
                      (t.vec_sel == 2) ? BS_OTHER : BS_IRAM, t.len);
    else
      cg_stall.sample(st, t.len);
  endfunction

  function void write_irq(irq_item t);
    ictx_e c;
    if      (t.states_at[ST_BOOTCYCLE])   c = IC_RESET;
    else if (t.states_at[ST_EXT_STALL])   c = IC_EXT_STALL;
    else if (t.states_at[ST_LSU_RD_WAIT] || t.states_at[ST_LSU_WR_WAIT]) c = IC_LSU_WAIT;
    else if (t.states_at[ST_IFU_WAIT])    c = IC_IFU_WAIT;
    else if (t.states_at[ST_IN_HANDLER])  c = IC_IN_HANDLER;
    else if (!t.states_at[ST_MIE_ON])     c = IC_MIE_OFF;
    else                                   c = IC_RUN;
    cg_irq.sample(t.mask, c, t.glitch);
  endfunction

  function void write_bus(ahb_xfer x);
    cg_bus.sample(x.prot[0], x.write, x.size, wbk(x.waits), x.resp, x.b2b);
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("ENV_COV", $sformatf("resets %.1f%%  freezes %.1f%%  interrupt requests %.1f%%  bus %.1f%%",
              cg_reset.get_inst_coverage(), cg_stall.get_inst_coverage(), cg_irq.get_inst_coverage(),
              cg_bus.get_inst_coverage()), UVM_NONE)
  endfunction
endclass

// end of program: the store of 1 to TOHOST
class tohost_watch extends uvm_subscriber #(ahb_xfer);
  `uvm_component_utils(tohost_watch)
  bit        done;
  bit [31:0] value;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void write(ahb_xfer t);
    if (t.prot[0] && t.write && !t.resp && t.addr == L_TOHOST && t.wdata != 0) begin
      done = 1'b1;
      value = t.wdata;
    end
  endfunction
endclass

// ---------------------------------------------------------------------------
class core_env extends uvm_env;
  `uvm_component_utils(core_env)
  core_cfg          cfg;
  prog_gen          gen;
  ahb_mem           mem, pristine;
  ahb_slave_cfg     scfg;
  ahb_slave_driver  slv;
  ahb_monitor       amon;
  irq_agent         irqa;
  ctl_agent         ctla;
  core_monitor      cmon;
  core_scoreboard   sb;
  core_env_coverage cov;
  tohost_watch      th;
  virtual ahb_if        ahb_vif;
  virtual core_ctl_if   ctl_vif;
  virtual core_irq_if   irq_vif;
  virtual core_probe_if probe_vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(core_cfg)::get(this, "", "cfg", cfg)) cfg = core_cfg::type_id::create("cfg");
    if (!uvm_config_db #(virtual ahb_if)::get(this, "", "ahb", ahb_vif) ||
        !uvm_config_db #(virtual core_ctl_if)::get(this, "", "ctl", ctl_vif) ||
        !uvm_config_db #(virtual core_irq_if)::get(this, "", "irq", irq_vif) ||
        !uvm_config_db #(virtual core_probe_if)::get(this, "", "probe", probe_vif))
      `uvm_fatal("NOVIF", "core environment interfaces not set")
    // the program
    gen = new(cfg);
    gen.generate_program();
    `uvm_info("PROG_GEN", gen.summary(), UVM_LOW)
    mem = new();
    foreach (gen.image[a]) mem.words[a] = gen.image[a];
    pristine = mem.clone();
    // components
    scfg = ahb_slave_cfg::type_id::create("scfg");
    scfg.wait_min = '{cfg.wait_min, cfg.wait_min};
    scfg.wait_max = '{cfg.wait_max, cfg.wait_max};
    scfg.long_pct = '{cfg.long_pct, cfg.long_pct};
    if (cfg.err_windows) begin
      scfg.add_err_window(L_FERR_LO, L_FERR_HI);
      scfg.add_err_window(L_DERR_LO, L_DERR_HI);
    end
    slv  = ahb_slave_driver::type_id::create("slv", this);
    amon = ahb_monitor::type_id::create("amon", this);
    irqa = irq_agent::type_id::create("irqa", this);
    ctla = ctl_agent::type_id::create("ctla", this);
    cmon = core_monitor::type_id::create("cmon", this);
    sb   = core_scoreboard::type_id::create("sb", this);
    cov  = core_env_coverage::type_id::create("cov", this);
    th   = tohost_watch::type_id::create("th", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    slv.vif = ahb_vif; slv.cfg = scfg; slv.mem = mem;
    amon.vif = ahb_vif;
    cmon.vif = probe_vif;
    irqa.drv.vif = irq_vif; irqa.drv.pvif = probe_vif; irqa.drv.cfg = cfg;
    irqa.drv.trig_pc = gen.trig_pc; irqa.drv.trig_mask = gen.trig_mask;
    foreach (gen.trig_pc[i]) irqa.drv.trig_fired.push_back(1'b0);
    ctla.rst_drv.vif = ctl_vif;   ctla.rst_drv.pvif = probe_vif;
    ctla.stall_drv.vif = ctl_vif; ctla.stall_drv.pvif = probe_vif;
    sb.vif = probe_vif; sb.cfg = cfg; sb.pristine = pristine; sb.slave_mem = mem;
    sb.iss = new();
    sb.iss.mem = pristine.words;
    if (cfg.err_windows) begin
      sb.iss.err_lo.push_back(L_FERR_LO); sb.iss.err_hi.push_back(L_FERR_HI);
      sb.iss.err_lo.push_back(L_DERR_LO); sb.iss.err_hi.push_back(L_DERR_HI);
    end
    amon.ap.connect(sb.bus_fifo.analysis_export);
    amon.ap.connect(irqa.drv.bus_imp);
    amon.ap.connect(cov.bus_imp);
    amon.ap.connect(th.analysis_export);
    cmon.ap.connect(sb.ev_fifo.analysis_export);
    ctla.rst_drv.ap.connect(cov.ctl_imp);
    ctla.stall_drv.ap.connect(cov.ctl_imp);
    irqa.drv.ap.connect(cov.irq_imp);
  endfunction
endclass

// ---------------------------------------------------------------------------
// tests
// ---------------------------------------------------------------------------
class core_base_test extends uvm_test;
  `uvm_component_utils(core_base_test)
  core_env env;
  core_cfg cfg;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  // each test sets its configuration here
  virtual function void configure();
  endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    cfg = core_cfg::type_id::create("cfg");
    configure();
    uvm_config_db #(core_cfg)::set(this, "env", "cfg", cfg);
    env = core_env::type_id::create("env", this);
  endfunction

  task run_phase(uvm_phase phase);
    longint unsigned cyc;
    irq_random_seq   iseq;
    stall_seq        sseq;
    reset_seq        rseq;
    phase.raise_objection(this);
    // power-on reset (core and bus), boot from cfg.reset_vector
    env.ctl_vif.cb.core_rst_n <= 1'b0;
    env.ctl_vif.cb.bus_rst_n  <= 1'b0;
    env.ctl_vif.cb.DbgBoot    <= 1'b0;
    env.ctl_vif.cb.ResetVector <= cfg.reset_vector;
    repeat (5) @(env.ctl_vif.cb);
    env.ctl_vif.cb.core_rst_n <= 1'b1;
    env.ctl_vif.cb.bus_rst_n  <= 1'b1;
    if (cfg.irq_random) begin
      iseq = irq_random_seq::type_id::create("iseq");
      iseq.n = 1000; iseq.gap_min = cfg.irq_gap_min; iseq.gap_max = cfg.irq_gap_max; iseq.glitch_pct = cfg.glitch_pct;
      iseq.has_resets = (cfg.n_resets > 0);
      fork iseq.start(env.irqa.sqr); join_none
    end
    if (cfg.ext_stall) begin
      sseq = stall_seq::type_id::create("sseq");
      sseq.n = 1000; sseq.gap_min = cfg.stall_gap_min; sseq.gap_max = cfg.stall_gap_max;
      fork sseq.start(env.ctla.stall_sqr); join_none
    end
    if (cfg.n_resets > 0) begin
      rseq = reset_seq::type_id::create("rseq");
      rseq.n = cfg.n_resets; rseq.core_only_pct = cfg.core_only_pct;
      fork rseq.start(env.ctla.rst_sqr); join_none
    end
    cyc = 0;
    while (!env.th.done && cyc < cfg.max_cycles) begin
      @(env.ctl_vif.cb);
      cyc++;
    end
    if (!env.th.done)
      `uvm_error("CORE_TEST", $sformatf("the program did not finish in %0d cycles (no store to TOHOST)", cfg.max_cycles))
    else
      `uvm_info("CORE_TEST", $sformatf("program finished after %0d cycles (TOHOST = %0d)", cyc, env.th.value), UVM_LOW)
    repeat (60) @(env.ctl_vif.cb);
    phase.drop_objection(this);
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    if (rs.get_severity_count(UVM_ERROR) == 0 && rs.get_severity_count(UVM_FATAL) == 0)
      `uvm_info("TEST_RESULT", $sformatf("%s PASSED", get_type_name()), UVM_NONE)
    else
      `uvm_info("TEST_RESULT", $sformatf("%s FAILED", get_type_name()), UVM_NONE)
  endfunction
endclass

// configuration A: the core with a single-cycle memory (zero wait states, no errors), no
// interrupts, no resets, no debugger freezes: the instruction set and the pipeline
class core_ideal_test extends core_base_test;
  `uvm_component_utils(core_ideal_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  virtual function void configure();
    cfg.sweeps = SW_PAIRS | SW_CMP | SW_ALU | SW_X0 | SW_CSR | SW_RO | SW_NOWR | SW_HAZ;   // zero waits: every use stall happens
    cfg.n_instr = 11000;
    cfg.wait_min = 0; cfg.wait_max = 0; cfg.long_pct = 0;
  endfunction
endclass

// configuration B: AHB wait states (0..4, long tail), ERROR windows (access faults),
// debugger freezes
class core_bus_test extends core_base_test;
  `uvm_component_utils(core_bus_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  virtual function void configure();
    cfg.sweeps = SW_FAULTS | SW_HAZ | SW_SHADOW | SW_MRET | SW_CMP;
    cfg.n_instr = 6000;
    cfg.wait_min = 0; cfg.wait_max = 4; cfg.long_pct = 10;
    cfg.err_windows = 1; cfg.w_fault = 4;
    cfg.ext_stall = 1;
  endfunction
endclass

// configuration B: interrupts (random and on chosen instructions, nesting, vectored /
// direct) over wait states and freezes
class core_irq_test extends core_base_test;
  `uvm_component_utils(core_irq_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  virtual function void configure();
    cfg.sweeps = SW_FAULTS | SW_IRQ | SW_SHADOW | SW_MRET;
    cfg.n_instr = 4500;
    cfg.wait_min = 0; cfg.wait_max = 2; cfg.long_pct = 2;
    cfg.irq_en = 1; cfg.irq_triggers = 1; cfg.irq_random = 1; cfg.nesting = ($urandom_range(1, 0) == 1);
    cfg.irq_gap_min = 300; cfg.irq_gap_max = 2000;      // no interrupt storm
    cfg.err_windows = 1; cfg.w_fault = 2;               // interrupts meeting access faults
    cfg.w_irq_win = 6; cfg.w_irq_on = 6; cfg.w_mret = 2;
    cfg.ext_stall = 1; cfg.stall_gap_min = 200; cfg.stall_gap_max = 1500;
  endfunction
endclass

// configuration B: resets in the middle (core-only and full), aimed at bus / trap states,
// every boot source, with wait states, interrupts and freezes
class core_reset_test extends core_base_test;
  `uvm_component_utils(core_reset_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  virtual function void configure();
    cfg.sweeps = SW_FAULTS | SW_PAIRS;                  // faults first: each restart reaches them
    cfg.n_instr = 2500;
    cfg.wait_min = 0; cfg.wait_max = 4; cfg.long_pct = 3;
    cfg.irq_en = 1; cfg.irq_random = 1; cfg.w_irq_win = 4;
    cfg.ext_stall = 1;
    cfg.n_resets = 24; cfg.core_only_pct = 50;          // every state x kind once (reset_seq)
    cfg.err_windows = 1; cfg.w_fault = 8;               // ERROR responses to reset into
    cfg.w_exc = 8;                                      // traps to reset into
    cfg.reset_vector = ($urandom_range(1, 0) == 1) ? L_TRAMP_ROM : L_ENTRY;
  endfunction
endclass

// configuration B, everything at once
class core_stress_test extends core_base_test;
  `uvm_component_utils(core_stress_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  virtual function void configure();
    cfg.sweeps = SW_FAULTS | SW_HAZ | SW_SHADOW;
    cfg.n_instr = 6000;
    cfg.wait_min = 0; cfg.wait_max = 5; cfg.long_pct = 5;
    cfg.err_windows = 1; cfg.w_fault = 3;
    cfg.irq_en = 1; cfg.irq_triggers = 1; cfg.irq_random = 1; cfg.nesting = 1;
    cfg.irq_gap_min = 400; cfg.irq_gap_max = 2500;      // a storm would starve the program
    cfg.w_irq_win = 4; cfg.w_irq_on = 4;
    cfg.ext_stall = 1;
    cfg.n_resets = 2;
    cfg.reset_vector = L_TRAMP_OTH;
  endfunction
endclass
