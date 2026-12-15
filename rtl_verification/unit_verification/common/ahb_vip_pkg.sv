// =============================================================================
// ahb_vip_pkg - reactive AHB-Lite slave, passive monitor and memory model
//
// Used by the unit benches ahbif and memcluster and by the core environment
// (core_verification). Single master, single slave, no address decoding: the slave
// answers every address. Features:
//   - memory model (ahb_mem): sparse, word based, byte strobes from HWSTRB
//   - wait states per access: fixed, random in a range, or a long tail; separate settings
//     for instruction fetches (HPROT[0] = 0) and data accesses (HPROT[0] = 1); a queue of
//     forced values for directed tests
//   - ERROR windows: the two-cycle ERROR response of AHB-Lite (HREADY 0 + HRESP 1, then
//     HREADY 1 + HRESP 1), optionally after wait states; a write is not performed
//   - HRDATA carries garbage whenever it is not the read data of a completing read, so a
//     master that samples it at the wrong time is caught
//   - bus reset (HRESETn); a reset of the master alone does not stop the slave
// =============================================================================
`ifndef AHB_VIP_PKG_SV
`define AHB_VIP_PKG_SV
package ahb_vip_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // ---------------------------------------------------------------------------
  // memory
  // ---------------------------------------------------------------------------
  class ahb_mem;
    bit [31:0] words [bit [29:0]];
    bit [31:0] fill = 32'h0000_0000;     // value of a word never written

    function bit [31:0] rd(bit [31:0] a);
      return words.exists(a[31:2]) ? words[a[31:2]] : fill;
    endfunction
    function bit has(bit [31:0] a);
      return words.exists(a[31:2]);
    endfunction
    function void wr(bit [31:0] a, bit [31:0] d, bit [3:0] strb);
      bit [31:0] w;
      w = rd(a);
      for (int i = 0; i < 4; i++)
        if (strb[i]) w[8*i +: 8] = d[8*i +: 8];
      words[a[31:2]] = w;
    endfunction
    function void wr_word(bit [31:0] a, bit [31:0] d);
      words[a[31:2]] = d;
    endfunction
    function void clear();
      words.delete();
    endfunction
    function void copy_from(ahb_mem o);
      words = o.words;
      fill  = o.fill;
    endfunction
    function ahb_mem clone();
      ahb_mem m = new();
      m.copy_from(this);
      return m;
    endfunction
  endclass

  // byte strobes of a transfer of size sz at address a (sz 0 = byte, 1 = half, 2 = word)
  function automatic bit [3:0] size_strb(bit [1:0] a, bit [2:0] sz);
    case (sz)
      3'd0:    return 4'b0001 << a;
      3'd1:    return a[1] ? 4'b1100 : 4'b0011;
      default: return 4'b1111;
    endcase
  endfunction

  // ---------------------------------------------------------------------------
  // slave configuration
  // ---------------------------------------------------------------------------
  class ahb_slave_cfg extends uvm_object;
    `uvm_object_utils(ahb_slave_cfg)
    // index 0: instruction fetch (HPROT[0] = 0), 1: data access
    int unsigned wait_min [2] = '{0, 0};
    int unsigned wait_max [2] = '{0, 0};
    int unsigned long_pct [2] = '{0, 0};   // % of accesses that get a long wait instead
    int unsigned long_min = 8;
    int unsigned long_max = 24;
    int unsigned err_wait_max = 2;         // waits before an ERROR response (random 0..max)
    int          forced_waits[$];          // directed: waits of the next accesses, in order
    bit [31:0]   err_lo[$], err_hi[$];     // ERROR windows (inclusive)
    bit          garbage_hrdata = 1'b1;

    function new(string name = "ahb_slave_cfg");
      super.new(name);
    endfunction
    function void add_err_window(bit [31:0] lo, bit [31:0] hi);
      err_lo.push_back(lo);
      err_hi.push_back(hi);
    endfunction
    function bit is_err(bit [31:0] a);
      foreach (err_lo[i])
        if (a >= err_lo[i] && a <= err_hi[i]) return 1'b1;
      return 1'b0;
    endfunction
    function void set_waits(int unsigned mn, int unsigned mx, int unsigned lpct = 0);
      for (int k = 0; k < 2; k++) begin
        wait_min[k] = mn; wait_max[k] = mx; long_pct[k] = lpct;
      end
    endfunction
    function int unsigned pick_waits(bit data, bit err);
      if (forced_waits.size() > 0) return forced_waits.pop_front();
      if (err) return (err_wait_max == 0) ? 0 : $urandom_range(err_wait_max, 0);
      if (long_pct[data] > 0 && ($urandom_range(99, 0) < long_pct[data]))
        return $urandom_range(long_max, long_min);
      if (wait_max[data] <= wait_min[data]) return wait_min[data];
      return $urandom_range(wait_max[data], wait_min[data]);
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  // completed transfer (published by the monitor)
  // ---------------------------------------------------------------------------
  class ahb_xfer extends uvm_sequence_item;
    `uvm_object_utils(ahb_xfer)
    bit [31:0] addr;
    bit        write;
    bit [ 2:0] size;
    bit [ 3:0] prot;
    bit [31:0] wdata;
    bit [ 3:0] strb;
    bit [31:0] rdata;
    bit        resp;          // 1 = ERROR
    int unsigned waits;       // cycles with HREADY low in the data phase (incl. ERROR cycle 1)
    longint unsigned cyc_addr;    // cycle number of the address phase (accepting edge)
    longint unsigned cyc_end;     // cycle number of the completing edge
    bit        b2b;           // address phase accepted in the cycle the previous one completed
    function new(string name = "ahb_xfer");
      super.new(name);
    endfunction
    function bit is_data();
      return prot[0];
    endfunction
    function string convert2string();
      return $sformatf("%s %s a=%08h sz=%0d wd=%08h st=%b rd=%08h %s waits=%0d @%0d..%0d",
                       prot[0] ? "DATA" : "FETCH", write ? "WR" : "RD", addr, size, wdata, strb,
                       rdata, resp ? "ERROR" : "OKAY", waits, cyc_addr, cyc_end);
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  // reactive slave driver
  // ---------------------------------------------------------------------------
  class ahb_slave_driver extends uvm_component;
    `uvm_component_utils(ahb_slave_driver)
    virtual ahb_if vif;
    ahb_slave_cfg  cfg;
    ahb_mem        mem;
    int unsigned   n_xfers, n_err, n_waits;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function bit [31:0] garbage();
      return cfg.garbage_hrdata ? $urandom() : 32'h0;
    endfunction

    task run_phase(uvm_phase phase);
      bit          dp, w, err, err2, rdy;
      bit [31:0]   a;
      bit [ 2:0]   sz;
      int unsigned waits;
      if (vif == null || cfg == null || mem == null)
        `uvm_fatal("AHB_SLV", "vif / cfg / mem not set")
      vif.HREADY = 1'b1;
      vif.HRESP  = 1'b0;
      vif.HRDATA = 32'h0;
      dp = 1'b0; rdy = 1'b1;
      forever begin
        @(vif.scb);
        if (vif.scb.HRESETn !== 1'b1) begin
          dp = 1'b0; rdy = 1'b1;
          vif.scb.HREADY <= 1'b1;
          vif.scb.HRESP  <= 1'b0;
          vif.scb.HRDATA <= garbage();
          continue;
        end
        // the cycle that just ended completed our data phase
        if (dp && rdy) begin
          if (w && !err) mem.wr(a, vif.scb.HWDATA, vif.scb.HWSTRB);
          dp = 1'b0;
          n_xfers++;
          if (err) n_err++;
        end
        // address phase accepted at this edge
        if (rdy && vif.scb.HTRANS[1] === 1'b1) begin
          dp    = 1'b1;
          a     = vif.scb.HADDR;
          w     = vif.scb.HWRITE;
          sz    = vif.scb.HSIZE;
          err   = cfg.is_err(a);
          err2  = 1'b0;
          waits = cfg.pick_waits(vif.scb.HPROT[0], err);
          n_waits += waits;
        end
        // outputs for the next cycle
        if (dp) begin
          if (waits > 0) begin
            waits--;
            rdy = 1'b0;
            vif.scb.HRESP  <= 1'b0;
            vif.scb.HRDATA <= garbage();
          end else if (err && !err2) begin
            err2 = 1'b1;
            rdy  = 1'b0;
            vif.scb.HRESP  <= 1'b1;
            vif.scb.HRDATA <= garbage();
          end else begin
            rdy = 1'b1;
            vif.scb.HRESP  <= err;
            vif.scb.HRDATA <= (w || err) ? garbage() : mem.rd(a);
          end
        end else begin
          rdy = 1'b1;
          vif.scb.HRESP  <= 1'b0;
          vif.scb.HRDATA <= garbage();
        end
        vif.scb.HREADY <= rdy;
      end
    endtask

    function void report_phase(uvm_phase phase);
      `uvm_info("AHB_SLV", $sformatf("transfers %0d (ERROR %0d), wait cycles %0d", n_xfers, n_err, n_waits), UVM_LOW)
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  // passive monitor: one ahb_xfer per completed transfer
  // ---------------------------------------------------------------------------
  class ahb_monitor extends uvm_monitor;
    `uvm_component_utils(ahb_monitor)
    virtual ahb_if vif;
    uvm_analysis_port #(ahb_xfer) ap;
    longint unsigned cyc;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction

    task run_phase(uvm_phase phase);
      ahb_xfer x;
      bit dp;
      longint unsigned last_end;
      if (vif == null) `uvm_fatal("AHB_MON", "vif not set")
      dp = 1'b0;
      forever begin
        @(vif.mcb);
        cyc++;
        if (vif.mcb.HRESETn !== 1'b1) begin
          dp = 1'b0;
          continue;
        end
        if (dp) begin
          if (vif.mcb.HREADY === 1'b1) begin
            x.wdata   = vif.mcb.HWDATA;
            x.strb    = vif.mcb.HWSTRB;
            x.rdata   = vif.mcb.HRDATA;
            x.resp    = vif.mcb.HRESP;
            x.cyc_end = cyc;
            ap.write(x);
            last_end  = cyc;
            dp = 1'b0;
          end else
            x.waits++;
        end
        if (vif.mcb.HREADY === 1'b1 && vif.mcb.HTRANS[1] === 1'b1) begin
          x = ahb_xfer::type_id::create("x");
          x.addr     = vif.mcb.HADDR;
          x.write    = vif.mcb.HWRITE;
          x.size     = vif.mcb.HSIZE;
          x.prot     = vif.mcb.HPROT;
          x.cyc_addr = cyc;
          x.b2b      = (last_end == cyc);
          x.waits    = 0;
          dp = 1'b1;
        end
      end
    endtask
  endclass

endpackage
`endif
