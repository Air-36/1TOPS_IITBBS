// =============================================================================
// adp_cov - debugger ADP command protocol (socdebug_adp_control, COMMANDS.md)
// =============================================================================
`ifndef ADP_COV_SV
`define ADP_COV_SV
module adp_cov (
  input logic        HCLK, HRESETn,
  input logic        in_action,
  input logic [ 7:0] adp_cmd,
  input logic [ 2:0] param_size,
  input logic        adp_bus_err,
  input logic [ 1:0] HTRANS,
  input logic        HWRITE, HREADY,
  input logic [ 2:0] HSIZE
);
  timeunit 1ns; timeprecision 1ps;

  typedef enum int {AC_A, AC_C, AC_R, AC_S, AC_W, AC_X, AC_B, AC_D, AC_F, AC_M, AC_P, AC_U, AC_V, AC_BAD} acmd_e;
  function automatic acmd_e acmd(logic [7:0] c);
    case (c | 8'h20)                     // case-insensitive
      "a": return AC_A; "c": return AC_C; "r": return AC_R; "s": return AC_S; "w": return AC_W;
      "x": return AC_X; "b": return AC_B; "d": return AC_D; "f": return AC_F; "m": return AC_M;
      "p": return AC_P; "u": return AC_U; "v": return AC_V;
      default: return AC_BAD;
    endcase
  endfunction

  covergroup cg_cmd with function sample(acmd_e c, bit has_param, bit upper);
    option.per_instance = 1;
    option.name = "adp_commands";
    cp_c: coverpoint c;
    cp_param: coverpoint has_param;
    // every command with and without its parameter (S and X take none: not goals)
    x_c_param: cross cp_c, cp_param {
      ignore_bins noparam = binsof(cp_c) intersect {AC_S, AC_X, AC_BAD} && binsof(cp_param) intersect {1};
    }
    cp_case: coverpoint upper { bins lower = {0}; bins upper = {1}; }
  endgroup

  covergroup cg_bus with function sample(bit wr, logic [1:0] size, bit err);
    option.per_instance = 1;
    option.name = "adp_bus";
    cp_wr: coverpoint wr { bins read = {0}; bins write = {1}; }
    cp_size: coverpoint size { bins b = {0}; bins h = {1}; bins w = {2}; ignore_bins r = {3}; }
    x_wr_size: cross cp_wr, cp_size;
    cp_err: coverpoint err { bins bus_error = {1}; }
  endgroup

  cg_cmd u_cg_cmd = new();
  cg_bus u_cg_bus = new();
  logic  act_d, err_d;

  always @(posedge HCLK) begin
    if (HRESETn) begin
      if (in_action && !act_d)
        u_cg_cmd.sample(acmd(adp_cmd), param_size != 3'd0, adp_cmd >= "A" && adp_cmd <= "Z");
      if (HTRANS[1] && HREADY)
        u_cg_bus.sample(HWRITE, HSIZE[1:0], 1'b0);
      if (adp_bus_err && !err_d)
        u_cg_bus.sample(1'b0, 2'd2, 1'b1);
    end
  end
  always_ff @(posedge HCLK or negedge HRESETn)
    if (!HRESETn) begin act_d <= 1'b0; err_d <= 1'b0; end
    else begin act_d <= in_action; err_d <= adp_bus_err; end
endmodule

module cov_bind_adp;
  timeunit 1ns; timeprecision 1ps;
  bind socdebug_adp_control adp_cov u_adp_cov (
    .HCLK(HCLK), .HRESETn(HRESETn), .in_action(adp_state == ADP_ACTION), .adp_cmd(adp_cmd),
    .param_size(adp_param[34:32]), .adp_bus_err(adp_bus_err), .HTRANS(HTRANS2_o),
    .HWRITE(HWRITE_o), .HREADY(HREADY_i), .HSIZE(HSIZE3_o)
  );
endmodule
`endif
