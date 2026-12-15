// =============================================================================
// ahb_master_checker - AHB-Lite rules for the core's master port (single transfers)
//
// Errors ($error, "[AHB CHECK]"):
//   E1 HTRANS is BUSY or SEQ (the core issues single NONSEQ transfers only)
//   E2 a NONSEQ with HBURST != SINGLE, HSIZE > word, HMASTLOCK, or an address not aligned
//      to HSIZE
//   E3 X / Z on HTRANS, or on HADDR / HWRITE / HSIZE of a NONSEQ, outside reset
//   E4 an address phase presented while HREADY is low changed before it was accepted
//      (AHB-Lite: the master must hold it; bug class N3). CHECK_HOLD = 0 turns E4 off
//      (a bare IFU ahbinterface relies on the EBU for this)
//   E5 HWDATA changed during the wait states of a write data phase
//   E6 HWSTRB of a write data phase differs from the bytes selected by HADDR / HSIZE
// Observation (counted, not an error): HWSTRB not 0 in a read data phase. The LSU's strobe
// register follows the instruction in M every cycle, so a store waiting in M shows its
// strobes during a fetch. AHB5 only recommends 0 strobes on reads; slaves use HWSTRB on
// writes only (O-5).
// Master reset while the bus is not (core-only reset: debugger / SYSCTRL soft reset). These
// were findings C-1 / C-2, fixed in the RTL by R18a / R18b (2026-12-15); they are errors now:
//   C-1 the master presents a transfer (HTRANS != IDLE) while it is held in reset
//       (AHB-Lite: a master in reset drives IDLE)
//   C-2 HWDATA of an accepted write changed during its data phase because the master
//       was reset (the slave would write the reset value of HWDATA)
// =============================================================================
`timescale 1ns/1ps
module ahb_master_checker #(parameter string NAME = "ahb",
                            parameter bit    CHECK_HOLD = 1'b1) (
  input logic        clk,
  input logic        HRESETn,        // bus reset
  input logic        master_rst_n,   // reset of the master (core); = HRESETn if not separate
  input logic [31:0] HADDR,
  input logic [ 1:0] HTRANS,
  input logic        HWRITE,
  input logic [ 2:0] HSIZE,
  input logic [ 2:0] HBURST,
  input logic        HMASTLOCK,
  input logic [31:0] HWDATA,
  input logic [ 3:0] HWSTRB,
  input logic        HREADY,
  input logic        HRESP
);
  int unsigned n_err, n_nonseq, n_rd_strb;
  int unsigned n_c1, n_c2;
  bit          c1_seen, c2_seen;

  // previous cycle
  logic        p_held, p_mrst, p_resp;
  logic [31:0] p_addr;
  logic [ 1:0] p_trans;
  logic        p_write;
  logic [ 2:0] p_size;
  // data phase
  logic        dp, dp_w, dp_rst_seen;
  logic [31:0] dp_a, dp_wdata;
  logic [ 2:0] dp_sz;
  logic        dp_wait_prev;

  function automatic logic [3:0] strb_of(logic [1:0] a, logic [2:0] sz);
    case (sz)
      3'd0:    return 4'b0001 << a;
      3'd1:    return a[1] ? 4'b1100 : 4'b0011;
      default: return 4'b1111;
    endcase
  endfunction

  task automatic err(string id, string msg);
    n_err++;
    if (n_err <= 20) $error("[AHB CHECK] %s %s: %s (t=%0t)", NAME, id, msg, $time);
  endtask
  task automatic finding(string id, string msg);
`ifdef FINDINGS_FATAL
    $error("[FINDING %s] %s: %s (t=%0t)", id, NAME, msg, $time);
