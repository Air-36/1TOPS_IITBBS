// =============================================================================
// tb_gls.sv - Gate-Level Simulation (GLS) testbench for riscv_soc_chip
//
// Verifies the synthesized netlist (soc_synth.v) with TSMC 28nm standard cells,
// 1.8V I/O pads (tphn28hpcpgv18), 32 KB SRAMs, and 4 KB Boot ROM.
// Exercises power-on reset, 4 KB Boot ROM execution, and SPI boot stream
// loading via spi_partner_model (mode0.bin).
//
// Plusargs:
//   +STREAM=<path>   SPI boot stream binary (default: ../rtl_verification/final_tests/09_spi_boot_e2e/build/mode0.bin)
//   +TIMEOUT=<ns>    Simulation timeout in ns (default: 500000)
// =============================================================================
`timescale 1ns/1ps

module tb_gls;

    // 400 MHz clock (2.5 ns period) — override with +HALF_CLK=<ns> if desired
    real half_clk_ns = 1.25;
    reg  clk = 1'b0;
    always #(half_clk_ns) clk = ~clk;

    reg reset = 1'b1;

    // External pins
    reg         MExtInt     = 1'b0;
    wire [31:0] GPIO;
    reg         UARTSin     = 1'b1;
    wire        UARTSout;
    wire        SPIIn;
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

    // DFT & JTAG TAP tied off for functional mode
    reg         test_mode   = 1'b0;
    reg         scan_enable = 1'b0;
    reg         tck         = 1'b0;
    reg         tms         = 1'b1;
    reg         tdi         = 1'b0;
    reg         trst_n      = 1'b0;
    wire        tdo;

    // Weak pull-down on undriven GPIO pins to avoid floating pad warnings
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

    spi_partner_model u_spi (
        .cs_n (SPICS[0]),
        .sclk (SPICLK),
        .miso (SPIIn)
    );

    string stream_path;
    integer timeout_ns;
    integer x_errors = 0;

    initial begin
        if (!$value$plusargs("STREAM=%s", stream_path))
            stream_path = "../rtl_verification/final_tests/09_spi_boot_e2e/build/mode0.bin";
        if (!$value$plusargs("TIMEOUT=%d", timeout_ns))
            timeout_ns = 500000;
        if ($value$plusargs("HALF_CLK=%f", half_clk_ns))
            $display("[GLS] Clock half-period overridden to %0.3f ns", half_clk_ns);

        u_spi.load(stream_path);
        u_spi.timed = 1'b0;
        u_spi.armed = 1'b1;
        $display("[GLS] Loaded SPI boot stream: %s (%0d bytes)", stream_path, u_spi.len);

        // Hold reset for 20 cycles so all scan flops initialize cleanly
        reset = 1'b1;
        repeat (20) @(posedge clk);
        @(negedge clk);
        reset = 1'b0;
        $display("[GLS] Reset released at %0t", $time);

        // Wait for SPI boot stream to start and finish transferring all bytes
        fork
            begin : wait_boot
                wait (u_spi.clocked >= u_spi.len && SPICS[0] === 1'b1);
                repeat (200) @(posedge clk);
                $display("[GLS] SPI boot stream completed (%0d/%0d bytes clocked in %0d CS windows)",
                         u_spi.clocked, u_spi.len, u_spi.windows);
            end
            begin : watchdog
                #(timeout_ns);
                $display("[GLS ERROR] Timeout after %0d ns (clocked=%0d/%0d, windows=%0d, SPICS[0]=%b)",
                         timeout_ns, u_spi.clocked, u_spi.len, u_spi.windows, SPICS[0]);
                $finish;
            end
        join_any
        disable fork;

        // Post-reset X-check on key chip outputs
        if (^SPICS === 1'bx || ^UARTSout === 1'bx || ^uart_tx === 1'bx) begin
            $display("[GLS ERROR] X detected on outputs: SPICS=%b UARTSout=%b uart_tx=%b",
                     SPICS, UARTSout, uart_tx);
            x_errors = x_errors + 1;
        end

        if (u_spi.clocked >= u_spi.len && x_errors == 0)
            $display("[GLS RESULT] PASSED");
        else
            $display("[GLS RESULT] FAILED (clocked=%0d/%0d, x_errors=%0d)",
                     u_spi.clocked, u_spi.len, x_errors);
        $finish;
    end

endmodule

