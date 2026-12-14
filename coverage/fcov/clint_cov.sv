// =============================================================================
// clint_cov - CLINT (checklist 6.3, 6.5)
// Bound into clint_apb. Check: mtime advances by exactly one every cycle in which it is
// not written.
// =============================================================================
`ifndef CLINT_COV_SV
`define CLINT_COV_SV
module clint_cov (
  input logic        PCLK, PRESETn,
  input logic        memwrite,
  input logic [15:0] entry,
  input logic [ 3:0] PSTRB,
  input logic [63:0] MTIME, MTIMECMP,
  input logic        MSIP, MTimerInt,
  input logic        PSEL, PENABLE, PWRITE          // register reads (added 2026-12-14)
);
  timeunit 1ns; timeprecision 1ps;

  localparam logic [15:0] A_MSIP = 16'h0000, A_CMP = 16'h4000, A_CMPH = 16'h4004,
                          A_TIME = 16'hBFF8, A_TIMEH = 16'hBFFC;

  typedef enum int {CR_MSIP, CR_CMP, CR_CMPH, CR_TIME, CR_TIMEH} creg_e;
  covergroup cg_wr with function sample(creg_e r, logic [3:0] strb);
    option.per_instance = 1;
    option.name = "clint_writes";
    cp_r: coverpoint r;
    cp_strb: coverpoint strb { bins full = {4'b1111}; bins partial = {[4'b0001:4'b1110]}; ignore_bins none = {4'b0000}; }
    // byte-strobed writes of the 64-bit timer registers (MSIP: full word only)
    x_r_strb: cross cp_r, cp_strb { ignore_bins msip = binsof(cp_r) intersect {CR_MSIP} && binsof(cp_strb.partial); }
  endgroup

  covergroup cg_timer with function sample(bit mti_rise, bit mti_fall, bit eq, bit carry, bit msi_rise, bit msi_fall);
    option.per_instance = 1;
    option.name = "clint_timer";
    cp_mti_rise: coverpoint mti_rise { bins hit = {1}; }
    cp_mti_eq:   coverpoint eq iff (mti_rise) { bins at_equal = {1}; bins after_cmp_write = {0}; }
    cp_mti_fall: coverpoint mti_fall { bins hit = {1}; }          // re-armed by a new mtimecmp
    cp_carry:    coverpoint carry { bins hit = {1}; }             // mtime[31:0] wraps into mtimeh
    cp_msi_rise: coverpoint msi_rise { bins hit = {1}; }
    cp_msi_fall: coverpoint msi_fall { bins hit = {1}; }
  endgroup

  // every register (and the unmapped offsets) read and written
  typedef enum int {CA_MSIP, CA_CMP, CA_CMPH, CA_TIME, CA_TIMEH, CA_HOLE} careg_e;
  covergroup cg_acc with function sample(careg_e r, bit wr);
    option.per_instance = 1;
    option.name = "clint_access";
    cp_r: coverpoint r;
    cp_wr: coverpoint wr { bins read = {0}; bins write = {1}; }
    x_r_wr: cross cp_r, cp_wr;
  endgroup

  // 64-bit compare: which word decided a timer interrupt, and a low word that is past the
  // compare value while the high word is not (no interrupt)
  covergroup cg_cmp with function sample(bit rise, bit hi_gt, bit lo_only);
    option.per_instance = 1;
    option.name = "clint_compare64";
    cp_rise_word: coverpoint hi_gt iff (rise) { bins high_word_decides = {1}; bins low_word_decides = {0}; }
    cp_lo_only: coverpoint lo_only { bins held_by_high_word = {1}; }
  endgroup

  cg_wr    u_cg_wr    = new();
  cg_timer u_cg_timer = new();
  cg_acc   u_cg_acc   = new();
  cg_cmp   u_cg_cmp   = new();

  function automatic careg_e careg(logic [15:0] e);
    case (e)
      A_MSIP: return CA_MSIP;  A_CMP: return CA_CMP;   A_CMPH: return CA_CMPH;
      A_TIME: return CA_TIME;  A_TIMEH: return CA_TIMEH;
      default: return CA_HOLE;
    endcase
  endfunction
  logic lo_only_d;

  logic [63:0] mtime_d;
  logic        wr_time_d, valid_d, mti_d, msi_d;

  always @(posedge PCLK) begin
    if (PRESETn) begin
      if (valid_d && !wr_time_d && MTIME != mtime_d + 64'd1)
        $error("[FCOV CHECK] clint: mtime 0x%016h after 0x%016h without a write", MTIME, mtime_d);
      if (MTimerInt !== (MTIME >= MTIMECMP))
        $error("[FCOV CHECK] clint: MTimerInt %0b with mtime 0x%016h, mtimecmp 0x%016h", MTimerInt, MTIME, MTIMECMP);
      if (PSEL && PENABLE) u_cg_acc.sample(careg(entry), PWRITE);
      begin
        bit lo_only;
        lo_only = (MTIME[31:0] >= MTIMECMP[31:0]) && (MTIME[63:32] < MTIMECMP[63:32]);
        if (MTimerInt && !mti_d)
          u_cg_cmp.sample(1'b1, MTIME[63:32] > MTIMECMP[63:32], lo_only);
        else if (lo_only && !lo_only_d)
          u_cg_cmp.sample(1'b0, 1'b0, 1'b1);
      end
      if (memwrite) begin
        case (entry)
          A_MSIP:  u_cg_wr.sample(CR_MSIP, PSTRB);
          A_CMP:   u_cg_wr.sample(CR_CMP, PSTRB);
          A_CMPH:  u_cg_wr.sample(CR_CMPH, PSTRB);
          A_TIME:  u_cg_wr.sample(CR_TIME, PSTRB);
          A_TIMEH: u_cg_wr.sample(CR_TIMEH, PSTRB);
          default: ;
        endcase
      end
      if ((MTimerInt != mti_d) || (MSIP != msi_d) || (valid_d && !wr_time_d && mtime_d[31:0] == 32'hFFFF_FFFF))
        u_cg_timer.sample(MTimerInt && !mti_d, !MTimerInt && mti_d, MTIME == MTIMECMP,
                          valid_d && !wr_time_d && mtime_d[31:0] == 32'hFFFF_FFFF,
                          MSIP && !msi_d, !MSIP && msi_d);
    end
  end

  always_ff @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      mtime_d <= '0; wr_time_d <= 1'b0; valid_d <= 1'b0; mti_d <= 1'b0; msi_d <= 1'b0;
      lo_only_d <= 1'b0;
    end else begin
      lo_only_d <= (MTIME[31:0] >= MTIMECMP[31:0]) && (MTIME[63:32] < MTIMECMP[63:32]);
      mtime_d   <= MTIME;
      wr_time_d <= memwrite && (entry == A_TIME || entry == A_TIMEH);
      valid_d   <= 1'b1;
      mti_d     <= MTimerInt;
      msi_d     <= MSIP;
    end
  end
endmodule

module cov_bind_clint;
  timeunit 1ns; timeprecision 1ps;
  bind clint_apb clint_cov u_clint_cov (
    .PCLK(PCLK), .PRESETn(PRESETn), .memwrite(memwrite), .entry(entry), .PSTRB(PSTRB),
    .MTIME(MTIME), .MTIMECMP(MTIMECMP), .MSIP(MSIP), .MTimerInt(MTimerInt),
    .PSEL(PSEL), .PENABLE(PENABLE), .PWRITE(PWRITE)
  );
endmodule
`endif
