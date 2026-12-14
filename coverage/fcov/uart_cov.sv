// =============================================================================
// uart_cov - UART features (checklist 6.3, 6.4, 6.5)
// Bound into uartPC16550D: UART unit UVM bench, coreless and full-SoC UVM tests, suite 05.
// R17 (2026-12-14): rewritten for the reduced UART (8N1 TX / RX, 16550 register layout,
// no FIFOs, no modem pins). The model of the full PC16550D is in git history.
// Check: INTR is the registered (IER[0] & DR) | (IER[1] & THR empty).
// =============================================================================
`ifndef UART_COV_SV
`define UART_COV_SV
module uart_cov (
  input logic       PCLK, PRESETn,
  input logic [2:0] A,
  input logic [7:0] Din,
  input logic       MEMRb, MEMWb,
  input logic       DLAB,
  input logic [7:0] DLL, DLM,
  input logic [1:0] IER,
  input logic [1:0] rxstate, txstate,
  input logic       rxstopbit, rxdataready, overrunerr, framingerr, THRE,
  input logic [7:0] rxdata,
  input logic       INTR
);
  timeunit 1ns; timeprecision 1ps;

  localparam logic [1:0] ST_DONE = 2'd2;

  typedef enum int {D_ONE, D_SMALL, D_MID, D_LARGE} div_e;
  function automatic div_e div_class(logic [15:0] d);
    if (d <= 16'd1)  return D_ONE;
    if (d < 16'd16)  return D_SMALL;
    if (d < 16'd256) return D_MID;
    return D_LARGE;
  endfunction

  typedef enum int {B_ZERO, B_ONES, B_PRINT, B_OTHER} bcls_e;
  function automatic bcls_e bcls(logic [7:0] b);
    if (b == 8'h00) return B_ZERO;
    if (b == 8'hFF) return B_ONES;
    if (b >= 8'h20 && b <= 8'h7E) return B_PRINT;
    return B_OTHER;
  endfunction

  // characters: direction x divisor class, byte classes, receive errors
  covergroup cg_char with function sample(bit tx, div_e dv, bcls_e b, bit fe, bit oe);
    option.per_instance = 1;
    option.name = "uart_characters";
    cp_dir: coverpoint tx { bins rx = {0}; bins tx = {1}; }
    cp_div: coverpoint dv;
    x_dir_div: cross cp_dir, cp_div;
    cp_rx_byte: coverpoint b iff (!tx);
    cp_fe: coverpoint fe iff (!tx) { bins framing_error = {1}; }
    cp_oe: coverpoint oe iff (!tx) { bins overrun = {1}; }
  endgroup

  // interrupts: raised by RX data and by THR empty
  covergroup cg_intr with function sample(bit rx, bit thr);
    option.per_instance = 1;
    option.name = "uart_interrupts";
    cp_rx:  coverpoint rx  { bins rx_data = {1}; }
    cp_thr: coverpoint thr { bins thr_empty = {1}; }
  endgroup

  // register accesses (DLAB-dependent map); MCR / MSR / FCR / LSR writes are accepted and ignored
  typedef enum int {U_RBR_RD, U_THR_WR, U_IER_RD, U_IER_WR, U_IIR_RD, U_FCR_WR, U_LCR_RD, U_LCR_WR,
                    U_MCR_RD, U_MCR_WR, U_LSR_RD, U_LSR_WR, U_MSR_RD, U_MSR_WR, U_SCR_RD, U_SCR_WR,
                    U_DLL_RD, U_DLL_WR, U_DLM_RD, U_DLM_WR} ureg_e;
  covergroup cg_reg with function sample(ureg_e r);
    option.per_instance = 1;
    option.name = "uart_registers";
    cp_r: coverpoint r;
  endgroup

  cg_char u_cg_char = new();
  cg_intr u_cg_intr = new();
  cg_reg  u_cg_reg  = new();

  logic [1:0] rx_d, tx_d;
  logic       intr_exp_d, v_d, rxi_d, thri_d;

  always @(posedge PCLK) begin
    if (PRESETn) begin
      bit rxi, thri;
      rxi  = IER[0] & rxdataready;
      thri = IER[1] & THRE;
      if (v_d && INTR !== intr_exp_d)
        $error("[FCOV CHECK] uart: INTR %0b, expected %0b", INTR, intr_exp_d);
      if ((rxi && !rxi_d) || (thri && !thri_d)) u_cg_intr.sample(rxi && !rxi_d, thri && !thri_d);
      // a received character (the cycle it is stored) and a character sent
      if (rxstate == ST_DONE && rx_d != ST_DONE)
        u_cg_char.sample(1'b0, div_class({DLM, DLL}), bcls(rxdata), !rxstopbit, rxdataready);
      if (txstate == ST_DONE && tx_d != ST_DONE)
        u_cg_char.sample(1'b1, div_class({DLM, DLL}), B_ZERO, 1'b0, 1'b0);
      // register accesses
      if (!MEMRb || !MEMWb) begin
        ureg_e r;
        bit    wr;
        wr = !MEMWb;
        case (A)
          3'd0: r = DLAB ? (wr ? U_DLL_WR : U_DLL_RD) : (wr ? U_THR_WR : U_RBR_RD);
          3'd1: r = DLAB ? (wr ? U_DLM_WR : U_DLM_RD) : (wr ? U_IER_WR : U_IER_RD);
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

  always_ff @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      rx_d <= '0; tx_d <= '0; intr_exp_d <= 1'b0; v_d <= 1'b0; rxi_d <= 1'b0; thri_d <= 1'b0;
    end else begin
      rx_d       <= rxstate;
      tx_d       <= txstate;
      v_d        <= 1'b1;
      intr_exp_d <= (IER[0] & rxdataready) | (IER[1] & THRE);
      rxi_d      <= IER[0] & rxdataready;
      thri_d     <= IER[1] & THRE;
    end
  end
endmodule

module cov_bind_uart;
  timeunit 1ns; timeprecision 1ps;
  bind uartPC16550D uart_cov u_uart_cov (
    .PCLK(PCLK), .PRESETn(PRESETn), .A(A), .Din(Din), .MEMRb(MEMRb), .MEMWb(MEMWb),
    .DLAB(DLAB), .DLL(DLL), .DLM(DLM), .IER(IER), .rxstate(rxstate), .txstate(txstate),
    .rxstopbit(rxstopbit), .rxdataready(rxdataready), .overrunerr(overrunerr),
    .framingerr(framingerr), .THRE(THRE), .rxdata(rxdata), .INTR(INTR)
  );
endmodule
`endif
