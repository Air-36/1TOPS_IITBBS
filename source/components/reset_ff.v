module reset_ff #(parameter WIDTH = 32, RESET_VAL = 0) (
        input       clk, rst, clr,
        input       [WIDTH-1:0] d,
        output reg  [WIDTH-1:0] q
    );

// // synthesis translate_off
// initial begin
//     q = RESET_VAL;
// end
// // synthesis translate_on

    // R12: the core reset is a SYSCTRL flop output (no combinational reset logic), so the
    // Reset_check07 waiver that used to be here is removed.
    always @(posedge clk or posedge rst) begin
        if (rst) q <= RESET_VAL;
        else if (!clr) q <= d;
    end

endmodule
