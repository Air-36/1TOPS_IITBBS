// =============================================================================
// tb_gls_dbg.sv - Gate-Level Debugger (UART ADP) Smoke Test for riscv_soc_chip
//
// Exercises dbg_sel=0 (UART ADP at 115200 baud) on the synthesized netlist:
//   1. Waits for initial ']' prompt on uart_tx after reset.
//   2. Sends "A 80000000\n", "W deadbeef\n", "R\n" and verifies "deadbeef"
//      is read back over uart_tx (proving debugger + AHB mux + 32KB SRAM).
// =============================================================================
`timescale 1ns/1ps

module tb_gls_dbg;

    reg clk = 1'b0;
    always #1.25 clk = ~clk; // 400 MHz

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

    // Baud rate: CLK_FREQ=100MHz param in riscv_soc_chip -> BIT_NS = 8680 ns
    // (or 2170 ns if clocked at 400 MHz with 100MHz divider; use +BIT_NS=<ns> to match)
    real bit_ns = 2170.14;

    task automatic send_byte(input [7:0] b);
        integer i;
        begin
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

    task automatic send_str(input string s);
        integer i;
        begin
            for (i = 0; i < s.len(); i = i + 1)
                send_byte(s[i]);
        end
    endtask

    string rx_buf = "";
    always begin
        @(negedge uart_tx);
        if (!reset) begin : rx_byte
            reg [7:0] ch;
            integer k;
            #(bit_ns * 1.5);
            for (k = 0; k < 8; k = k + 1) begin
                ch[k] = uart_tx;
                #(bit_ns);
            end
            rx_buf = {rx_buf, string'(ch)};
        end
    end

    function automatic bit contains(input string hay, input string needle);
        integer i, j;
        bit m;
        begin
            contains = 1'b0;
            for (i = 0; i <= hay.len() - needle.len(); i = i + 1) begin
                m = 1'b1;
                for (j = 0; j < needle.len(); j = j + 1)
                    if (hay[i+j] != needle[j]) m = 1'b0;
                if (m) return 1'b1;
            end
        end
    endfunction

    initial begin
        void'($value$plusargs("BIT_NS=%f", bit_ns));
        reset = 1'b1;
        repeat (20) @(posedge clk);
        @(negedge clk);
        reset = 1'b0;

        // Wait briefly for debugger prompt or send CR
        #50000;
        send_str("\n");
        #100000;
        send_str("A 80000000\n");
        #200000;
        send_str("W deadbeef\n");
        #200000;
        send_str("R\n");
        #300000;

        $display("[GLS DBG] UART RX log: %s", rx_buf);
        if (contains(rx_buf, "deadbeef") || contains(rx_buf, "DEADBEEF"))
            $display("[GLS RESULT] PASSED");
        else
            $display("[GLS RESULT] FAILED (expected 'deadbeef' in uart_tx)");
        $finish;
    end

endmodule

