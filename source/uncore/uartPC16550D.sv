// =============================================================================
// uartPC16550D - basic UART, register-compatible subset of the PC16550D
//
// R17 (2026-12-14): reduced from the full PC16550D to a plain TX / RX UART. The full model
// (FIFOs, modem control / status pins, loopback, parity, 5/6/7-bit words, 2 stop bits,
// break, RX timeout, DMA ready lines, separate RCLK / BAUDOUT) is in git history
// (source/uncore/uartPC16550D.sv before R17). Module and file names are kept so the file
// lists, lint and coverage set-ups need no change.
//
// What is left:
//   pins      SIN, SOUT, INTR
//   format    fixed 8 data bits, no parity, 1 stop bit (8N1); single holding register each way
//   baud      PCLK / (2^UART_PRESCALE x {DLM,DLL} x 16), 16x oversampled receiver
//   registers (offset = A[2:0], 16550 layout, so existing drivers keep working)
//     0  DLAB=0: RBR (read) / THR (write)    DLAB=1: DLL
//     1  DLAB=0: IER [0] RX data available, [1] THR empty (other bits read 0)
//        DLAB=1: DLM
//     2  read: IIR (0x04 RX data, 0x02 THR empty, 0x01 none; RX data has priority)
//        write: FCR, ignored (no FIFOs)
//     3  LCR: only bit 7 (DLAB) is writable; reads {DLAB, 7'b000_0011} (8N1)
//     4  MCR: reads 0, writes ignored (no modem pins)
//     5  LSR: [0] DR, [1] OE, [3] FE, [5] THRE, [6] TEMT; OE and FE clear when LSR is read;
//        writes ignored
//     6  MSR: reads 0, writes ignored
//     7  SCR: scratch, read / write
//   INTR = (IER[0] & DR) | (IER[1] & THRE), registered (no IIR-read side effects).
// =============================================================================
module uartPC16550D #(parameter UART_PRESCALE = 1) (
  input  logic       PCLK, PRESETn,                  // UART clock and active low reset
  input  logic [2:0] A,                              // register offset
  input  logic [7:0] Din,                            // write data
  output logic [7:0] Dout,                           // read data
  input  logic       MEMRb, MEMWb,                   // active low read / write strobes
  output logic       INTR,                           // interrupt to the PLIC
  input  logic       SIN,                            // serial in
  output logic       SOUT                            // serial out
);

  // register offsets
  localparam logic [2:0] UART_DLL_RBR = 3'b000;
  localparam logic [2:0] UART_DLM_IER = 3'b001;
  localparam logic [2:0] UART_IIR     = 3'b010;
  localparam logic [2:0] UART_LCR     = 3'b011;
  localparam logic [2:0] UART_LSR     = 3'b101;
  localparam logic [2:0] UART_SCR     = 3'b111;   // 3'b100 MCR, 3'b110 MSR: read 0

  typedef enum logic [1:0] {UART_IDLE, UART_ACTIVE, UART_DONE, UART_BREAK} statetype;

  // registers
  logic                         DLAB;
  logic [7:0]                   DLL, DLM, SCR;
  logic [1:0]                   IER;
  logic [7:0]                   RBR;
  logic                         rxdataready, overrunerr, framingerr;

  // receive
  logic                         SINd, SINsync;
  logic [16+UART_PRESCALE-1:0]  baudcount;
  logic                         baudpulse, baudpulseComb;
  statetype                     rxstate, txstate;
  logic [3:0]                   rxoversampledcnt, rxbitsreceived;
  logic                         rxcentered;
  logic [9:0]                   rxshiftreg;              // start, 8 data, stop
  logic [7:0]                   rxdata;
  logic                         rxstopbit;

  // transmit
  logic [7:0]                   TXHR;
  logic                         txhrfull, txsrfull;
  logic [10:0]                  txsr;                    // start, 8 data, stop, idle padding
  logic [3:0]                   txoversampledcnt, txbitssent;
  logic                         txnextbit, thrwrite, txload;
  logic                         THRE;

  // interrupts
  logic                         rxintr, thrintr;

  logic                         wr, rd;
  assign wr   = ~MEMWb;
  assign rd   = ~MEMRb;

  ///////////////////////////////////////////
  // input synchroniser (2 flops)
  ///////////////////////////////////////////
  always_ff @(posedge PCLK or negedge PRESETn)
    if (~PRESETn) {SINd, SINsync} <= 2'b11;
    else          {SINd, SINsync} <= {SIN, SINd};

  ///////////////////////////////////////////
  // register interface
  ///////////////////////////////////////////
  always_ff @(posedge PCLK or negedge PRESETn)
    if (~PRESETn) begin
      DLAB <= 1'b0;
      DLL  <= 8'd1;                                // {DLM,DLL} must not be 0
      DLM  <= 8'd0;
      IER  <= 2'b00;
      SCR  <= 8'd0;
    end else if (wr) begin
      case (A)
        UART_DLL_RBR: if (DLAB) DLL <= Din;          // DLAB = 0: THR (transmit section)
        UART_DLM_IER: if (DLAB) DLM <= Din; else IER <= Din[1:0];
        UART_LCR:     DLAB <= Din[7];
        UART_SCR:     SCR  <= Din;
        default:      ;                              // FCR, MCR, LSR, MSR: ignored
      endcase
    end

  always_ff @(posedge PCLK or negedge PRESETn)
    if (~PRESETn) Dout <= 8'h00;
    else case (A)
      UART_DLL_RBR: Dout <= DLAB ? DLL : RBR;
      UART_DLM_IER: Dout <= DLAB ? DLM : {6'b0, IER};
      UART_IIR:     Dout <= rxintr ? 8'h04 : thrintr ? 8'h02 : 8'h01;
      UART_LCR:     Dout <= {DLAB, 7'b000_0011};
      UART_LSR:     Dout <= {1'b0, THRE & ~txsrfull, THRE, 1'b0, framingerr, 1'b0, overrunerr, rxdataready};
      UART_SCR:     Dout <= SCR;
      default:      Dout <= 8'h00;                  // MCR, MSR
    endcase

  ///////////////////////////////////////////
  // baud rate generator: one pulse every 2^UART_PRESCALE x {DLM,DLL} PCLKs (16x the bit rate)
  ///////////////////////////////////////////
  always_ff @(posedge PCLK or negedge PRESETn)
    if (~PRESETn) begin
      baudcount <= 1;
      baudpulse <= 1'b0;
    end else if (wr & DLAB & (A == UART_DLL_RBR | A == UART_DLM_IER)) begin
      baudcount <= 1;                                 // restart with the new divisor
    end else begin
      baudpulse <= baudpulseComb;
      baudcount <= baudpulseComb ? 1 : baudcount + 1;
    end
  assign baudpulseComb = (baudcount == {DLM, DLL, {(UART_PRESCALE){1'b0}}});

  ///////////////////////////////////////////
  // receiver: start bit, 8 data bits, stop bit, sampled in the middle of each bit
  ///////////////////////////////////////////
  always_ff @(posedge PCLK or negedge PRESETn)
    if (~PRESETn) begin
      rxstate          <= UART_IDLE;
      rxoversampledcnt <= '0;
      rxbitsreceived   <= '0;
    end else begin
      if (rxstate == UART_IDLE & ~SINsync) begin      // start bit
        rxstate          <= UART_ACTIVE;
        rxoversampledcnt <= '0;
        rxbitsreceived   <= '0;
      end else if (baudpulse & (rxstate == UART_ACTIVE)) begin
        rxoversampledcnt <= rxoversampledcnt + 4'b1;
        if (rxcentered) rxbitsreceived <= rxbitsreceived + 4'b1;
        if (rxbitsreceived == 4'd10) rxstate <= UART_DONE;
      end else if (rxstate == UART_DONE | rxstate == UART_BREAK) begin
        // a frame without stop bit and an all-zero line (break): wait for the line to idle
        if (~rxstopbit & ~SINsync) rxstate <= UART_BREAK;
        else                       rxstate <= UART_IDLE;
      end
    end

  assign rxcentered = baudpulse & (rxoversampledcnt == 4'b1000);

  always_ff @(posedge PCLK or negedge PRESETn)
    if (~PRESETn)        rxshiftreg <= 10'b00_0000_0001;
    else if (rxcentered) rxshiftreg <= {rxshiftreg[8:0], SINsync};

  // after 10 samples: rxshiftreg[9] start, [8] data bit 0 ... [1] data bit 7, [0] stop
  assign rxdata    = {rxshiftreg[1], rxshiftreg[2], rxshiftreg[3], rxshiftreg[4],
                      rxshiftreg[5], rxshiftreg[6], rxshiftreg[7], rxshiftreg[8]};
  assign rxstopbit = rxshiftreg[0];

  // receive buffer register, data ready, overrun / framing flags
  always_ff @(posedge PCLK or negedge PRESETn)
    if (~PRESETn) begin
      RBR         <= 8'd0;
      rxdataready <= 1'b0;
      overrunerr  <= 1'b0;
      framingerr  <= 1'b0;
    end else begin
      if (rxstate == UART_DONE) begin
        RBR         <= rxdata;
        rxdataready <= 1'b1;
        if (rxdataready) overrunerr <= 1'b1;          // previous byte not read: lost
        if (~rxstopbit)  framingerr <= 1'b1;
      end else if (rd & (A == UART_DLL_RBR) & ~DLAB) begin
        rxdataready <= 1'b0;                          // reading RBR empties it
      end
      if (rd & (A == UART_LSR) & (rxstate != UART_DONE)) begin
        overrunerr <= 1'b0;                           // reading LSR clears the error flags
        framingerr <= 1'b0;
      end
    end

  ///////////////////////////////////////////
  // transmitter: holding register -> shift register -> SOUT, LSB first
  ///////////////////////////////////////////
  always_ff @(posedge PCLK or negedge PRESETn)
    if (~PRESETn) begin
      txstate          <= UART_IDLE;
      txoversampledcnt <= '0;
      txbitssent       <= '0;
    end else if ((txstate == UART_IDLE) & txsrfull) begin
      txstate          <= UART_ACTIVE;
      txoversampledcnt <= 4'b1;
      txbitssent       <= '0;
    end else if (baudpulse & (txstate == UART_ACTIVE)) begin
      txoversampledcnt <= txoversampledcnt + 4'b1;
      if (txnextbit) begin
        txbitssent <= txbitssent + 4'b1;
        if (txbitssent == 4'd9) txstate <= UART_DONE;  // start + 8 data + stop sent
      end
    end else if (txstate == UART_DONE) begin
      txstate <= UART_IDLE;
    end

  assign txnextbit = baudpulse & (txoversampledcnt == 4'b0000);

  assign thrwrite = wr & (A == UART_DLL_RBR) & ~DLAB;
  assign txload   = (txstate == UART_IDLE) & txhrfull & ~txsrfull;

  always_ff @(posedge PCLK or negedge PRESETn)
    if (~PRESETn) begin
      TXHR     <= 8'd0;
      txhrfull <= 1'b0;
      txsrfull <= 1'b0;
      txsr     <= 11'h7FF;
    end else begin
      if (thrwrite) begin
        TXHR <= Din;
`ifndef SYNTHESIS
        // synthesis translate_off
        $write("%c", Din);                            // simulation console
        // synthesis translate_on
`endif
      end
      // a THR write in the cycle the holding register moves on keeps it full (new byte)
      if (thrwrite)    txhrfull <= 1'b1;
      else if (txload) txhrfull <= 1'b0;
      if (txload) begin                               // start, data bit 0 .. 7, stop, idle
        txsr     <= {1'b0, TXHR[0], TXHR[1], TXHR[2], TXHR[3], TXHR[4], TXHR[5], TXHR[6], TXHR[7], 2'b11};
        txsrfull <= 1'b1;
      end else if (txstate == UART_DONE)              txsrfull <= 1'b0;
      else if ((txstate == UART_ACTIVE) & txnextbit)  txsr     <= {txsr[9:0], 1'b1};
    end

  assign THRE = ~txhrfull;
  assign SOUT = txsr[10];

  ///////////////////////////////////////////
  // interrupt
  ///////////////////////////////////////////
  assign rxintr  = IER[0] & rxdataready;
  assign thrintr = IER[1] & THRE;

  always_ff @(posedge PCLK or negedge PRESETn)
    if (~PRESETn) INTR <= 1'b0;
    else          INTR <= rxintr | thrintr;          // registered: no glitches on the pin

endmodule
