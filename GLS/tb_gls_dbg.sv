// =============================================================================
// tb_gls_dbg.sv - Gate-Level Debugger (UART ADP) Smoke Test for riscv_soc_chip
//
// Exercises dbg_sel=0 (UART ADP at 115200 baud) on the synthesized netlist:
//   1. Waits for the ']' prompt on uart_tx after reset.
//   2. Writes deadbeef to 0x8000_0000 and 12345678 to 0x8000_0004.
//   3. Sets the address again (W and R auto-increment it) and reads both words back.
//      Only the reply to each R command is checked, never the echo of W.
//
// Plusargs:
//   +HALF_CLK=<ns>   Clock half-period in ns (default: 1.25)
//   +BIT_NS=<ns>     Override the UART bit time (default: 868 clocks)
// =============================================================================
`timescale 1ns/1ps

module tb_gls_dbg;

    reg clk = 1'b0;
    real half_clk_ns = 1.25;            // 400 MHz
    always #(half_clk_ns) clk = ~clk;

    reg reset = 1'b1;

    reg         MExtInt     = 1'b0;
    wire [31:0] GPIO;
    reg         UARTSin     = 1'b1;
    wire        UARTSout;
    reg         SPIIn       = 1'b1;
    wire        SPIOut;
    wire [ 3:0] SPICS;
    wire        SPICLK;
    reg         dbg_sel     = 1'b0; // 0 = UART ADP
    reg         uart_rx     = 1'b1;
    wire        uart_tx;
    wire        ft1248_clk;
    wire        ft1248_ss_n;
    reg         ft1248_miso = 1'b0;
    wire [ 0:0] ft1248_miosio;

    reg         test_mode   = 1'b0;
    reg         scan_enable = 1'b0;
    reg         tck         = 1'b0;
    reg         tms         = 1'b1;
    reg         tdi         = 1'b0;
    reg         trst_n      = 1'b0;
    wire        tdo;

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

    // -------------------------------------------------------------------------
    // Debugger UART helpers (pins only, so they work on RTL and on the netlist).
    // Bit time = 868 clocks (CLK_FREQ 100 MHz / 115200), so it follows the clock.
    // -------------------------------------------------------------------------
    real   bit_ns;
    string rx_buf = "";

    task automatic send_byte(input [7:0] b);
        integer i;
        begin
            @(negedge clk);                 // bit edges on falling clk edges, away from the synchronizer sampling edge
            uart_rx = 1'b0;
            #(bit_ns);
            for (i = 0; i < 8; i = i + 1) begin
                uart_rx = b[i];
                #(bit_ns);
            end
            uart_rx = 1'b1;
            #(bit_ns);
        end
    endtask

    always begin : uart_monitor
        reg [7:0] ch;
        integer k;
        @(negedge uart_tx);
        if (!reset) begin
            #(bit_ns * 1.5);
            for (k = 0; k < 8; k = k + 1) begin
                ch[k] = uart_tx;
                #(bit_ns);
            end
            if (^ch === 1'bx) begin
                $display("[GLS ERROR] X in a byte received on uart_tx (%b) at %0t", ch, $time);
                rx_buf = {rx_buf, "?"};
            end else
                rx_buf = {rx_buf, string'(ch)};
        end
    end

    function automatic bit contains(input string hay, input string needle);
        integer i, j, hl, nl;
        bit m;
        begin
            contains = 1'b0;
            hl = hay.len();
            nl = needle.len();
            for (i = 0; i + nl <= hl; i = i + 1) begin   // no iteration if hay is shorter
                m = 1'b1;
                for (j = 0; j < nl; j = j + 1)
                    if (hay[i+j] != needle[j]) m = 1'b0;
                if (m) contains = 1'b1;
            end
        end
    endfunction

    // Wait until 'what' has been received, or 60 character times have passed
    task automatic wait_for(input string what);
        integer n;
        begin
            n = 0;
            while (!contains(rx_buf, what) && n < 600) begin
                #(bit_ns);
                n = n + 1;
            end
        end
    endtask

    // Clear the log, send one command, then wait for the prompt after its reply.
    // Clearing the log means an old reply can never satisfy a later check.
    task automatic command(input string s);
        integer i;
        begin
            rx_buf = "";
            for (i = 0; i < s.len(); i = i + 1)
                send_byte(s[i]);
            send_byte(8'h0A);
            wait_for("]");
            #(bit_ns * 2);
            $display("[GLS] > %s   reply: %s", s, rx_buf);
        end
    endtask

    integer fails = 0;

    task automatic expect_reply(input string what);
        begin
            if (!contains(rx_buf, what)) begin
                $display("[GLS ERROR] expected '%s', got '%s'", what, rx_buf);
                fails = fails + 1;
            end
        end
    endtask

    initial begin
        if ($value$plusargs("HALF_CLK=%f", half_clk_ns))
            $display("[GLS DBG] Clock half-period overridden to %0.3f ns", half_clk_ns);
        bit_ns = 868.0 * 2.0 * half_clk_ns;
        if ($value$plusargs("BIT_NS=%f", bit_ns))
            $display("[GLS DBG] UART bit time overridden to %0.2f ns", bit_ns);

        reset = 1'b1;
        repeat (20) @(posedge clk);
        @(negedge clk);
        reset = 1'b0;

        wait_for("]");                  // banner and first prompt
        expect_reply("]");

        command("A 80000000");
        command("W deadbeef");          // address moves on to 0x80000004
        command("W 12345678");

        command("A 80000000");          // back to the first word before reading
        command("R");
        expect_reply("R 0xdeadbeef");
        command("R");
        expect_reply("R 0x12345678");

        if (fails == 0)
            $display("[GLS RESULT] PASSED");
        else
            $display("[GLS RESULT] FAILED (%0d failures)", fails);
        $finish;
    end

endmodule

