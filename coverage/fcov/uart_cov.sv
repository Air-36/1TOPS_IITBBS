// =============================================================================
// uart_cov - PC16550D UART features (checklist 6.3, 6.4, 6.5; R13 modem lines)
// Bound into uartPC16550D: UART unit UVM bench, coreless and full-SoC UVM tests, suite 05.
// =============================================================================
`ifndef UART_COV_SV
`define UART_COV_SV
module uart_cov (
  input logic       PCLK, PRESETn,
  input logic [2:0] A,
  input logic [7:0] Din,
  input logic       MEMRb, MEMWb,
  input logic [7:0] LCR, FCR, DLL, DLM,
  input logic [3:0] IER, MSR,
  input logic [4:0] MCR,
  input logic [1:0] rxstate, txstate,
  input logic       rxparityerr, rxframingerr, rxbreak, rxoverrunerr,
  input logic [3:0] rxfifoentries, rxfifotriggerlevel,
  input logic       txfifofull, rxfifotimeout, fifoenabled,
  input logic       intrpending,
  input logic [2:0] intrID,
  input logic       CTSb, DSRb, DCDb, RIb,
  input logic       RTSb, DTRb, OUT1b, OUT2b
);
  timeunit 1ns; timeprecision 1ps;

  localparam logic [1:0] ST_DONE = 2'd2;

  typedef enum int {D_ONE, D_SMALL, D_MID, D_LARGE, D_ZERO} div_e;
  function automatic div_e div_class(logic [15:0] d);
    if (d == 16'd0)   return D_ZERO;
    if (d == 16'd1)   return D_ONE;
    if (d < 16'd16)   return D_SMALL;
    if (d < 16'd256)  return D_MID;
    return D_LARGE;
  endfunction

  // character format, both directions (word length x stop bits x parity)
  covergroup cg_char with function sample(bit tx, logic [7:0] lcr, bit fifo, div_e dv);
    option.per_instance = 1;
    option.name = "uart_character";
    cp_dir:  coverpoint tx { bins rx = {0}; bins tx = {1}; }
    cp_wl:   coverpoint lcr[1:0] { bins b5 = {0}; bins b6 = {1}; bins b7 = {2}; bins b8 = {3}; }
    cp_stop: coverpoint lcr[2] { bins one = {0}; bins two = {1}; }
    cp_par:  coverpoint {lcr[3], lcr[4]} { bins none = {2'b00, 2'b01}; bins odd = {2'b10}; bins even = {2'b11}; }
    cp_fifo: coverpoint fifo;
    cp_div:  coverpoint dv { ignore_bins zero = {D_ZERO}; }
    x_fmt:   cross cp_dir, cp_wl, cp_stop, cp_par;
    x_fifo:  cross cp_dir, cp_fifo;
    x_div:   cross cp_dir, cp_div;
    // stick parity (LCR[5]) is not implemented by this 16550 (finding F-7): the goal makes
    // the gap visible; a character sent with it is checked by the bench / partner
    cp_stick: coverpoint (lcr[5] && lcr[3]) { bins stick = {1}; }
  endgroup

  // receive errors (LSR bits 1-4)
  covergroup cg_rxerr with function sample(bit pe, bit fe, bit bi, bit oe, bit fifo);
    option.per_instance = 1;
    option.name = "uart_rx_errors";
    cp_pe: coverpoint pe { bins hit = {1}; }
    cp_fe: coverpoint fe { bins hit = {1}; }
    cp_bi: coverpoint bi { bins hit = {1}; }
    cp_oe: coverpoint oe { bins hit = {1}; }
    cp_fifo: coverpoint fifo;
    x_oe_fifo: cross cp_oe, cp_fifo;                    // overrun with and without FIFO
  endgroup

  // interrupt identification (IIR), each source enabled and seen
  covergroup cg_intr with function sample(logic [2:0] id);
    option.per_instance = 1;
    option.name = "uart_interrupts";
    cp_id: coverpoint id { bins rls = {3'b011}; bins rda = {3'b010}; bins cti = {3'b110};
                           bins thre = {3'b001}; bins ms = {3'b000};
                           ignore_bins rsvd = {3'b100, 3'b101, 3'b111}; }
  endgroup

  // FIFOs: trigger levels reached, full FIFOs, FIFO resets
  covergroup cg_fifo with function sample(logic [1:0] trig, bit at_trig, bit rx_full, bit tx_full,
                                          bit rx_reset, bit tx_reset);
    option.per_instance = 1;
    option.name = "uart_fifo";
    cp_trig: coverpoint trig iff (at_trig);              // RDA from each trigger level 1/4/8/14
    cp_rx_full: coverpoint rx_full { bins hit = {1}; }
    cp_tx_full: coverpoint tx_full { bins hit = {1}; }
    cp_rx_reset: coverpoint rx_reset { bins hit = {1}; }
    cp_tx_reset: coverpoint tx_reset { bins hit = {1}; }
  endgroup

  // modem control / status (R13 pins) and loopback
  covergroup cg_modem with function sample(logic [3:0] msr_set, logic [3:0] pin_rise,
                                           logic [3:0] pin_fall, logic [3:0] out_on, bit loop_char);
    option.per_instance = 1;
    option.name = "uart_modem";
    // MSR delta bits: DCTS, DDSR, TERI, DDCD
    cp_dcts: coverpoint msr_set[0] { bins hit = {1}; }
    cp_ddsr: coverpoint msr_set[1] { bins hit = {1}; }
    cp_teri: coverpoint msr_set[2] { bins hit = {1}; }
    cp_ddcd: coverpoint msr_set[3] { bins hit = {1}; }
    // input pins, both edges: CTS#, DSR#, DCD#, RI#
    cp_cts_r: coverpoint pin_rise[0] { bins hit = {1}; }
    cp_cts_f: coverpoint pin_fall[0] { bins hit = {1}; }
    cp_dsr_r: coverpoint pin_rise[1] { bins hit = {1}; }
    cp_dsr_f: coverpoint pin_fall[1] { bins hit = {1}; }
    cp_dcd_r: coverpoint pin_rise[2] { bins hit = {1}; }
    cp_dcd_f: coverpoint pin_fall[2] { bins hit = {1}; }
    cp_ri_r:  coverpoint pin_rise[3] { bins hit = {1}; }
    cp_ri_f:  coverpoint pin_fall[3] { bins hit = {1}; }
    // outputs asserted (active low): DTR#, RTS#, OUT1#, OUT2#
    cp_dtr:  coverpoint out_on[0] { bins hit = {1}; }
    cp_rts:  coverpoint out_on[1] { bins hit = {1}; }
    cp_out1: coverpoint out_on[2] { bins hit = {1}; }
    cp_out2: coverpoint out_on[3] { bins hit = {1}; }
    cp_loop: coverpoint loop_char { bins hit = {1}; }   // character received in loopback
  endgroup

  // register accesses (DLAB-dependent map)
  typedef enum int {U_RBR_RD, U_THR_WR, U_IER_RD, U_IER_WR, U_IIR_RD, U_FCR_WR, U_LCR_RD, U_LCR_WR,
                    U_MCR_RD, U_MCR_WR, U_LSR_RD, U_MSR_RD, U_SCR_RD, U_SCR_WR, U_DLL_RD, U_DLL_WR,
                    U_DLM_RD, U_DLM_WR, U_LSR_WR, U_MSR_WR} ureg_e;
  covergroup cg_reg with function sample(ureg_e r);
    option.per_instance = 1;
    option.name = "uart_registers";
    // LSR / MSR writes are factory-test accesses of the 16550: not goals
    cp_r: coverpoint r { ignore_bins test = {U_LSR_WR, U_MSR_WR}; }
  endgroup

  cg_char  u_cg_char  = new();
  cg_rxerr u_cg_rxerr = new();
  cg_intr  u_cg_intr  = new();
  cg_fifo  u_cg_fifo  = new();
  cg_modem u_cg_modem = new();
  cg_reg   u_cg_reg   = new();

  logic [3:0] msr_d, pins_d, outs_d;
  logic       intr_d;
  logic [2:0] id_d;
  logic [1:0] rx_d, tx_d;

  wire [3:0] pins   = {RIb, DCDb, DSRb, CTSb};
  wire [3:0] outs_n = {OUT2b, OUT1b, RTSb, DTRb};
  wire       dlab   = LCR[7];

  always @(posedge PCLK) begin
    if (PRESETn) begin
      if (rxstate == ST_DONE && rx_d != ST_DONE) begin
        u_cg_char.sample(1'b0, LCR, fifoenabled, div_class({DLM, DLL}));
        u_cg_rxerr.sample(rxparityerr, rxframingerr, rxbreak, rxoverrunerr, fifoenabled);
        if (MCR[4]) u_cg_modem.sample(4'd0, 4'd0, 4'd0, 4'd0, 1'b1);
      end
      if (txstate == ST_DONE && tx_d != ST_DONE)
        u_cg_char.sample(1'b1, LCR, fifoenabled, div_class({DLM, DLL}));
      if (intrpending && (!intr_d || intrID != id_d))
        u_cg_intr.sample(intrID);
      begin
        bit at_trig, rxf, txf, rxr, txr;
        at_trig = fifoenabled && intrpending && intrID == 3'b010 && rxfifoentries == rxfifotriggerlevel;
        rxf = fifoenabled && rxfifoentries == 4'd15;
        txf = fifoenabled && txfifofull;
        rxr = !MEMWb && A == 3'b010 && Din[0] && Din[1];
        txr = !MEMWb && A == 3'b010 && Din[0] && Din[2];
        if (at_trig || rxf || txf || rxr || txr)
          u_cg_fifo.sample(FCR[7:6], at_trig, rxf, txf, rxr, txr);
      end
      if ((MSR & ~msr_d) != 4'd0 || pins != pins_d || outs_n != outs_d)
        u_cg_modem.sample(MSR & ~msr_d, pins & ~pins_d, ~pins & pins_d, outs_d & ~outs_n, 1'b0);
      if (!MEMRb || !MEMWb) begin
        ureg_e r;
        bit    wr;
        wr = !MEMWb;
        case (A)
          3'd0: r = dlab ? (wr ? U_DLL_WR : U_DLL_RD) : (wr ? U_THR_WR : U_RBR_RD);
          3'd1: r = dlab ? (wr ? U_DLM_WR : U_DLM_RD) : (wr ? U_IER_WR : U_IER_RD);
          3'd2: r = wr ? U_FCR_WR : U_IIR_RD;
          3'd3: r = wr ? U_LCR_WR : U_LCR_RD;
          3'd4: r = wr ? U_MCR_WR : U_MCR_RD;
          3'd5: r = wr ? U_LSR_WR : U_LSR_RD;
          3'd6: r = wr ? U_MSR_WR : U_MSR_RD;
          default: r = wr ? U_SCR_WR : U_SCR_RD;
        endcase
        u_cg_reg.sample(r);
      end
    end
  end

  always_ff @(posedge PCLK) begin
    msr_d  <= MSR;
    pins_d <= pins;
    outs_d <= outs_n;
    intr_d <= intrpending;
    id_d   <= intrID;
    rx_d   <= rxstate;
    tx_d   <= txstate;
  end
endmodule

module cov_bind_uart;
  timeunit 1ns; timeprecision 1ps;
  bind uartPC16550D uart_cov u_uart_cov (
    .PCLK(PCLK), .PRESETn(PRESETn), .A(A), .Din(Din), .MEMRb(MEMRb), .MEMWb(MEMWb),
    .LCR(LCR), .FCR(FCR), .DLL(DLL), .DLM(DLM), .IER(IER), .MSR(MSR), .MCR(MCR),
    .rxstate(rxstate), .txstate(txstate),
    .rxparityerr(rxparityerr), .rxframingerr(rxframingerr), .rxbreak(rxbreak), .rxoverrunerr(rxoverrunerr),
    .rxfifoentries(rxfifoentries), .rxfifotriggerlevel(rxfifotriggerlevel),
    .txfifofull(txfifofull), .rxfifotimeout(rxfifotimeout), .fifoenabled(fifoenabled),
    .intrpending(intrpending), .intrID(intrID),
    .CTSb(CTSb), .DSRb(DSRb), .DCDb(DCDb), .RIb(RIb),
    .RTSb(RTSb), .DTRb(DTRb), .OUT1b(OUT1b), .OUT2b(OUT2b)
  );
endmodule
`endif
