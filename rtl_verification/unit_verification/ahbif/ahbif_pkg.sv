// =============================================================================
// ahbif unit bench (source/components/ahbinterface.v), both instantiations:
//   ifu_dut  IS_LSU = 0 (instruction fetch: always requesting, pipelined, fetch buffer)
//   lsu_dut  IS_LSU = 1 (load / store: one transfer per request, write data phase)
// Each sits alone on its own AHB-Lite bus with the reactive slave of ahb_vip_pkg (random
// wait states, ERROR windows) and the master-port checker.
//
// The stimulus comes from client models that behave like the pipeline around the unit
// (datapath.v / hazard.v):
//   IFU client: PC advances when the fetch is not stalled (Stall = StallIFU) and the bus
//     is ready (BusStall = IFUStallF); a redirect (Flush = FlushD) loads a new PC; the
//     decode stage takes FetchBuffer when DataPhase is 1 and it is not stalled / flushed.
//   LSU client: a request (Req, Write, Addr, Size, ByteMask, WriteData) is held until it
//     completes (Req & ~BusStall) or completes with ERROR (BusErr); then Req drops for at
//     least that cycle (LSUDoneM); Flush (TrapM) only with no request pending.
// Contract checks:
//   IFU: after reset / a redirect the next word delivered is the one at the new PC, then
//        PC+4, PC+8 ... (no word lost, repeated or out of order, also across stalls that
//        land on a completing fetch: fetch buffer); the word equals memory; BusErr = 1
//        exactly for words fetched from an ERROR window
//   LSU: each request makes exactly one bus transfer with its address, direction, size,
//        strobes and data; a read returns the slave's data on FetchBuffer in the
//        completion cycle; BusErr = 1 exactly for ERROR responses; Busy = 1 in the
//        completion cycle and 0 with no request
// The AHB hold rule (E4) is not checked on the IFU bus here: the IFU relies on the EBU to
// hold an address phase across a redirect (checked in the memcluster bench).
// =============================================================================
`timescale 1ns/1ps
interface ahbif_client_if (input logic clk);
  logic        rst_n;
  logic        Flush, Stall, Req, Write;
  logic [31:0] Addr;
  logic [ 2:0] Size;
  logic [ 3:0] ByteMask;
  logic [31:0] WriteData;
  logic [31:0] FetchBuffer, Addr_DataPhase;
  logic        BusStall, DataPhase, Busy, BusErr;
  logic        BufValid;            // IFU fetch buffer holds a word (internal fetch_buf_valid)
  // Stall / Flush as they reach the unit. Equal to Stall / Flush on a bare unit; in the
  // memcluster bench (core-like coupling) an LSU wait adds to the IFU stall and holds a
  // redirect back, as hazard.v does (StallIFU = LSUStallM | ..., FlushD = ~LSUStallM & ...).
  logic        StallEff, FlushEff;
  clocking ccb @(posedge clk);
    default input #1step output #1;
    input  rst_n, FetchBuffer, Addr_DataPhase, BusStall, DataPhase, Busy, BusErr, BufValid, StallEff, FlushEff;
    output Flush, Stall, Req, Write, Addr, Size, ByteMask, WriteData;
  endclocking
endinterface

package ahbif_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import ahb_vip_pkg::*;

  class ahbif_cfg extends uvm_object;
    `uvm_object_utils(ahbif_cfg)
    int unsigned cycles      = 20000;
    int unsigned stall_pct   = 15;      // IFU: Stall per cycle
    int unsigned flush_pct   = 4;       // IFU: redirect per cycle; LSU: Flush while idle
    int unsigned req_pct     = 60;      // LSU: new request when idle
    int unsigned b2b_pct     = 50;      // LSU: new request right after a completion
    int unsigned err_pct     = 8;       // LSU: request into an ERROR window
    bit [31:0]   code_lo = 32'h8000_0000, code_hi = 32'h8000_0FFC;
    bit [31:0]   data_lo = 32'h8001_0000, data_hi = 32'h8001_03FC;
    bit [31:0]   err_lo  = 32'h8000_0800, err_hi = 32'h8000_08FC;   // inside the code range
    function new(string name = "ahbif_cfg");
      super.new(name);
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  // IFU client
  // ---------------------------------------------------------------------------
  class ifu_client extends uvm_component;
    `uvm_component_utils(ifu_client)
    virtual ahbif_client_if vif;
    ahbif_cfg cfg;
    ahb_mem   mem;
    ahb_slave_cfg scfg;
    int unsigned n_words, n_redirect, n_err_words, n_buffered, n_errors;
    bit [31:0] pc, expect_pc;

    covergroup cg_ifu with function sample(bit stall, bit flush, bit bus_stall, bit dphase, bit err, bit buffered);
      option.per_instance = 1;
      cp_take:    coverpoint (dphase && !stall && !flush) { bins taken = {1}; }
      cp_buf:     coverpoint buffered iff (dphase && !stall && !flush) { bins from_buffer = {1}; bins live = {0}; }
      cp_err:     coverpoint err iff (dphase && !stall && !flush) { bins ok = {0}; bins error = {1}; }
      cp_flush_w: coverpoint (flush && bus_stall) { bins redirect_while_waiting = {1}; }
      cp_flush_b: coverpoint (flush && buffered) { bins redirect_with_buffer = {1}; }
      cp_flush_d: coverpoint (flush && dphase) { bins redirect_on_data = {1}; }
      cp_stall_d: coverpoint (stall && dphase) { bins stall_on_data = {1}; }
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_ifu = new();
    endfunction

    function bit [31:0] rnd_target();
      return $urandom_range(cfg.code_hi, cfg.code_lo) & ~32'h3;
    endfunction

    function void err_(string msg);
      n_errors++;
      if (n_errors <= 20) `uvm_error("IFU_CHECK", msg)
    endfunction

    task run_phase(uvm_phase phase);
      bit        stE, flE, fl, bufd;
      bit [31:0] tgt;
      pc = cfg.code_lo; expect_pc = pc; fl = 0; tgt = rnd_target();
      vif.ccb.Req <= 1'b1; vif.ccb.Write <= 1'b0; vif.ccb.Size <= 3'd2; vif.ccb.ByteMask <= 4'hF;
      vif.ccb.WriteData <= 32'h0;
      forever begin
        @(vif.ccb);
        if (vif.ccb.rst_n !== 1'b1) begin
          pc = cfg.code_lo; expect_pc = pc; fl = 0;
          vif.ccb.Addr <= pc; vif.ccb.Stall <= 1'b0; vif.ccb.Flush <= 1'b0;
          continue;
        end
        // ---- observe the cycle that ended ----
        stE  = (vif.ccb.StallEff === 1'b1);
        flE  = (vif.ccb.FlushEff === 1'b1);
        bufd = (vif.ccb.BufValid === 1'b1);
        if (vif.ccb.DataPhase === 1'b1 && !stE && !flE) begin
          bit        e;
          bit [31:0] a;
          a = vif.ccb.Addr_DataPhase;
          e = scfg.is_err(a);
          n_words++;
          if (bufd) n_buffered++;
          if (a !== expect_pc)
            err_($sformatf("delivered the word of 0x%08h, expected 0x%08h", a, expect_pc));
          if (vif.ccb.BusErr !== e)
            err_($sformatf("BusErr = %0b for the word of 0x%08h (ERROR window: %0b)", vif.ccb.BusErr, a, e));
          if (!e && vif.ccb.FetchBuffer !== mem.rd(a))
            err_($sformatf("word of 0x%08h = %08h, memory holds %08h", a, vif.ccb.FetchBuffer, mem.rd(a)));
          if (e) n_err_words++;
          expect_pc = a + 4;
        end
        cg_ifu.sample(stE, flE, vif.ccb.BusStall, vif.ccb.DataPhase, vif.ccb.BusErr, bufd);
        // ---- next PC (pcreg: redirect, else +4 when the fetch moves on) ----
        if (flE) begin
          pc = tgt; expect_pc = tgt; n_redirect++; fl = 0;
        end else if (!stE && vif.ccb.BusStall === 1'b0)
          pc = pc + 4;
        // ---- stimulus of the next cycle: a redirect that was held back (LSU wait) stays
        //      requested with its target; a redirect keeps the PC inside the code range ----
        if (!fl) begin
          fl  = ($urandom_range(99, 0) < cfg.flush_pct) || (pc >= cfg.code_hi - 32'd16);
          tgt = rnd_target();
        end
        vif.ccb.Addr  <= pc;
        vif.ccb.Stall <= ($urandom_range(99, 0) < cfg.stall_pct);
        vif.ccb.Flush <= fl;
      end
    endtask

    function void report_phase(uvm_phase phase);
      `uvm_info("IFU_CLIENT", $sformatf("words %0d (ERROR %0d, from the fetch buffer %0d), redirects %0d, check errors %0d, coverage %.1f%%",
                n_words, n_err_words, n_buffered, n_redirect, n_errors, cg_ifu.get_inst_coverage()), UVM_NONE)
      if (n_words < 100) `uvm_error("IFU_CLIENT", "fewer than 100 words delivered")
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  // LSU client
  // ---------------------------------------------------------------------------
  class lsu_client extends uvm_component;
    `uvm_component_utils(lsu_client)
    virtual ahbif_client_if vif;
    ahbif_cfg     cfg;
    ahb_mem       mem;
    ahb_slave_cfg scfg;
    uvm_tlm_analysis_fifo #(ahb_xfer) xf;
    int unsigned n_req, n_rd, n_wr, n_err_req, n_errors;

    // request being held
    bit        req, wr;
    bit [31:0] addr, wdata;
    bit [ 2:0] size;
    int unsigned wait_cycles;
    // completion to verify one cycle later (the bus monitor publishes at the same edge)
    bit        pend_chk, pend_err, pend_wr;
    bit [31:0] pend_addr, pend_wdata, pend_fb;
    bit [ 2:0] pend_size;

    covergroup cg_lsu with function sample(bit wr, bit [2:0] sz, int unsigned waits, bit err, bit b2b);
      option.per_instance = 1;
      cp_wr: coverpoint wr;
      cp_sz: coverpoint sz { bins b = {0}; bins h = {1}; bins w = {2}; }
      cp_w:  coverpoint waits { bins w0 = {0}; bins w1 = {1}; bins w2_3 = {[2:3]}; bins w4p = {[4:$]}; }
      cp_err: coverpoint err;
      cp_b2b: coverpoint b2b { bins back_to_back = {1}; }
      x_wr_sz_w: cross cp_wr, cp_sz, cp_w;
      x_wr_err:  cross cp_wr, cp_err;
    endgroup
    covergroup cg_flush with function sample(bit f);
      option.per_instance = 1;
      cp: coverpoint f { bins flush_idle = {1}; }
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_lsu = new();
      cg_flush = new();
      xf = new("xf", this);
    endfunction

    function void err_(string msg);
      n_errors++;
      if (n_errors <= 20) `uvm_error("LSU_CHECK", msg)
    endfunction

    function void new_request();
      int r;
      req = 1'b1;
      wr = $urandom_range(1, 0);
      r = $urandom_range(2, 0);
      size = r[2:0];
      if ($urandom_range(99, 0) < cfg.err_pct)
        addr = $urandom_range(cfg.err_hi, cfg.err_lo) & ~32'h3;
      else
        addr = $urandom_range(cfg.data_hi, cfg.data_lo) & ~32'h3;
      if (size == 3'd0) addr[1:0] = $urandom_range(3, 0);
      if (size == 3'd1) addr[1] = $urandom_range(1, 0);
      wdata = $urandom();
      wait_cycles = 0;
      n_req++;
      if (wr) n_wr++; else n_rd++;
    endfunction

    function void verify_pending();
      ahb_xfer x;
      int n;
      n = xf.used();
      if (n != 1) begin
        err_($sformatf("request %s 0x%08h made %0d bus transfers (expected 1)", pend_wr ? "WR" : "RD", pend_addr, n));
        while (xf.try_get(x)) ;
        return;
      end
      void'(xf.try_get(x));
      if (x.addr !== pend_addr || x.write !== pend_wr || x.size !== pend_size)
        err_($sformatf("bus transfer %s, request %s 0x%08h size %0d", x.convert2string(),
                       pend_wr ? "WR" : "RD", pend_addr, pend_size));
      if (x.resp !== pend_err)
        err_($sformatf("BusErr = %0b but the bus response was %s", pend_err, x.resp ? "ERROR" : "OKAY"));
      if (pend_wr && !x.resp) begin
        bit [3:0] st = size_strb(pend_addr[1:0], pend_size);
        if (x.strb !== st) err_($sformatf("HWSTRB %b, expected %b (%s)", x.strb, st, x.convert2string()));
        for (int i = 0; i < 4; i++)
          if (st[i] && x.wdata[8*i +: 8] !== pend_wdata[8*i +: 8])
            err_($sformatf("HWDATA byte %0d = %02h, store data %02h (%s)", i, x.wdata[8*i +: 8],
                           pend_wdata[8*i +: 8], x.convert2string()));
      end
      if (!pend_wr && !x.resp && pend_fb !== x.rdata)
        err_($sformatf("FetchBuffer %08h at completion, bus read data %08h (%s)", pend_fb, x.rdata, x.convert2string()));
      cg_lsu.sample(pend_wr, pend_size, x.waits, x.resp, x.b2b);
    endfunction

    task run_phase(uvm_phase phase);
      bit fl;
      req = 0; pend_chk = 0; fl = 0; wr = 0; addr = cfg.data_lo; size = 3'd2; wdata = 0;
      vif.ccb.Req <= 1'b0; vif.ccb.Flush <= 1'b0; vif.ccb.Stall <= 1'b0;
      vif.ccb.Write <= 1'b0; vif.ccb.Addr <= addr; vif.ccb.Size <= size; vif.ccb.ByteMask <= 4'h0;
      vif.ccb.WriteData <= 32'h0;
      forever begin
        @(vif.ccb);
        if (pend_chk) begin verify_pending(); pend_chk = 0; end
        if (vif.ccb.rst_n !== 1'b1) begin
          req = 0; fl = 0;
          vif.ccb.Req <= 1'b0; vif.ccb.Flush <= 1'b0;
          continue;
        end
        if (fl) cg_flush.sample(1'b1);
        // ---- observe ----
        if (req) begin
          if (vif.ccb.BusErr === 1'b1 || vif.ccb.BusStall === 1'b0) begin
            pend_chk = 1; pend_err = (vif.ccb.BusErr === 1'b1); pend_wr = wr; pend_addr = addr;
            pend_wdata = wdata; pend_size = size; pend_fb = vif.ccb.FetchBuffer;
            if (pend_err !== scfg.is_err(addr))
              err_($sformatf("BusErr = %0b for 0x%08h (ERROR window: %0b)", pend_err, addr, scfg.is_err(addr)));
            if (vif.ccb.Busy !== 1'b1)
              err_("Busy = 0 in the completion cycle of a transfer");
            if (pend_err) n_err_req++;
            req = 0;
            // back-to-back request
            if ($urandom_range(99, 0) < cfg.b2b_pct) new_request();
          end else begin
            wait_cycles++;
            if (wait_cycles > 200) err_($sformatf("request 0x%08h not completed after 200 cycles", addr));
          end
        end else begin
          if (vif.ccb.Busy !== 1'b0 && !fl) err_("Busy = 1 with no request pending");
          if ($urandom_range(99, 0) < cfg.req_pct) new_request();
        end
        // ---- drive ----
        fl = !req && ($urandom_range(99, 0) < cfg.flush_pct);
        vif.ccb.Flush <= fl;
        vif.ccb.Req   <= req;
        vif.ccb.Write <= wr;
        vif.ccb.Addr  <= addr;
        vif.ccb.Size  <= size;
        vif.ccb.ByteMask <= size_strb(addr[1:0], size);
        vif.ccb.WriteData <= wdata;
      end
    endtask

    function void report_phase(uvm_phase phase);
      `uvm_info("LSU_CLIENT", $sformatf("requests %0d (rd %0d wr %0d, ERROR %0d), check errors %0d, coverage %.1f%%",
                n_req, n_rd, n_wr, n_err_req, n_errors, cg_lsu.get_inst_coverage()), UVM_NONE)
      if (n_req < 100) `uvm_error("LSU_CLIENT", "fewer than 100 requests")
    endfunction
  endclass

  // forwards data-side transfers only (HPROT[0] = 1) to the LSU client (shared bus)
  class ahb_data_filter extends uvm_subscriber #(ahb_xfer);
    `uvm_component_utils(ahb_data_filter)
    uvm_analysis_port #(ahb_xfer) ap;
    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction
    function void write(ahb_xfer t);
      if (t.prot[0]) ap.write(t);
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  class ahbif_env extends uvm_env;
    `uvm_component_utils(ahbif_env)
    ahbif_cfg        cfg;
    ahb_slave_cfg    scfg_i, scfg_l;
    ahb_mem          mem_i, mem_l;
    ahb_slave_driver slv_i, slv_l;
    ahb_monitor      mon_i, mon_l;
    ifu_client       ifu;
    lsu_client       lsu;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    function void build_phase(uvm_phase phase);
      virtual ahb_if bi, bl;
      virtual ahbif_client_if ci, cl;
      super.build_phase(phase);
      if (!uvm_config_db #(ahbif_cfg)::get(this, "", "cfg", cfg)) cfg = ahbif_cfg::type_id::create("cfg");
      if (!uvm_config_db #(virtual ahb_if)::get(this, "", "bus_ifu", bi) ||
          !uvm_config_db #(virtual ahb_if)::get(this, "", "bus_lsu", bl) ||
          !uvm_config_db #(virtual ahbif_client_if)::get(this, "", "cli_ifu", ci) ||
          !uvm_config_db #(virtual ahbif_client_if)::get(this, "", "cli_lsu", cl))
        `uvm_fatal("NOVIF", "interfaces not set")
      scfg_i = ahb_slave_cfg::type_id::create("scfg_i");
      scfg_l = ahb_slave_cfg::type_id::create("scfg_l");
      mem_i = new(); mem_l = new();
      slv_i = ahb_slave_driver::type_id::create("slv_i", this);
      slv_l = ahb_slave_driver::type_id::create("slv_l", this);
      mon_i = ahb_monitor::type_id::create("mon_i", this);
      mon_l = ahb_monitor::type_id::create("mon_l", this);
      ifu = ifu_client::type_id::create("ifu", this);
      lsu = lsu_client::type_id::create("lsu", this);
      slv_i.vif = bi; slv_i.cfg = scfg_i; slv_i.mem = mem_i; mon_i.vif = bi;
      slv_l.vif = bl; slv_l.cfg = scfg_l; slv_l.mem = mem_l; mon_l.vif = bl;
      ifu.vif = ci; ifu.cfg = cfg; ifu.mem = mem_i; ifu.scfg = scfg_i;
      lsu.vif = cl; lsu.cfg = cfg; lsu.mem = mem_l; lsu.scfg = scfg_l;
      // code memory: a distinct word per address
      for (bit [31:0] a = cfg.code_lo; a <= cfg.code_hi; a += 4) mem_i.wr_word(a, a ^ 32'h5A5A_0000);
      for (bit [31:0] a = cfg.data_lo; a <= cfg.data_hi; a += 4) mem_l.wr_word(a, $urandom());
      scfg_i.add_err_window(cfg.err_lo, cfg.err_hi);
      scfg_l.add_err_window(cfg.err_lo, cfg.err_hi);
    endfunction
    function void connect_phase(uvm_phase phase);
      mon_l.ap.connect(lsu.xf.analysis_export);
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  class ahbif_base_test extends uvm_test;
    `uvm_component_utils(ahbif_base_test)
    ahbif_env env;
    ahbif_cfg cfg;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void configure();
    endfunction
    function void build_phase(uvm_phase phase);
      super.build_phase(phase);
      cfg = ahbif_cfg::type_id::create("cfg");
      uvm_config_db #(ahbif_cfg)::set(this, "env", "cfg", cfg);
      env = ahbif_env::type_id::create("env", this);
    endfunction
    function void end_of_elaboration_phase(uvm_phase phase);
      configure();
    endfunction
    task run_phase(uvm_phase phase);
      virtual ahbif_client_if ci;
      phase.raise_objection(this);
      void'(uvm_config_db #(virtual ahbif_client_if)::get(this, "env", "cli_ifu", ci));
      repeat (cfg.cycles) @(posedge ci.clk);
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

  // no wait states, no errors
  class ahbif_zero_wait_test extends ahbif_base_test;
    `uvm_component_utils(ahbif_zero_wait_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void configure();
      env.scfg_i.set_waits(0, 0); env.scfg_l.set_waits(0, 0);
      env.scfg_i.err_lo.delete(); env.scfg_i.err_hi.delete();
      env.scfg_l.err_lo.delete(); env.scfg_l.err_hi.delete();
      cfg.err_pct = 0;
    endfunction
  endclass

  // random wait states 0..4 with a long tail, ERROR windows, stalls and redirects
  class ahbif_random_test extends ahbif_base_test;
    `uvm_component_utils(ahbif_random_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    virtual function void configure();
      env.scfg_i.set_waits(0, 4, 5); env.scfg_l.set_waits(0, 4, 5);
      cfg.stall_pct = 25; cfg.flush_pct = 6;
    endfunction
  endclass
endpackage

module ahbif_tb;
  import uvm_pkg::*;
  import ahbif_pkg::*;
  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;
  initial begin
    repeat (4) @(posedge clk);
    #2 rst_n = 1'b1;
  end

  ahb_if          bus_i (clk), bus_l (clk);
  ahbif_client_if cli_i (clk), cli_l (clk);
  assign bus_i.HRESETn = rst_n;  assign bus_l.HRESETn = rst_n;
  assign cli_i.rst_n = rst_n;    assign cli_l.rst_n = rst_n;
  // ahbinterface has no HPROT / HBURST / HMASTLOCK (the EBU drives them in the core)
  assign bus_i.HPROT = 4'b0010;  assign bus_i.HBURST = 3'd0; assign bus_i.HMASTLOCK = 1'b0;
  assign bus_l.HPROT = 4'b0011;  assign bus_l.HBURST = 3'd0; assign bus_l.HMASTLOCK = 1'b0;

  ahbinterface #(1'b0) ifu_dut (
    .HCLK(clk), .HRESETn(rst_n), .Flush(cli_i.Flush), .Stall(cli_i.Stall), .Req(cli_i.Req),
    .Write(cli_i.Write), .Addr(cli_i.Addr), .Size(cli_i.Size), .ByteMask(cli_i.ByteMask),
    .WriteData(cli_i.WriteData), .FetchBuffer(cli_i.FetchBuffer), .BusStall(cli_i.BusStall),
    .Addr_DataPhase(cli_i.Addr_DataPhase), .DataPhase(cli_i.DataPhase), .Busy(cli_i.Busy),
    .BusErr(cli_i.BusErr), .HTRANS(bus_i.HTRANS), .HWRITE(bus_i.HWRITE), .HADDR(bus_i.HADDR),
    .HSIZE(bus_i.HSIZE), .HWDATA(bus_i.HWDATA), .HWSTRB(bus_i.HWSTRB), .HRDATA(bus_i.HRDATA),
    .HREADY(bus_i.HREADY), .HRESP(bus_i.HRESP));
  ahbinterface #(1'b1) lsu_dut (
    .HCLK(clk), .HRESETn(rst_n), .Flush(cli_l.Flush), .Stall(cli_l.Stall), .Req(cli_l.Req),
    .Write(cli_l.Write), .Addr(cli_l.Addr), .Size(cli_l.Size), .ByteMask(cli_l.ByteMask),
    .WriteData(cli_l.WriteData), .FetchBuffer(cli_l.FetchBuffer), .BusStall(cli_l.BusStall),
    .Addr_DataPhase(cli_l.Addr_DataPhase), .DataPhase(cli_l.DataPhase), .Busy(cli_l.Busy),
    .BusErr(cli_l.BusErr), .HTRANS(bus_l.HTRANS), .HWRITE(bus_l.HWRITE), .HADDR(bus_l.HADDR),
    .HSIZE(bus_l.HSIZE), .HWDATA(bus_l.HWDATA), .HWSTRB(bus_l.HWSTRB), .HRDATA(bus_l.HRDATA),
    .HREADY(bus_l.HREADY), .HRESP(bus_l.HRESP));

  assign cli_i.BufValid = ifu_dut.fetch_buf_valid;
  assign cli_l.BufValid = 1'b0;
  assign cli_i.StallEff = cli_i.Stall;  assign cli_i.FlushEff = cli_i.Flush;
  assign cli_l.StallEff = cli_l.Stall;  assign cli_l.FlushEff = cli_l.Flush;
  // the IFU alone withdraws an address phase on a stall / redirect (the EBU holds it in the
  // core): no hold-rule check (E4) on the IFU bus here, see memcluster
  ahb_master_checker #(.NAME("ifu_bus"), .CHECK_HOLD(1'b0)) chk_i (
    .clk(clk), .HRESETn(rst_n), .master_rst_n(rst_n), .HADDR(bus_i.HADDR),
    .HTRANS(bus_i.HTRANS), .HWRITE(bus_i.HWRITE), .HSIZE(bus_i.HSIZE), .HBURST(bus_i.HBURST),
    .HMASTLOCK(bus_i.HMASTLOCK), .HWDATA(bus_i.HWDATA), .HWSTRB(bus_i.HWSTRB), .HREADY(bus_i.HREADY),
    .HRESP(bus_i.HRESP));
  ahb_master_checker #(.NAME("lsu_bus")) chk_l (
    .clk(clk), .HRESETn(rst_n), .master_rst_n(rst_n), .HADDR(bus_l.HADDR), .HTRANS(bus_l.HTRANS),
    .HWRITE(bus_l.HWRITE), .HSIZE(bus_l.HSIZE), .HBURST(bus_l.HBURST), .HMASTLOCK(bus_l.HMASTLOCK),
    .HWDATA(bus_l.HWDATA), .HWSTRB(bus_l.HWSTRB), .HREADY(bus_l.HREADY), .HRESP(bus_l.HRESP));

  initial begin
    uvm_config_db #(virtual ahb_if)::set(null, "*", "bus_ifu", bus_i);
    uvm_config_db #(virtual ahb_if)::set(null, "*", "bus_lsu", bus_l);
    uvm_config_db #(virtual ahbif_client_if)::set(null, "*", "cli_ifu", cli_i);
    uvm_config_db #(virtual ahbif_client_if)::set(null, "*", "cli_lsu", cli_l);
    run_test("ahbif_random_test");
  end
endmodule
