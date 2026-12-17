// =============================================================================
// spi_cov - SPI controller (SiFive-style register map; checklist 6.3, 6.4, 6.10)
// Bound into spi_apb: SPI unit UVM bench, coreless / full-SoC UVM tests, suites 05 and 09.
// =============================================================================
`ifndef SPI_COV_SV
`define SPI_COV_SV
module spi_cov (
  input logic        PCLK, PRESETn,
  input logic [ 1:0] SckMode, ChipSelectMode, ChipSelectID,
  input logic [ 3:0] ChipSelectDef,
  input logic [ 4:0] Format,
  input logic [11:0] SckDiv,
  input logic [15:0] Delay0, Delay1,
  input logic        TransmitFIFOFull, TransmitFIFOEmpty, ReceiveFIFOEmpty,
  input logic [ 1:0] InterruptEnable, InterruptPending,
  input logic [ 2:0] TransmitWatermark, ReceiveWatermark,
  input logic        EndOfFrame, SPIIntr,
  input logic [ 2:0] ctrl_state,
  input logic        Memwrite, PSEL, PWRITE, PENABLE,
  input logic [ 7:0] Entry,
  // added 2026-12-14: register map, interrupt enables, RXDATA pop (finding F-10)
  input logic        prdata_empty, ReceiveFIFOReadInc
);
  timeunit 1ns; timeprecision 1ps;

  localparam logic [7:0] SPI_TXDATA = 8'h48, SPI_RXDATA = 8'h4C;

  typedef enum int {SD_0, SD_1, SD_SMALL, SD_LARGE} sdiv_e;
  function automatic sdiv_e sdiv(logic [11:0] d);
    return (d == 0) ? SD_0 : (d == 1) ? SD_1 : (d < 16) ? SD_SMALL : SD_LARGE;
  endfunction

  // one sample per frame
  covergroup cg_frame with function sample(logic [1:0] mode, bit lsb_first, logic [3:0] len,
                                           logic [1:0] csmode, logic [1:0] csid, bit csdef,
                                           sdiv_e dv, logic [3:0] dly_nz);
    option.per_instance = 1;
    option.name = "spi_frame";
    cp_mode: coverpoint mode;                            // SCKMODE: CPOL x CPHA
    cp_endian: coverpoint lsb_first { bins msb_first = {0}; bins lsb_first = {1}; }
    cp_len: coverpoint len { bins l[] = {[1:8]}; }
    x_mode_endian: cross cp_mode, cp_endian;
    cp_csmode: coverpoint csmode { bins auto_ = {2'b00}; bins hold = {2'b10}; bins off = {2'b11};
                                   ignore_bins rsvd = {2'b01}; }
    cp_csid: coverpoint csid;
    x_csmode_csid: cross cp_csmode, cp_csid;
    cp_csdef: coverpoint csdef;                           // inactive level of the selected CS
    cp_div: coverpoint dv;
    x_mode_div: cross cp_mode, cp_div;
    cp_cssck:    coverpoint dly_nz[0] { bins nonzero = {1}; bins zero = {0}; }
    cp_sckcs:    coverpoint dly_nz[1] { bins nonzero = {1}; bins zero = {0}; }
    cp_intercs:  coverpoint dly_nz[2] { bins nonzero = {1}; bins zero = {0}; }
    cp_interxfr: coverpoint dly_nz[3] { bins nonzero = {1}; bins zero = {0}; }
    x_auto_dly: cross cp_csmode, cp_sckcs, cp_intercs {
      ignore_bins not_auto = !binsof(cp_csmode.auto_);
    }
    x_hold_xfr: cross cp_csmode, cp_interxfr { ignore_bins a = binsof(cp_csmode.auto_); }
  endgroup

  // controller states and their exits
  covergroup cg_ctrl with function sample(logic [2:0] from, logic [2:0] to);
    option.per_instance = 1;
    option.name = "spi_controller_states";
    // INACTIVE 0, CSSCK 1, TRANSMIT 2, SCKCS 3, HOLD 4, INTERCS 5, INTERXFR 6
    cp_to: coverpoint to { bins s[] = {[0:6]}; }
    cp_tr: coverpoint {from, to} {
      bins inact_cssck   = {6'o01}; bins inact_xmit  = {6'o02}; bins cssck_xmit  = {6'o12};
      bins xmit_inact    = {6'o20}; bins xmit_sckcs  = {6'o23}; bins xmit_hold   = {6'o24};
      bins xmit_intercs  = {6'o25}; bins xmit_interx = {6'o26};
    }
  endgroup

  // FIFOs and interrupts
  covergroup cg_fifo with function sample(bit tx_drop, bit rx_empty_rd, bit txip, bit rxip,
                                          logic [2:0] txmark, logic [2:0] rxmark, bit irq);
    option.per_instance = 1;
    option.name = "spi_fifo_irq";
    cp_tx_drop: coverpoint tx_drop { bins hit = {1}; }          // TXDATA write while full
    cp_rx_empty: coverpoint rx_empty_rd { bins hit = {1}; }     // RXDATA read while empty
    cp_txip: coverpoint txmark iff (txip) { bins zero = {0}; bins mid = {[1:6]}; bins max = {7}; }
    cp_rxip: coverpoint rxmark iff (rxip) { bins zero = {0}; bins mid = {[1:6]}; bins max = {7}; }
    cp_irq: coverpoint irq { bins hit = {1}; }
  endgroup

  // every register (and the unmapped offsets) read and written
  typedef enum int {SA_SCKDIV, SA_SCKMODE, SA_CSID, SA_CSDEF, SA_CSMODE, SA_DELAY0, SA_DELAY1, SA_FMT,
                    SA_TXDATA, SA_RXDATA, SA_TXMARK, SA_RXMARK, SA_IE, SA_IP, SA_HOLE} sareg_e;
  covergroup cg_acc with function sample(sareg_e r, bit wr);
    option.per_instance = 1;
    option.name = "spi_access";
    cp_r: coverpoint r;
    cp_wr: coverpoint wr { bins read = {0}; bins write = {1}; }
    x_r_wr: cross cp_r, cp_wr;
  endgroup

  // each watermark interrupt raised with its enable on and pending with its enable off;
  // both raised together; an RXDATA read whose setup phase saw an empty FIFO that filled
  // during the access phase (the F-10 race)
  covergroup cg_ie with function sample(logic [1:0] ip, logic [1:0] ie, bit race);
    option.per_instance = 1;
    option.name = "spi_interrupt_enables";
    cp_tx: coverpoint ie[0] iff (ip[0]) { bins enabled = {1}; bins masked = {0}; }
    cp_rx: coverpoint ie[1] iff (ip[1]) { bins enabled = {1}; bins masked = {0}; }
    cp_both: coverpoint (ip & ie) { bins both = {2'b11}; }
    cp_race: coverpoint race { bins rx_filled_during_read = {1}; }
  endgroup

  function automatic sareg_e sareg(logic [7:0] a);
    case (a)
      8'h00: return SA_SCKDIV; 8'h04: return SA_SCKMODE; 8'h10: return SA_CSID;   8'h14: return SA_CSDEF;
      8'h18: return SA_CSMODE; 8'h28: return SA_DELAY0;  8'h2C: return SA_DELAY1; 8'h40: return SA_FMT;
      8'h48: return SA_TXDATA; 8'h4C: return SA_RXDATA;  8'h50: return SA_TXMARK; 8'h54: return SA_RXMARK;
      8'h70: return SA_IE;     8'h74: return SA_IP;
      default: return SA_HOLE;
    endcase
  endfunction

  cg_frame u_cg_frame = new();
  cg_ctrl  u_cg_ctrl  = new();
  cg_fifo  u_cg_fifo  = new();
  cg_acc   u_cg_acc   = new();
  cg_ie    u_cg_ie    = new();
  logic [1:0] ip_d, ie_d;
  logic       remp_d;
  bit         f10_seen;

  logic       eof_d, txip_d, rxip_d, irq_d;
  logic [2:0] st_d;

  always @(posedge PCLK) begin
    if (PRESETn) begin
      if (EndOfFrame && !eof_d)
        u_cg_frame.sample(SckMode, Format[0], Format[4:1], ChipSelectMode, ChipSelectID,
                          ChipSelectDef[ChipSelectID], sdiv(SckDiv),
                          {Delay1[15:8] != 0, Delay1[7:0] != 0, Delay0[15:8] != 0, Delay0[7:0] != 0});
      if (ctrl_state != st_d)
        u_cg_ctrl.sample(st_d, ctrl_state);
      begin
        bit drop, remp, tip, rip, irq;
        drop = Memwrite && Entry == SPI_TXDATA && TransmitFIFOFull;
        remp = PSEL && PENABLE && !PWRITE && Entry == SPI_RXDATA && ReceiveFIFOEmpty;
        tip  = InterruptPending[0] && !txip_d;
        rip  = InterruptPending[1] && !rxip_d;
        irq  = SPIIntr && !irq_d;
        if (drop || remp || tip || rip || irq)
          u_cg_fifo.sample(drop, remp, tip, rip, TransmitWatermark, ReceiveWatermark, irq);
      end
      // register map, enables, RXDATA race (added 2026-12-14)
      if (PSEL && PENABLE) u_cg_acc.sample(sareg(Entry), PWRITE);
      begin
        bit race;
        race = PSEL && PENABLE && !PWRITE && Entry == SPI_RXDATA && remp_d && !ReceiveFIFOEmpty;
        if (InterruptPending != ip_d || InterruptEnable != ie_d || race)
          u_cg_ie.sample(InterruptPending, InterruptEnable, race);
      end
      if (SPIIntr !== |(InterruptPending & InterruptEnable))
        $error("[FCOV CHECK] spi: SPIIntr %0b, IP %b, IE %b", SPIIntr, InterruptPending, InterruptEnable);
      // a byte may leave the RX FIFO only when an RXDATA read returns it: in the access phase of
      // that read (read data already captured, empty flag clear) or in the setup phase of the
      // next back-to-back RXDATA read (it captures the byte at this edge). Otherwise the byte
      // is lost (finding F-10: the pop is gated by PSEL only, not by the phase or PWRITE).
      if (ReceiveFIFOReadInc &&
          !(PSEL && !PWRITE && Entry == SPI_RXDATA && (PENABLE ? !prdata_empty : !ReceiveFIFOEmpty))
          && !f10_seen) begin
        f10_seen = 1'b1;
`ifdef FCOV_FINDINGS_FATAL
        $error("[FCOV FINDING F-10] spi: RX FIFO popped outside an RXDATA read that returns the byte (byte lost)");
`else
        $warning("[FCOV FINDING F-10] spi: RX FIFO popped outside an RXDATA read that returns the byte (byte lost); reported once, see coverage_impl.md");
`endif
      end
    end
  end

  always_ff @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      eof_d <= 1'b0; st_d <= 3'd0; txip_d <= 1'b0; rxip_d <= 1'b0; irq_d <= 1'b0;
      ip_d <= '0; ie_d <= '0; remp_d <= 1'b1;
    end else begin
      ip_d <= InterruptPending; ie_d <= InterruptEnable;
      // FIFO state seen in the setup phase of an RXDATA access
      remp_d <= ReceiveFIFOEmpty;
      eof_d <= EndOfFrame; st_d <= ctrl_state;
      txip_d <= InterruptPending[0]; rxip_d <= InterruptPending[1]; irq_d <= SPIIntr;
    end
  end
endmodule

module cov_bind_spi;
  timeunit 1ns; timeprecision 1ps;
  bind spi_apb spi_cov u_spi_cov (
    .PCLK(PCLK), .PRESETn(PRESETn), .SckMode(SckMode), .ChipSelectMode(ChipSelectMode),
    .ChipSelectID(ChipSelectID), .ChipSelectDef(ChipSelectDef), .Format(Format), .SckDiv(SckDiv),
    .Delay0(Delay0), .Delay1(Delay1), .TransmitFIFOFull(TransmitFIFOFull),
    .TransmitFIFOEmpty(TransmitFIFOEmpty), .ReceiveFIFOEmpty(ReceiveFIFOEmpty),
    .InterruptEnable(InterruptEnable), .InterruptPending(InterruptPending),
    .TransmitWatermark(TransmitWatermark), .ReceiveWatermark(ReceiveWatermark),
    .EndOfFrame(EndOfFrame), .SPIIntr(SPIIntr), .ctrl_state(controller.CurrState),
    .Memwrite(Memwrite), .PSEL(PSEL), .PWRITE(PWRITE), .PENABLE(PENABLE), .Entry(Entry),
    .prdata_empty(PRDATA[31]), .ReceiveFIFOReadInc(ReceiveFIFOReadInc)
  );
endmodule
`endif
