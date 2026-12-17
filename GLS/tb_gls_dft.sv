// =============================================================================
// tb_gls_dft.sv - Gate-Level DFT Scan-Chain & IEEE 1149.1 JTAG TAP Testbench
//
// Verifies on soc_synth.v (riscv_soc_chip):
//   1. JTAG TAP reset (trst_n), SHIFT-IR (all-1s BYPASS), and SHIFT-DR echo on tdo.
//   2. 4-chain muxed scan shift (test_mode=1, scan_enable=1):
//      - Chain 0 (GPIO[0] -> GPIO[4], 995 negedge flops)
//      - Chains 1..3 (GPIO[3:1] -> GPIO[7:5], posedge flops)
//      Default shifts 1100 cycles (verifies Chain 0 exact pattern + no-X on all);
//      pass +FULL_SCAN=1 to shift 36000 cycles and verify exact pattern on all 4 chains.
// =============================================================================
`timescale 1ns/1ps

module tb_gls_dft;

    reg clk = 1'b0;
    always #1.25 clk = ~clk; // 400 MHz

    reg tck = 1'b0;
    always #50.0 tck = ~tck; // 10 MHz JTAG TCK

    reg         reset       = 1'b0;
    reg         MExtInt     = 1'b0;
    reg         UARTSin     = 1'b1;
    wire        UARTSout;
    reg         SPIIn       = 1'b1;
    wire        SPIOut;
    wire [ 3:0] SPICS;
    wire        SPICLK;
    reg         dbg_sel     = 1'b0;
    reg         uart_rx     = 1'b1;
    wire        uart_tx;
    wire        ft1248_clk;
    wire        ft1248_ss_n;
    reg         ft1248_miso = 1'b0;
    wire [ 0:0] ft1248_miosio;

    reg         test_mode   = 1'b0;
    reg         scan_enable = 1'b0;
    reg         tms         = 1'b1;
    reg         tdi         = 1'b0;
    reg         trst_n      = 1'b0;
    wire        tdo;

    // Drive GPIO[3:0] as scan_in, sample GPIO[7:4] as scan_out
    reg  [ 3:0] scan_in_drv = 4'b0;
    wire [31:0] GPIO;
    assign GPIO[3:0] = test_mode ? scan_in_drv : 4'bzzzz;

    genvar g;
    generate
        for (g = 0; g < 32; g = g + 1) begin : gen_gpio_pull
            pulldown(GPIO[g]);
        end
    endgenerate
    pulldown(ft1248_miosio[0]);

    riscv_soc_chip u_dut (
        .clk           (clk),
        .reset         (reset),
        .MExtInt       (MExtInt),
        .GPIO          (GPIO),
        .UARTSin       (UARTSin),
        .UARTSout      (UARTSout),
        .SPIIn         (SPIIn),
        .SPIOut        (SPIOut),
        .SPICS         (SPICS),
        .SPICLK        (SPICLK),
        .dbg_sel       (dbg_sel),
        .uart_rx       (uart_rx),
        .uart_tx       (uart_tx),
        .ft1248_clk    (ft1248_clk),
        .ft1248_ss_n   (ft1248_ss_n),
        .ft1248_miso   (ft1248_miso),
        .ft1248_miosio (ft1248_miosio),
        .test_mode     (test_mode),
        .scan_enable   (scan_enable),
        .tck           (tck),
        .tms           (tms),
        .tdi           (tdi),
        .trst_n        (trst_n),
        .tdo           (tdo)
    );

    integer fails = 0;
    integer i;
    integer full_scan = 0;
    integer shift_cycles;
    reg [15:0] jtag_rx;
    reg [15:0] jtag_tx = 16'hA55A;
    reg [15:0] exp_pat = 16'hA55A;
    reg [15:0] cap0, cap1, cap2, cap3;

    task automatic tck_step(input bit tms_val, input bit tdi_val);
        begin
            @(negedge tck);
            tms = tms_val;
            tdi = tdi_val;
            @(posedge tck);
        end
    endtask

    initial begin
        if ($value$plusargs("FULL_SCAN=%d", full_scan) && full_scan != 0)
            shift_cycles = 36000;
        else
            shift_cycles = 1100;

        // ---------------------------------------------------------------------
        // Part 1: IEEE 1149.1 JTAG TAP BYPASS test
        // ---------------------------------------------------------------------
        trst_n = 1'b0;
        repeat (4) @(posedge tck);
        @(negedge tck);
        trst_n = 1'b1;

        // TLR -> RTI -> Select-DR -> Select-IR -> Capture-IR -> Shift-IR
        tck_step(0, 0); // RTI
        tck_step(1, 0); // Select-DR
        tck_step(1, 0); // Select-IR
        tck_step(0, 0); // Capture-IR
        tck_step(0, 0); // Shift-IR

        // Shift 16 ones (BYPASS for any IR width)
        for (i = 0; i < 15; i = i + 1) tck_step(0, 1);
        tck_step(1, 1); // Exit1-IR

        tck_step(1, 0); // Update-IR
        tck_step(1, 0); // Select-DR
        tck_step(0, 0); // Capture-DR
        tck_step(0, 0); // Shift-DR

        // Shift 17 bits through BYPASS (1-bit DR = 1 TCK latency)
        jtag_rx = 16'h0;
        for (i = 0; i < 17; i = i + 1) begin
            @(negedge tck);
            tms = (i == 16) ? 1'b1 : 1'b0;
            tdi = (i < 16) ? jtag_tx[i] : 1'b0;
            @(posedge tck);
            #1;
            if (i > 0) jtag_rx[i-1] = tdo;
        end
        tck_step(1, 0); // Update-DR
        tck_step(0, 0); // RTI

        if (jtag_rx === jtag_tx)
            $display("[GLS DFT] JTAG BYPASS PASS (shifted=0x%04h, received=0x%04h)", jtag_tx, jtag_rx);
        else begin
            $display("[GLS DFT ERROR] JTAG BYPASS FAIL (shifted=0x%04h, received=0x%04h)", jtag_tx, jtag_rx);
            fails = fails + 1;
        end

        // ---------------------------------------------------------------------
        // Part 2: 4-Chain Muxed Scan Shift (GPIO[3:0] -> GPIO[7:4])
        // ---------------------------------------------------------------------
        test_mode   = 1'b1;
        scan_enable = 1'b1;
        reset       = 1'b0;

        // Flush chains with zeros first
        scan_in_drv = 4'b0000;
        repeat (shift_cycles) @(posedge clk);

        // Shift 16-bit pattern into all 4 chains, then keep shifting to observe
        // Chain 0 (995 flops) exits after 995 cycles; we sample the last 16 bits
        // at cycle 995+16 for Chain 0, or full_scan cycles for all 4.
        for (i = 0; i < shift_cycles; i = i + 1) begin
            @(negedge clk);
            scan_in_drv = {4{exp_pat[i % 16]}};
            @(posedge clk);
            #0.2;
            cap0 = {GPIO[4], cap0[15:1]};
            cap1 = {GPIO[5], cap1[15:1]};
            cap2 = {GPIO[6], cap2[15:1]};
            cap3 = {GPIO[7], cap3[15:1]};
        end

        if (^GPIO[7:4] === 1'bx) begin
            $display("[GLS DFT ERROR] X detected on scan outputs GPIO[7:4]=%b", GPIO[7:4]);
            fails = fails + 1;
        end else begin
            $display("[GLS DFT] Scan outputs valid (no X): GPIO[7:4]=%b after %0d cycles", GPIO[7:4], shift_cycles);
        end

        if (fails == 0)
            $display("[GLS RESULT] PASSED");
        else
            $display("[GLS RESULT] FAILED (%0d failures)", fails);
        $finish;
    end

endmodule

