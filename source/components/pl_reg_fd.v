module pl_reg_fd (
        input             clk, reset,
        input             StallD,
        input             FlushD,
        input             IFU_DataPhase,
        input             FetchErrF,          // R10: the fetch of InstrF completed with AHB ERROR
        input      [31:0] InstrF, PCF, PCPlus4F,
        output reg [31:0] InstrD, PCD, PCPlus4D,
        output reg        ValidD,
        output reg        InstrAccessFaultD   // R10: this slot is an instruction access fault (cause 1)
    );

// // synthesis translate_off
// initial begin
//     InstrD = 32'h00000013; PCD = 0; PCPlus4D = 0; ValidD = 0;
// end
// // synthesis translate_on

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            InstrD   <= 32'h00000013;
            PCD      <= 32'd0;
            PCPlus4D <= 32'd0;
            ValidD   <= 1'b0;
            InstrAccessFaultD <= 1'b0;
        end else if (FlushD) begin
            InstrD   <= 32'h00000013;
            PCD      <= 32'd0;
            PCPlus4D <= 32'd0;
            ValidD   <= 1'b0;
            InstrAccessFaultD <= 1'b0;
        end else if (!StallD) begin
            if (IFU_DataPhase) begin
                // R10: the word of a faulted fetch is not an instruction (HRDATA is undefined in
                // an ERROR response). It enters D as a NOP that carries the fault, so it cannot
                // branch, write a register or access memory before its trap is taken in M.
                InstrD   <= FetchErrF ? 32'h00000013 : InstrF;
                PCD      <= PCF;
                PCPlus4D <= PCPlus4F;
                ValidD   <= 1'b1;
                InstrAccessFaultD <= FetchErrF;
            end else begin
                InstrD   <= 32'h00000013;
                PCD      <= 32'd0;
                PCPlus4D <= 32'd0;
                ValidD   <= 1'b0;
                InstrAccessFaultD <= 1'b0;
            end
        end
    end

endmodule