`else
    $warning("[FINDING %s] %s: %s (t=%0t; reported once)", id, NAME, msg, $time);
`endif
  endtask

  always @(posedge clk) begin
    if (HRESETn !== 1'b1) begin
      p_held <= 1'b0; p_mrst <= 1'b0; dp <= 1'b0; dp_wait_prev <= 1'b0;
    end else begin
      // ---------------- master held in reset ---------------------------------
      if (master_rst_n !== 1'b1 && HTRANS !== 2'b00) begin
        n_c1++;
        if (!c1_seen) begin
          c1_seen = 1'b1;
          err("C-1", $sformatf("HTRANS = %b at 0x%08h while the master is held in reset (R18a)", HTRANS, HADDR));
        end
      end
      if (master_rst_n === 1'b1) begin
        // ---------------- E3 / E1 / E2 -----------------------------------------
        if ($isunknown(HTRANS))
          err("E3", "HTRANS is X/Z");
        else begin
          if (HTRANS == 2'b01 || HTRANS == 2'b11)
            err("E1", $sformatf("HTRANS = %b (BUSY / SEQ) from a single-transfer master", HTRANS));
          if (HTRANS[1]) begin
            n_nonseq++;
            if ($isunknown({HADDR, HWRITE, HSIZE}))
              err("E3", "address / control X/Z on a NONSEQ");
            else begin
              if (HBURST !== 3'b000) err("E2", $sformatf("HBURST = %0d", HBURST));
              if (HMASTLOCK !== 1'b0) err("E2", "HMASTLOCK asserted");
              if (HSIZE > 3'd2) err("E2", $sformatf("HSIZE = %0d", HSIZE));
              else if ((HSIZE == 3'd1 && HADDR[0]) || (HSIZE == 3'd2 && HADDR[1:0] != 2'b00))
                err("E2", $sformatf("address 0x%08h not aligned to HSIZE %0d", HADDR, HSIZE));
            end
          end
        end
        // ---------------- E4: held address phase ----------------------------
        // (AHB-Lite allows a master to cancel to IDLE after the first ERROR cycle)
        if (CHECK_HOLD && p_held && !p_mrst && !(p_resp && HTRANS === 2'b00) &&
            (HTRANS !== p_trans || HADDR !== p_addr || HWRITE !== p_write || HSIZE !== p_size))
          err("E4", $sformatf("address phase changed during a wait: %b %08h w%0b s%0d -> %b %08h w%0b s%0d",
                              p_trans, p_addr, p_write, p_size, HTRANS, HADDR, HWRITE, HSIZE));
      end
      // ---------------- data phase: E5 / E6 / C-2 ------------------------------
      if (dp) begin
        if (master_rst_n !== 1'b1) dp_rst_seen <= 1'b1;
        if (dp_w) begin
          if (dp_wait_prev && HWDATA !== dp_wdata) begin
            if (dp_rst_seen || master_rst_n !== 1'b1) begin
              n_c2++;
              if (!c2_seen) begin
                c2_seen = 1'b1;
                err("C-2", $sformatf("HWDATA of the write to 0x%08h changed %08h -> %08h during its data phase (master reset, R18b)",
                                     dp_a, dp_wdata, HWDATA));
              end
            end else
              err("E5", $sformatf("HWDATA of the write to 0x%08h changed %08h -> %08h during wait states",
                                  dp_a, dp_wdata, HWDATA));
          end
          if (master_rst_n === 1'b1 && !dp_rst_seen && HWSTRB !== strb_of(dp_a[1:0], dp_sz))
            err("E6", $sformatf("HWSTRB = %b for a size-%0d write to 0x%08h (expected %b)",
                                HWSTRB, dp_sz, dp_a, strb_of(dp_a[1:0], dp_sz)));
        end else if (master_rst_n === 1'b1 && !dp_rst_seen && HWSTRB !== 4'b0000)
          n_rd_strb++;     // O-5: strobes not 0 in a read data phase (AHB5 only recommends 0)
        dp_wdata     <= HWDATA;
        dp_wait_prev <= (HREADY !== 1'b1);
        if (HREADY === 1'b1) dp <= 1'b0;
      end
      if (HREADY === 1'b1 && HTRANS[1] === 1'b1) begin
        dp <= 1'b1; dp_w <= HWRITE; dp_a <= HADDR; dp_sz <= HSIZE; dp_rst_seen <= (master_rst_n !== 1'b1);
        dp_wait_prev <= 1'b0;
      end
      p_held  <= (HTRANS[1] === 1'b1) && (HREADY !== 1'b1) && (master_rst_n === 1'b1);
      p_mrst  <= (master_rst_n !== 1'b1);
      p_resp  <= (HRESP === 1'b1);
      p_addr  <= HADDR; p_trans <= HTRANS; p_write <= HWRITE; p_size <= HSIZE;
    end
  end

  // a master reset during the cycle after a held address phase exempts the hold rule
  always @(negedge master_rst_n) p_held <= 1'b0;

  final
    $display("[AHB CHECK] %s: NONSEQ %0d, rule violations %0d, findings C-1 %0d cycles, C-2 %0d, read data phases with strobes %0d (O-5)",
             NAME, n_nonseq, n_err, n_c1, n_c2, n_rd_strb);
endmodule
