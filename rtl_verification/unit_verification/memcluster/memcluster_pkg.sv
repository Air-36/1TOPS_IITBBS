// =============================================================================
// memcluster bench: the core's memory-side cluster, wired as in datapath.v
//   ifu_bus  ahbinterface #(0)   instruction fetch
//   lsu_bus  ahbinterface #(1)   load / store
//   ebu_inst ebu                 arbiter onto one AHB-Lite master port (N3 hold, R15)
// on one AHB-Lite bus with the reactive slave (random waits, ERROR windows), the master
// port checker (incl. the hold rule E4) and the IFU / LSU client models of ahbif_pkg.
//
// Two couplings of the clients (probe.couple):
//   coupled   (core-like) an LSU wait stalls the IFU and holds a redirect back, exactly as
//             hazard.v does (StallIFU = LSUStallM | ..., FlushD = ~LSUStallM & ...). The
//             LSU's request cycle is an LSU stall, so the IFU never requests together with a
//             fresh LSU request: the EBU's contention / replay path cannot be reached. This
//             is checked here (it backs the core-level coverage waiver W-C2).
//   decoupled the IFU is stalled and redirected independently of the LSU, so the arbiter
//             sees both requests at once and the replay path runs (it is dead logic inside
//             the core, but it is verified here so that a later change to the hazard unit
//             cannot wake up an unverified path).
// Checks: AHB rules (ahb_master_checker), the IFU and LSU client contracts (ahbif_pkg),
// LSUCommit only while an LSU address phase is held on the bus, and (coupled) no
// contention / replay.
// =============================================================================
`timescale 1ns/1ps
interface ebu_probe_if (input logic clk);
  logic       couple;               // set by the test
  logic       rst_n;
  logic       hold_valid, ifu_hold_stale, IFUReq, LSUReq, IFU_saved_valid, lsu_data_phase, LSUCommit;
  logic [1:0] hold_owner, fresh_owner;
  logic       HREADY;
  logic [1:0] HTRANS;
  logic [3:0] HPROT;
  logic       ifu_busstall, lsu_busstall;
  clocking pcb @(posedge clk);
    default input #1step;
    input rst_n, hold_valid, ifu_hold_stale, IFUReq, LSUReq, IFU_saved_valid, lsu_data_phase, LSUCommit,
          hold_owner, fresh_owner, HREADY, HTRANS, HPROT, ifu_busstall, lsu_busstall;
  endclocking
endinterface

package memcluster_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import ahb_vip_pkg::*;
  import ahbif_pkg::*;

  // EBU event coverage and checks
  class ebu_monitor extends uvm_component;
    `uvm_component_utils(ebu_monitor)
    virtual ebu_probe_if vif;
    int unsigned n_err, n_replay, n_contend, n_stale, n_hold_i, n_hold_l;

    covergroup cg_ebu with function sample(bit hold_ifu, bit hold_lsu, bit stale, bit replay, bit lsu_win,
                                           bit commit, bit ifu_in_lsu_dp);
      option.per_instance = 1;
      cp_hold_ifu: coverpoint hold_ifu { bins hit = {1}; }      // IFU address phase held (HREADY low)
      cp_hold_lsu: coverpoint hold_lsu { bins hit = {1}; }      // LSU address phase held
      cp_stale:    coverpoint stale    { bins hit = {1}; }      // held fetch dropped (IFU moved on)
      cp_replay:   coverpoint replay   { bins hit = {1}; }      // saved IFU request replayed
      cp_lsu_win:  coverpoint lsu_win  { bins hit = {1}; }      // both request, LSU wins
      cp_commit:   coverpoint commit   { bins hit = {1}; }      // LSUCommit asserted
      cp_ifu_ldp:  coverpoint ifu_in_lsu_dp { bins hit = {1}; } // IFU requests in the LSU's data phase
    endgroup
    // the same events in the core-like coupling (the reachable ones)
    covergroup cg_ebu_core with function sample(bit hold_ifu, bit hold_lsu, bit stale, bit commit);
      option.per_instance = 1;
      cp_hold_ifu: coverpoint hold_ifu { bins hit = {1}; }
      cp_hold_lsu: coverpoint hold_lsu { bins hit = {1}; }
      cp_stale:    coverpoint stale    { bins hit = {1}; }
      cp_commit:   coverpoint commit   { bins hit = {1}; }
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_ebu = new();
      cg_ebu_core = new();
    endfunction

    task run_phase(uvm_phase phase);
      bit h_i, h_l, st, rp, lw, cm, il;
      forever begin
        @(vif.pcb);
        if (vif.pcb.rst_n !== 1'b1) continue;
        h_i = !vif.pcb.hold_valid && !vif.pcb.HREADY && vif.pcb.HTRANS[1] && vif.pcb.fresh_owner == 2'd1;
        h_l = !vif.pcb.hold_valid && !vif.pcb.HREADY && vif.pcb.HTRANS[1] && vif.pcb.fresh_owner == 2'd3;
        st  = vif.pcb.ifu_hold_stale && vif.pcb.HREADY;
        rp  = !vif.pcb.hold_valid && vif.pcb.HREADY && vif.pcb.fresh_owner == 2'd2;
        lw  = !vif.pcb.hold_valid && vif.pcb.LSUReq && vif.pcb.IFUReq;
        cm  = vif.pcb.LSUCommit;
        il  = vif.pcb.IFUReq && vif.pcb.lsu_data_phase;
        if (h_i) n_hold_i++;
        if (h_l) n_hold_l++;
        if (st)  n_stale++;
        if (rp)  n_replay++;
        if (lw)  n_contend++;
        if (h_i || h_l || st || rp || lw || cm || il) cg_ebu.sample(h_i, h_l, st, rp, lw, cm, il);
        if (vif.couple === 1'b1) begin
          if (h_i || h_l || st || cm) cg_ebu_core.sample(h_i, h_l, st, cm);
          if (lw || rp || vif.pcb.IFU_saved_valid) begin
            n_err++;
            if (n_err <= 10)
              `uvm_error("EBU_CHECK", $sformatf("core-like coupling: %s seen; the core can reach the EBU contention / replay path (waiver W-C2 is wrong)",
                         lw ? "IFU and LSU requesting together" : "an IFU replay"))
          end
        end
        // LSUCommit means an LSU address phase is on the bus and held
        if (cm && !(vif.pcb.HTRANS == 2'b10 && vif.pcb.HPROT[0] == 1'b1)) begin
          n_err++;
          if (n_err <= 10)
            `uvm_error("EBU_CHECK", $sformatf("LSUCommit = 1 but the bus shows HTRANS %b HPROT %b", vif.pcb.HTRANS, vif.pcb.HPROT))
        end
      end
    endtask

    function void report_phase(uvm_phase phase);
      `uvm_info("EBU_MON", $sformatf("held IFU %0d, held LSU %0d, stale drops %0d, contention %0d, replays %0d; coverage %.1f%% (core-like %.1f%%)",
                n_hold_i, n_hold_l, n_stale, n_contend, n_replay, cg_ebu.get_inst_coverage(),
                cg_ebu_core.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  class memcluster_env extends uvm_env;
    `uvm_component_utils(memcluster_env)
    ahbif_cfg        cfg;
    ahb_slave_cfg    scfg;
    ahb_mem          mem;
    ahb_slave_driver slv;
    ahb_monitor      mon;
    ahb_data_filter  flt;
    ifu_client       ifu;
    lsu_client       lsu;
    ebu_monitor      ebm;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    function void build_phase(uvm_phase phase);
      virtual ahb_if b;
      virtual ahbif_client_if ci, cl;
      virtual ebu_probe_if p;
      super.build_phase(phase);
      if (!uvm_config_db #(ahbif_cfg)::get(this, "", "cfg", cfg)) cfg = ahbif_cfg::type_id::create("cfg");
      if (!uvm_config_db #(virtual ahb_if)::get(this, "", "bus", b) ||
          !uvm_config_db #(virtual ahbif_client_if)::get(this, "", "cli_ifu", ci) ||
          !uvm_config_db #(virtual ahbif_client_if)::get(this, "", "cli_lsu", cl) ||
          !uvm_config_db #(virtual ebu_probe_if)::get(this, "", "probe", p))
        `uvm_fatal("NOVIF", "interfaces not set")
      scfg = ahb_slave_cfg::type_id::create("scfg");
      mem  = new();
      slv  = ahb_slave_driver::type_id::create("slv", this);
      mon  = ahb_monitor::type_id::create("mon", this);
      flt  = ahb_data_filter::type_id::create("flt", this);
      ifu  = ifu_client::type_id::create("ifu", this);
      lsu  = lsu_client::type_id::create("lsu", this);
      ebm  = ebu_monitor::type_id::create("ebm", this);
      slv.vif = b; slv.cfg = scfg; slv.mem = mem; mon.vif = b;
      ifu.vif = ci; ifu.cfg = cfg; ifu.mem = mem; ifu.scfg = scfg;
      lsu.vif = cl; lsu.cfg = cfg; lsu.mem = mem; lsu.scfg = scfg;
      ebm.vif = p;
      for (bit [31:0] a = cfg.code_lo; a <= cfg.code_hi; a += 4) mem.wr_word(a, a ^ 32'h5A5A_0000);
      for (bit [31:0] a = cfg.data_lo; a <= cfg.data_hi; a += 4) mem.wr_word(a, $urandom());
      scfg.add_err_window(cfg.err_lo, cfg.err_hi);
    endfunction
    function void connect_phase(uvm_phase phase);
      mon.ap.connect(flt.analysis_export);
      flt.ap.connect(lsu.xf.analysis_export);
    endfunction
  endclass

  class memcluster_base_test extends uvm_test;
    `uvm_component_utils(memcluster_base_test)
    memcluster_env env;
    ahbif_cfg cfg;
    bit couple = 1'b1;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void configure();
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      cfg = ahbif_cfg::type_id::create("cfg");
      uvm_config_db #(ahbif_cfg)::set(this, "env", "cfg", cfg);
      env = memcluster_env::type_id::create("env", this);
    endfunction
    function void end_of_elaboration_phase(uvm_phase phase);
      env.scfg.set_waits(0, 4, 5);
      cfg.stall_pct = 20; cfg.flush_pct = 6; cfg.req_pct = 30; cfg.b2b_pct = 40;
      configure();
      env.ebm.vif.couple = couple;
    endfunction
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      repeat (cfg.cycles) @(posedge env.ebm.vif.clk);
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

  // core-like coupling, random waits / errors
  class memcluster_coupled_test extends memcluster_base_test;
    `uvm_component_utils(memcluster_coupled_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
      couple = 1'b1;
    endfunction
  endclass

  // independent IFU / LSU: contention and replay
  class memcluster_decoupled_test extends memcluster_base_test;
    `uvm_component_utils(memcluster_decoupled_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
      couple = 1'b0;
    endfunction
    virtual function void configure();
      cfg.req_pct = 45;
    endfunction
  endclass

  // zero wait states (single-cycle memory)
  class memcluster_zero_wait_test extends memcluster_base_test;
    `uvm_component_utils(memcluster_zero_wait_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
      couple = 1'b1;
    endfunction
    virtual function void configure();
      env.scfg.set_waits(0, 0);
    endfunction
  endclass
endpackage

module memcluster_tb;
  import uvm_pkg::*;
  import memcluster_pkg::*;
  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;
  initial begin
    repeat (4) @(posedge clk);
    #2 rst_n = 1'b1;
  end

  ahb_if          bus (clk);
  ahbif_client_if cli_i (clk), cli_l (clk);
  ebu_probe_if    probe (clk);
  assign bus.HRESETn = rst_n;
  assign cli_i.rst_n = rst_n;  assign cli_l.rst_n = rst_n;  assign probe.rst_n = rst_n;

  // core-like coupling of the IFU to the LSU (hazard.v)
  wire lsu_wait = (probe.couple === 1'b1) && cli_l.BusStall;
  assign cli_i.StallEff = cli_i.Stall | lsu_wait;
  assign cli_i.FlushEff = cli_i.Flush & ~lsu_wait;
  assign cli_l.StallEff = 1'b0;
  assign cli_l.FlushEff = cli_l.Flush;

  wire [31:0] IFUHADDR, LSUHADDR, LSUHWDATA;
  wire [ 1:0] IFUHTRANS, LSUHTRANS;
  wire [ 2:0] IFUHSIZE, LSUHSIZE;
  wire [ 3:0] LSUHWSTRB;
  wire        IFUHREADY, LSUHREADY, LSUHWRITE, LSUCommit;

  ahbinterface #(1'b0) ifu_bus (
    .HCLK(clk), .HRESETn(rst_n), .Flush(cli_i.FlushEff), .Stall(cli_i.StallEff), .Req(1'b1),
    .Write(1'b0), .Addr(cli_i.Addr), .Size(3'b010), .ByteMask(4'b1111), .WriteData(32'd0),
    .FetchBuffer(cli_i.FetchBuffer), .BusStall(cli_i.BusStall), .Addr_DataPhase(cli_i.Addr_DataPhase),
    .DataPhase(cli_i.DataPhase), .Busy(cli_i.Busy), .BusErr(cli_i.BusErr), .HTRANS(IFUHTRANS),
    .HWRITE(), .HADDR(IFUHADDR), .HSIZE(IFUHSIZE), .HWDATA(), .HWSTRB(), .HRDATA(bus.HRDATA),
    .HREADY(IFUHREADY), .HRESP(bus.HRESP));
  ahbinterface #(1'b1) lsu_bus (
    .HCLK(clk), .HRESETn(rst_n), .Flush(cli_l.Flush), .Stall(1'b0), .Req(cli_l.Req),
    .Write(cli_l.Write), .Addr(cli_l.Addr), .Size(cli_l.Size), .ByteMask(cli_l.ByteMask),
    .WriteData(cli_l.WriteData), .FetchBuffer(cli_l.FetchBuffer), .BusStall(cli_l.BusStall),
    .Addr_DataPhase(cli_l.Addr_DataPhase), .DataPhase(cli_l.DataPhase), .Busy(cli_l.Busy),
    .BusErr(cli_l.BusErr), .HTRANS(LSUHTRANS), .HWRITE(LSUHWRITE), .HADDR(LSUHADDR), .HSIZE(LSUHSIZE),
    .HWDATA(LSUHWDATA), .HWSTRB(LSUHWSTRB), .HRDATA(bus.HRDATA), .HREADY(LSUHREADY), .HRESP(bus.HRESP));
  ebu ebu_inst (
    .HCLK(clk), .HRESETn(rst_n), .IFUHADDR(IFUHADDR), .IFUHTRANS(IFUHTRANS), .IFUHSIZE(IFUHSIZE),
    .IFUWant(~cli_i.StallEff), .IFUHREADY(IFUHREADY), .LSUHADDR(LSUHADDR), .LSUHTRANS(LSUHTRANS),
    .LSUHWRITE(LSUHWRITE), .LSUHSIZE(LSUHSIZE), .LSUHWDATA(LSUHWDATA), .LSUHWSTRB(LSUHWSTRB),
    .LSUHREADY(LSUHREADY), .LSUCommit(LSUCommit), .HADDR(bus.HADDR), .HWDATA(bus.HWDATA),
    .HWSTRB(bus.HWSTRB), .HWRITE(bus.HWRITE), .HSIZE(bus.HSIZE), .HBURST(bus.HBURST), .HPROT(bus.HPROT),
    .HTRANS(bus.HTRANS), .HMASTLOCK(bus.HMASTLOCK), .HREADY(bus.HREADY));

  assign cli_i.BufValid = ifu_bus.fetch_buf_valid;
  assign cli_l.BufValid = 1'b0;
  assign probe.hold_valid = ebu_inst.hold_valid;
  assign probe.hold_owner = ebu_inst.hold_owner;
  assign probe.ifu_hold_stale = ebu_inst.ifu_hold_stale;
  assign probe.fresh_owner = ebu_inst.fresh_owner;
  assign probe.IFUReq = ebu_inst.IFUReq;
  assign probe.LSUReq = ebu_inst.LSUReq;
  assign probe.IFU_saved_valid = ebu_inst.IFU_saved_valid;
  assign probe.lsu_data_phase = ebu_inst.lsu_data_phase;
  assign probe.LSUCommit = LSUCommit;
  assign probe.HREADY = bus.HREADY;
  assign probe.HTRANS = bus.HTRANS;
  assign probe.HPROT = bus.HPROT;
  assign probe.ifu_busstall = cli_i.BusStall;
  assign probe.lsu_busstall = cli_l.BusStall;

  ahb_master_checker #(.NAME("core_bus")) chk (
    .clk(clk), .HRESETn(rst_n), .master_rst_n(rst_n), .HADDR(bus.HADDR), .HTRANS(bus.HTRANS),
    .HWRITE(bus.HWRITE), .HSIZE(bus.HSIZE), .HBURST(bus.HBURST), .HMASTLOCK(bus.HMASTLOCK),
    .HWDATA(bus.HWDATA), .HWSTRB(bus.HWSTRB), .HREADY(bus.HREADY), .HRESP(bus.HRESP));

  initial begin
    probe.couple = 1'b1;
    uvm_config_db #(virtual ahb_if)::set(null, "*", "bus", bus);
    uvm_config_db #(virtual ahbif_client_if)::set(null, "*", "cli_ifu", cli_i);
    uvm_config_db #(virtual ahbif_client_if)::set(null, "*", "cli_lsu", cli_l);
    uvm_config_db #(virtual ebu_probe_if)::set(null, "*", "probe", probe);
    run_test("memcluster_coupled_test");
  end
endmodule
