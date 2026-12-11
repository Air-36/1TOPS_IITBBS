// =============================================================================
// dbg_step_cov - debugger halt / step controller (core_step_controller)
// States: 0 RUN, 1 HALTED, 2 STEPPING, 3 DONE.
// =============================================================================
`ifndef DBG_STEP_COV_SV
`define DBG_STEP_COV_SV
module dbg_step_cov (
  input logic       clk, rst_n,
  input logic [1:0] state, next_state,
  input logic       halt_req_i, auto_halt_req_i, step_mode_i, instr_retired_i,
  input logic       watchdog_hit
);
  timeunit 1ns; timeprecision 1ps;

  typedef enum int {T_RUN_HALT_REQ, T_RUN_HALT_AUTO, T_HALT_STEP, T_STEP_DONE_RETIRE, T_STEP_DONE_MODE,
                    T_STEP_DONE_WDOG, T_STEP_RUN, T_DONE_HALT, T_DONE_RUN, T_HALT_RUN} st_tr_e;
  covergroup cg_tr with function sample(st_tr_e t);
    option.per_instance = 1;
    option.name = "debug_step_controller";
    cp_t: coverpoint t;
  endgroup
  cg_tr u_cg_tr = new();

  always @(posedge clk) begin
    if (rst_n && state != next_state) begin
      st_tr_e t;
      bit     known;
      known = 1'b1;
      case ({state, next_state})
        4'b00_01: t = auto_halt_req_i && !halt_req_i ? T_RUN_HALT_AUTO : T_RUN_HALT_REQ;
        4'b01_10: t = T_HALT_STEP;
        4'b10_11: t = step_mode_i ? T_STEP_DONE_MODE : instr_retired_i ? T_STEP_DONE_RETIRE : T_STEP_DONE_WDOG;
        4'b10_00: t = T_STEP_RUN;
        4'b11_01: t = T_DONE_HALT;
        4'b11_00: t = T_DONE_RUN;
        4'b01_00: t = T_HALT_RUN;
        default: begin known = 1'b0; t = T_HALT_RUN; end
      endcase
      if (!known)
        $error("[FCOV CHECK] debug step controller: transition %0d -> %0d", state, next_state);
      else begin
        if (t == T_STEP_DONE_WDOG && !watchdog_hit)
          $error("[FCOV CHECK] debug step controller: step ended without a retire or the watchdog");
        u_cg_tr.sample(t);
      end
    end
  end
endmodule

module cov_bind_dbg_step;
  timeunit 1ns; timeprecision 1ps;
  bind core_step_controller dbg_step_cov u_dbg_step_cov (
    .clk(clk), .rst_n(rst_n), .state(state), .next_state(next_state),
    .halt_req_i(halt_req_i), .auto_halt_req_i(auto_halt_req_i), .step_mode_i(step_mode_i),
    .instr_retired_i(instr_retired_i), .watchdog_hit(watchdog_cnt >= WATCHDOG_LIMIT - 1)
  );
endmodule
`endif
