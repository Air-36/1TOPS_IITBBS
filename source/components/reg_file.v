module reg_file #(parameter DATA_WIDTH = 32) (
        input       clk,
        input       wr_en,
        input       [4:0] rd_addr1, rd_addr2, wr_addr,
        input       [DATA_WIDTH-1:0] wr_data,
        output      [DATA_WIDTH-1:0] rd_data1, rd_data2,

        // Auxiliary Debug Read Port (combinational, scan-friendly, non-intrusive)
        input       [4:0]            dbg_rd_addr,
        output      [DATA_WIDTH-1:0] dbg_rd_data
    );

    reg [DATA_WIDTH-1:0] reg_file_arr [0:31];

// // synthesis translate_off
// initial begin
//     reg_file_arr[0] = 0; // hardwired x0 - 0
// end
// // synthesis translate_on

// register file write logic (synchronous)
    // spyglass disable_block STARC-2.3.4.3 STARC05-2.3.4.3 AsyncResetOrSet Clock_check04 ClockEdgeinfo Ar_resetcross01
    // SMD: Flip-flop has neither async reset / Recommended edge of clock not used / Unsynchronized reset crossing to unreset storage
    // SJ: Written on the FALLING clock edge on purpose (write-before-read): the instruction in
    //     Writeback writes in the first half of the cycle, the instruction in Decode reads the
    //     new value in the second half and registers it at the next rising edge. This is how the
    //     pipeline resolves the W->D read-after-write hazard without a W->D bypass mux; the
    //     hazard unit only forwards M->E and W->E. Cost: a half-cycle path (W-stage flops ->
    //     register file, 5 ns at 100 MHz) for STA, and falling-edge flops for DFT (own scan chain
    //     or lock-up latches). No reset: RISC-V leaves x1..x31 undefined after reset and software
    //     initialises them. Reset crossings into the array (Ar_resetcross01) only matter for the
    //     register being written in the cycle the core reset asserts; every register is
    //     undefined after a core reset anyway. x0 is not stored (reads of x0 return 0).
    always @(negedge clk) begin
        if (wr_en) reg_file_arr[wr_addr] <= wr_data;
    end
    // spyglass enable_block STARC-2.3.4.3 STARC05-2.3.4.3 AsyncResetOrSet Clock_check04 ClockEdgeinfo Ar_resetcross01

// register file read logic (combinational)
    assign rd_data1 = ( rd_addr1 != 0 ) ? reg_file_arr[rd_addr1] : 0;
    assign rd_data2 = ( rd_addr2 != 0 ) ? reg_file_arr[rd_addr2] : 0;

// Debug read port
    assign dbg_rd_data = ( dbg_rd_addr != 0 ) ? reg_file_arr[dbg_rd_addr] : 0;

endmodule
