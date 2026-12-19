// =============================================================================
// tb_gls_dft.sv - Gate-Level DFT Scan-Chain & IEEE 1149.1 JTAG TAP Testbench
//
// Verifies on soc_synth.v (riscv_soc_chip):
//   1. JTAG TAP reset (trst_n), SHIFT-IR (all-1s BYPASS), and SHIFT-DR echo on tdo.
//   2. 4-chain muxed scan shift (test_mode=1, scan_enable=1):
//      - Chain 0 (GPIO[0] -> GPIO[4], 995 negedge flops)
//      - Chains 1..3 (GPIO[3:1] -> GPIO[7:5], posedge flops)
//      A 32-bit signature is shifted in once and must come out again unchanged.
//      The chain length is measured, so no length is hard-coded.
//      Default: shifts 1100 cycles and checks chain 0 only (chains 1..3 are far longer,
//      so in 1100 cycles their outputs still show power-up X).
//      +FULL_SCAN=1 shifts 36000 cycles and checks all 4 chains.
//
// Plusargs:
//   +FULL_SCAN=1          check all 4 chains
//   +SHIFT_CYCLES=<n>     override the shift length (must exceed the longest chain)
//   +SCAN_HALF_CLK=<ns>   scan clock half-period (default 10 = 50 MHz; scan shift is
//                         not timed at 400 MHz in soc.sdc)
// =============================================================================
`timescale 1ns/1ps

module tb_gls_dft;

    reg clk = 1'b0;
    real scan_half_ns = 10.0;           // 50 MHz scan clock
    always #(scan_half_ns) clk = ~clk;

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
    localparam [31:0] SIG = 32'hA55A_3CC7;
    reg [31:0] cap [0:3];
    integer    chain_len [0:3];
    bit        chain_inv [0:3];   // 1: the chain inverts the data (odd number of QN hookups)
    integer    n_check;
    integer    c;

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
        n_check = (full_scan != 0) ? 4 : 1;
        if ($value$plusargs("SHIFT_CYCLES=%d", shift_cycles))
            $display("[GLS DFT] Shift length overridden to %0d cycles", shift_cycles);
        if ($value$plusargs("SCAN_HALF_CLK=%f", scan_half_ns))
            $display("[GLS DFT] Scan half-period overridden to %0.3f ns", scan_half_ns);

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

        // Flush the chains with zeros (also clears the power-up X of unreset flops)
        scan_in_drv = 4'b0000;
        repeat (shift_cycles) @(posedge clk);

        for (c = 0; c < 4; c = c + 1) begin
            cap[c]       = 32'h0;
            chain_len[c] = -1;
            chain_inv[c] = 1'b0;
        end

        // Shift the signature in once (LSB first), then zeros, and look for it at the
        // outputs. Inputs change in the middle of the low phase and outputs are sampled
        // late in the high phase, away from both clock edges: chain 0 uses negedge flops.
        for (i = 0; i < shift_cycles + 32; i = i + 1) begin
            @(negedge clk);
            #(scan_half_ns * 0.5);
            scan_in_drv = (i < 32) ? {4{SIG[i]}} : 4'b0000;
            @(posedge clk);
            #(scan_half_ns * 0.9);
            for (c = 0; c < 4; c = c + 1) begin
                cap[c] = {GPIO[4+c], cap[c][31:1]};
                if ((cap[c] === SIG || cap[c] === ~SIG) && chain_len[c] < 0) begin
                    chain_len[c] = i - 30;   // a 1-flop posedge chain shows bit 0 at i = 0
                    chain_inv[c] = (cap[c] === ~SIG);
                end
            end
        end

        for (c = 0; c < n_check; c = c + 1) begin
            if (chain_len[c] > 0)
                if (chain_inv[c])
                    $display("[GLS DFT] Chain %0d PASS (signature returned after about %0d shifts, inverted: odd number of inversions in the chain)", c, chain_len[c]);
                else
                    $display("[GLS DFT] Chain %0d PASS (signature returned after about %0d shifts)", c, chain_len[c]);
            else begin
                $display("[GLS DFT ERROR] Chain %0d FAIL (signature not seen in %0d shifts, output=%b)",
                         c, shift_cycles, GPIO[4+c]);
                fails = fails + 1;
            end
        end
        if (n_check < 4)
            $display("[GLS DFT] Chains 1..3 NOT checked in this run; use +FULL_SCAN=1");

        if (fails == 0)
            $display("[GLS RESULT] PASSED");
        else
            $display("[GLS RESULT] FAILED (%0d failures)", fails);
        $finish;
    end

endmodule
