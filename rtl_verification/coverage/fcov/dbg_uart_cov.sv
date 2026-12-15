// =============================================================================
// dbg_uart_cov - debugger link UART (socdebug_uart; debugger checklist, added 2026-12-14)
// Bound into socdebug_uart: suite 06 (tb_debugger: part 6 drives the corners), suite 08 and
// every full-SoC bench that instantiates the debugger.
// Checks: the bit-time divider changes only while both engines are idle and no byte waits
// to be sent, and never to a value below 4 (requests below 4 are ignored by design).
// =============================================================================
`ifndef DBG_UART_COV_SV
`define DBG_UART_COV_SV
module dbg_uart_cov (
  input logic        clk, rst_n,
  input logic [ 1:0] rx_state, tx_state,
  input logic [15:0] rx_clk_cnt, half_bit, bit_limit,
  input logic        rx_in,
  input logic        m_axis_tvalid, m_axis_tready,
  input logic [ 7:0] m_axis_tdata, rx_shift_reg,
  input logic        s_axis_tvalid, s_axis_tready,
  input logic [ 7:0] s_axis_tdata,
  input logic [15:0] clks_per_bit_i, clks_per_bit_reg
);
  timeunit 1ns; timeprecision 1ps;

  localparam logic [1:0] RX_IDLE = 2'd0, RX_START = 2'd1, RX_STOP = 2'd3;
  localparam logic [1:0] TX_IDLE = 2'd0;

  typedef enum int {B_ZERO, B_ONES, B_PRINT, B_OTHER} bcls_e;
  function automatic bcls_e bcls(logic [7:0] b);
    if (b == 8'h00) return B_ZERO;
    if (b == 8'hFF) return B_ONES;
    if (b >= 8'h20 && b <= 8'h7E) return B_PRINT;
    return B_OTHER;
  endfunction

  typedef enum int {DV_4_15, DV_16_255, DV_256_UP} dvcls_e;
  function automatic dvcls_e dvcls(logic [15:0] d);
    if (d < 16'd16)  return DV_4_15;
    if (d < 16'd256) return DV_16_255;
    return DV_256_UP;
  endfunction

  // receiver: a byte delivered, a false start bit (glitch), a bad stop bit (byte dropped);
  // delivered byte classes. (A byte landing on a full 16-byte RX FIFO in riscv_debugger_top is
  // not a goal: the ADP drains the FIFO faster than the link fills it.)
  typedef enum int {RE_OK, RE_GLITCH, RE_BAD_STOP} rev_e;
  covergroup cg_rx with function sample(rev_e e, bcls_e b);
    option.per_instance = 1;
    option.name = "dbg_uart_rx";
    cp_e: coverpoint e;
    cp_b: coverpoint b iff (e == RE_OK);
  endgroup

  // transmitter: a byte accepted, while the receiver is busy (full duplex); byte classes
  // (the ADP sends text: printable and control characters); back-to-back bytes (next byte
  // offered while the previous one is still being sent)
  covergroup cg_tx with function sample(bcls_e b, bit duplex, bit b2b);
    option.per_instance = 1;
    option.name = "dbg_uart_tx";
    cp_b: coverpoint b { bins print = {B_PRINT}; bins ctrl = {B_OTHER}; ignore_bins no_text = {B_ZERO, B_ONES}; }
    cp_duplex: coverpoint duplex { bins hit = {1}; }
    cp_b2b: coverpoint b2b { bins hit = {1}; }
  endgroup

  // divider: a new value taken (per class), a request below 4 ignored, a request held while busy
  covergroup cg_div with function sample(bit taken, dvcls_e c, bit too_small, bit deferred);
    option.per_instance = 1;
    option.name = "dbg_uart_divider";
    cp_taken: coverpoint c iff (taken);
    cp_small: coverpoint too_small { bins hit = {1}; }
    cp_defer: coverpoint deferred { bins hit = {1}; }
  endgroup

  cg_rx  u_cg_rx  = new();
  cg_tx  u_cg_tx  = new();
  cg_div u_cg_div = new();

  logic [15:0] div_d, req_d;
  logic        idle_d, txdone_d, v_d;

  always @(posedge clk) begin
    if (rst_n) begin
      bit idle;
      idle = (rx_state == RX_IDLE) && (tx_state == TX_IDLE) && !s_axis_tvalid;
      // ---------------- receiver ----------------
      if (rx_state == RX_START && rx_clk_cnt == half_bit && rx_in)
        u_cg_rx.sample(RE_GLITCH, B_ZERO);
      if (rx_state == RX_STOP && rx_clk_cnt >= bit_limit) begin
        if (!rx_in)
          u_cg_rx.sample(RE_BAD_STOP, B_ZERO);
        else begin
          u_cg_rx.sample(RE_OK, bcls(rx_shift_reg));
        end
      end
      // ---------------- transmitter ----------------
      if (s_axis_tvalid && s_axis_tready)
        u_cg_tx.sample(bcls(s_axis_tdata), rx_state != RX_IDLE, txdone_d);
      // ---------------- divider ----------------
      if (v_d && clks_per_bit_reg != div_d) begin
        if (!idle_d)
          $error("[FCOV CHECK] dbg_uart: divider changed %0d -> %0d while a byte was in flight", div_d, clks_per_bit_reg);
        if (clks_per_bit_reg < 16'd4)
          $error("[FCOV CHECK] dbg_uart: divider set to %0d (minimum 4)", clks_per_bit_reg);
        u_cg_div.sample(1'b1, dvcls(clks_per_bit_reg), 1'b0, 1'b0);
      end
      if (clks_per_bit_i != req_d) begin
        if (clks_per_bit_i < 16'd4)
          u_cg_div.sample(1'b0, DV_4_15, 1'b1, 1'b0);
        else if (!idle && clks_per_bit_i != clks_per_bit_reg)
          u_cg_div.sample(1'b0, DV_4_15, 1'b0, 1'b1);
      end
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      div_d <= '0; req_d <= '0; idle_d <= 1'b1; txdone_d <= 1'b0; v_d <= 1'b0;
    end else begin
      v_d      <= 1'b1;
      div_d    <= clks_per_bit_reg;
      req_d    <= clks_per_bit_i;
      idle_d   <= (rx_state == RX_IDLE) && (tx_state == TX_IDLE) && !s_axis_tvalid;
      // the transmitter went idle in this cycle with the next byte already offered
      txdone_d <= (tx_state != TX_IDLE) && s_axis_tvalid;
    end
  end
endmodule

module cov_bind_dbg_uart;
  timeunit 1ns; timeprecision 1ps;
  bind socdebug_uart dbg_uart_cov u_dbg_uart_cov (
    .clk(clk), .rst_n(rst_n), .rx_state(rx_state), .tx_state(tx_state),
    .rx_clk_cnt(rx_clk_cnt), .half_bit(half_bit), .bit_limit(bit_limit), .rx_in(rx_in),
    .m_axis_tvalid(m_axis_tvalid), .m_axis_tready(m_axis_tready), .m_axis_tdata(m_axis_tdata),
    .rx_shift_reg(rx_shift_reg),
    .s_axis_tvalid(s_axis_tvalid), .s_axis_tready(s_axis_tready), .s_axis_tdata(s_axis_tdata),
    .clks_per_bit_i(clks_per_bit_i), .clks_per_bit_reg(clks_per_bit_reg)
  );
endmodule
`endif
