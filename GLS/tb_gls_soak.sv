// =============================================================================
// tb_gls_soak.sv - Full-SoC soak test for GLS of riscv_soc_chip (pins only)
//
// Loads fw/soak.bin and the accelerator model, then lets the CPU run everything at
// the same time for +ITER iterations: accelerator inference (interrupt driven through
// the PLIC), CLINT timer interrupts, CPU work on SRAM (LFSR, byte/halfword, matrix
// multiply, recursion), UART loopback and GPIO loopback through the pads.
// While it runs, the testbench uses the debugger on the same bus: it polls progress,
// halts the CPU in the middle of the run, checks that it stays halted, and resumes it.
//
// Plusargs:
//   +ITER=<n>        iterations (default 30)
//   +IMAGES=<n>      images used in turn, 1..3 (default 3)
//   +CLAUSES=8       quick run with 8 of 140 clauses (default: all 140)
//   +HALF_CLK=<ns>   clock half-period (default 1.25 = 400 MHz)
//   +FW=<dir>        folder with soak.bin (default fw)
//   +MODEL=<dir>     folder with the accelerator .hex files (default model)
//   +DIV=<n>         debugger UART clocks per bit after the first command (default 8)
//   +CHECKSUM=<hex>  expected CPU checksum (default: the value from the RTL run)
// =============================================================================
`timescale 1ns/1ps

module tb_gls_soak;
    localparam [31:0] DRAM = 32'h80010000, IRAM = 32'h80000000, DBG = 32'h0B000000, SYSC = 32'h10080000, ACC = 32'h30000000;

    real half_clk_ns = 1.25;
    reg  clk = 1'b0;
    always #(half_clk_ns) clk = ~clk;

    reg         reset       = 1'b1;
    reg         MExtInt     = 1'b0;
    wire [31:0] GPIO;
    wire        UARTSout;
    wire        UARTSin     = UARTSout;     // external loopback for the UART program
    wire        SPIOut, SPICLK;
    wire [ 3:0] SPICS;
    reg         dbg_sel     = 1'b0;
    reg         uart_rx     = 1'b1;
    wire        uart_tx;
    wire        ft_clk, ft_ssn, ft_miso;
    wire [ 0:0] ft_miosio;
    wire        tdo;

    genvar g;
    generate
        for (g = 0; g < 32; g = g + 1) begin : gen_gpio_pull
            pulldown(GPIO[g]);
        end
    endgenerate

    riscv_soc_chip u_dut (
        .clk(clk), .reset(reset), .MExtInt(MExtInt), .GPIO(GPIO),
        .UARTSin(UARTSin), .UARTSout(UARTSout),
        .SPIIn(1'b1), .SPIOut(SPIOut), .SPICS(SPICS), .SPICLK(SPICLK),
        .dbg_sel(dbg_sel), .uart_rx(uart_rx), .uart_tx(uart_tx),
        .ft1248_clk(ft_clk), .ft1248_ss_n(ft_ssn), .ft1248_miso(ft_miso),
        .ft1248_miosio(ft_miosio),
        .test_mode(1'b0), .scan_enable(1'b0),
        .tck(1'b0), .tms(1'b1), .tdi(1'b0), .trst_n(1'b0), .tdo(tdo)
    );

    // FT1248 host model (same one as the RTL suites)
    wire       ftm_o, ftm_z, ft_tx_valid, ft_rx_ready;
    wire [7:0] ft_tx_data;
    reg  [7:0] ft_rx_data  = 8'h0;
    reg        ft_rx_valid = 1'b0;
    assign ft_miosio[0] = ftm_z ? 1'bz : ftm_o;
    pulldown(ft_miosio[0]);
    f232h_ft1248_stream u_ft (
        .ft_clk_i(ft_clk), .ft_ssn_i(ft_ssn), .ft_miso_o(ft_miso),
        .ft_miosio_i(ft_miosio[0]), .ft_miosio_o(ftm_o), .ft_miosio_z(ftm_z),
        .aclk(clk), .aresetn(!reset),
        .txd_tvalid_o(ft_tx_valid), .txd_tdata8_o(ft_tx_data), .txd_tready_i(1'b1),
        .rxd_tready_o(ft_rx_ready), .rxd_tdata8_i(ft_rx_data), .rxd_tvalid_i(ft_rx_valid));

    // ------------------------------------------------------------------ checks
    integer passes = 0, fails = 0, xbytes = 0;
    task automatic chk(input bit ok, input string name, input [31:0] got, input [31:0] exp);
        begin
            if (ok) passes = passes + 1; else fails = fails + 1;
            $display("[GLS %s] %s  got=%08h expected=%08h  t=%0t", ok ? "PASS" : "FAIL", name, got, exp, $time);
        end
    endtask

    // ------------------------------------------------------------------ host link
    integer   div = 868;                    // clocks per UART bit (reset value)
    integer   fast_div = 8;
    real      bit_ns;
    integer   prompts = 0;                  // ']' seen
    reg [31:0] vals [0:63];                 // hex values of the current reply
    integer   nvals = 0;
    bit       in_hex = 1'b0, zero_seen = 1'b0, bang = 1'b0;

    // Reply parser: collects every 0x<hex> value, counts prompts, remembers '!'
    task automatic rx_char(input [7:0] c);
        integer d;
        begin
            if (^c === 1'bx) begin
                xbytes = xbytes + 1;
                $display("[GLS ERROR] X in a byte received from the debugger: %b at %0t", c, $time);
            end
            d = (c >= "0" && c <= "9") ? c - "0" :
                (c >= "a" && c <= "f") ? c - "a" + 10 : -1;
            if (in_hex && d >= 0) vals[nvals-1] = {vals[nvals-1][27:0], d[3:0]};
            else begin
                in_hex = 1'b0;
                if (c == "x" && zero_seen && nvals < 64) begin
                    in_hex = 1'b1; vals[nvals] = 32'h0; nvals = nvals + 1;
                end
                if (c == "!") bang = 1'b1;
                if (c == "]") prompts = prompts + 1;
            end
            zero_seen = (c == "0") && !in_hex;
        end
    endtask

    always begin : uart_monitor
        reg [7:0] ch;
        integer k;
        @(negedge uart_tx);
        if (!reset) begin
            #(bit_ns * 1.5);
            for (k = 0; k < 8; k = k + 1) begin ch[k] = uart_tx; #(bit_ns); end
            rx_char(ch);
        end
    end
    always @(posedge clk) if (!reset && ft_tx_valid) rx_char(ft_tx_data);

    task automatic send_byte(input [7:0] b);
        integer i;
        begin
            if (dbg_sel) begin
                @(negedge clk); ft_rx_data = b; ft_rx_valid = 1'b1;
                i = 0;
                @(posedge clk);
                while (!ft_rx_ready && i < 200000) begin @(posedge clk); i = i + 1; end
                @(negedge clk); ft_rx_valid = 1'b0;
                repeat (4) @(posedge clk);
            end else begin
                @(negedge clk);             // start the frame mid-cycle: every bit edge then falls on a falling clk edge,
                                            // away from the rising edge the input synchronizer samples on
                uart_rx = 1'b0; #(bit_ns);
                for (i = 0; i < 8; i = i + 1) begin uart_rx = b[i]; #(bit_ns); end
                uart_rx = 1'b1; #(bit_ns * 2);
            end
        end
    endtask

    task automatic wait_prompt(input integer p, input string what);
        integer n;
        begin
            n = 0;
            while (prompts == p && n < 400000) begin repeat (4) @(posedge clk); n = n + 1; end
            if (prompts == p) begin
                fails = fails + 1;
                $display("[GLS FAIL] no debugger prompt after '%s' at %0t", what, $time);
                finish_run;             // the link is dead: later checks mean nothing
            end
            repeat (4 * div) @(posedge clk);
        end
    endtask

    task automatic start_reply; begin nvals = 0; bang = 1'b0; in_hex = 1'b0; zero_seen = 1'b0; end endtask

    task automatic adp(input string s);
        integer i, p;
        begin
            start_reply; p = prompts;
            for (i = 0; i < s.len(); i = i + 1) send_byte(s[i]);
            send_byte(8'h0A);
            wait_prompt(p, s);
        end
    endtask

    task automatic wr(input [31:0] a, input [31:0] d);
        begin adp($sformatf("A %08h", a)); adp($sformatf("W %08h", d)); end
    endtask
    task automatic rd(input [31:0] a, output [31:0] d);
        begin
            adp($sformatf("A %08h", a)); adp("R");
            d = (nvals > 0) ? vals[0] : 32'hxxxx_xxxx;
        end
    endtask
    task automatic rd_chk(input [31:0] a, input [31:0] exp, input string name);
        reg [31:0] d;
        begin rd(a, d); chk(d === exp, name, d, exp); end
    endtask

    // Binary upload of mem_b[ofs .. ofs+n-1]
    reg [7:0] mem_b [0:32767];
    task automatic upload(input [31:0] a, input integer ofs, input integer n);
        integer i, p;
        string  s;
        begin
            adp($sformatf("A %08h", a));
            start_reply; p = prompts;
            s = $sformatf("U %08h", n);
            for (i = 0; i < s.len(); i = i + 1) send_byte(s[i]);
            send_byte(8'h0A);
            #(bit_ns * 20);
            for (i = 0; i < n; i = i + 1) send_byte(mem_b[ofs+i]);
            wait_prompt(p, s);
        end
    endtask

    reg [8*200-1:0] fw_dir, model_dir;
    reg [8*256-1:0] fname;
    integer         fw_len;
    task automatic load_fw(input [8*16-1:0] f);     // read <fw_dir>/<f>, upload to IRAM
        integer fd, c, i, k, up;
        bit     used;
        begin
            $sformat(fname, "%0s/%0s", fw_dir, f);
            fd = $fopen(fname, "rb");
            if (fd == 0) begin
                fails = fails + 1;
                $display("[GLS FAIL] cannot open %0s (set +FW=<dir>)", fname);
                finish_run;
            end
            fw_len = 0;
            c = $fgetc(fd);
            while (c != -1 && fw_len < 32768) begin
                mem_b[fw_len] = c[7:0]; fw_len = fw_len + 1; c = $fgetc(fd);
            end
            $fclose(fd);
            core_hold;
            // Clear IRAM with the debugger fill command, then upload only non-zero blocks
            adp("V 00000000"); adp($sformatf("A %08h", IRAM)); adp("F 00002000");
            up = 0;
            for (i = 0; i < fw_len; i = i + 128) begin
                used = 1'b0;
                for (k = i; k < i + 128; k = k + 1) begin
                    if (k >= fw_len) mem_b[k] = 8'h00;
                    if (mem_b[k] != 8'h00) used = 1'b1;
                end
                if (used) begin upload(IRAM + i, i, 128); up = up + 128; end
            end
            $display("[GLS] loaded %0s (%0d of %0d bytes sent) at %0t", fname, up, fw_len, $time);
        end
    endtask


    task automatic core_hold; adp("C 00000203"); endtask                        // halt + reset
    task automatic core_run;  begin adp("C 00000101"); adp("C 00000102"); end endtask
    task automatic status(output [7:0] s);
        begin adp("C"); s = (nvals > 0) ? vals[0][31:24] : 8'hxx; end
    endtask

    reg [31:0] m_par [0:0], m_cl [0:1119], m_we [0:559], m_im [0:2799];
    reg [3:0]  m_lab [0:9999];
    integer    n_images = 2, n_cl = 140;
    integer    wp;                          // bytes placed in mem_b
    task automatic put32(input [31:0] w);
        begin {mem_b[wp+3], mem_b[wp+2], mem_b[wp+1], mem_b[wp]} = w; wp = wp + 4; end
    endtask
    task automatic hexfile(input [8*16-1:0] f); $sformat(fname, "%0s/%0s", model_dir, f); endtask

    // ================================================================== soak
    integer    n_iter = 30;
    reg [31:0] res [0:15];
    reg [31:0] golden = 32'hECE3D971;   // CPU checksum from the RTL run (fixed seed, same for any ITER)
    task automatic t_soak;
        integer    i, n, polls, halt_done;
        reg [31:0] d, p0, p1, t;
        begin
            $display("[GLS] === soak: full SoC running everything at once, %0d iterations ===", n_iter);
            hexfile("params.hex");  $readmemh(fname, m_par);
            hexfile("clauses.hex"); $readmemh(fname, m_cl);
            hexfile("weights.hex"); $readmemh(fname, m_we);
            hexfile("images.hex");  $readmemh(fname, m_im);
            hexfile("labels.hex");  $readmemh(fname, m_lab);
            rd_chk(SYSC + 32'h18, 32'h1709_50C1, "SYS_ID");
            load_fw("soak.bin");                        // leaves the core in reset
            m_par[0][15:6] = n_cl;
            wp = 0;
            put32(m_par[0]);
            for (i = 0; i < 8 * n_cl;      i = i + 1) put32(m_cl[i]);
            for (i = 0; i < 4 * n_cl;      i = i + 1) put32(m_we[i]);
            for (i = 0; i < 28 * n_images; i = i + 1) put32(m_im[i]);
            upload(DRAM + 32'h100, 0, wp);
            $display("[GLS] model and %0d images in DRAM (%0d bytes) at %0t", n_images, wp, $time);
            wr(DRAM, 1 + 12 * n_cl); wr(DRAM + 4, n_images); wr(DRAM + 8, n_iter); wr(DRAM + 32'h20, 0);
            for (i = 0; i < n_images; i = i + 1) wr(DRAM + 32'h60 + 4*i, m_lab[i]);
            wr(SYSC, 32'h2); wr(SYSC, 32'h0);           // peripheral reset pulse
            core_run;
            $display("[GLS] CPU started at %0t", $time);

            // poll progress through the debugger while the CPU runs; halt and resume once
            d = 0; polls = 0; halt_done = 0;
            while (d !== 32'h600D && d !== 32'hBAD0 && polls < 400 + 40 * n_iter) begin
                repeat (20000) @(posedge clk);
                rd(DRAM + 32'h28, p0);
                if (polls % 5 == 0) $display("[GLS] progress: %0d of %0d iterations at %0t", p0, n_iter, $time);
                if (!halt_done && p0 >= n_iter / 3 && p0 < n_iter) begin
                    adp("C 00000202");                  // halt in the middle of the run
                    rd(DRAM + 32'h28, p0);
                    repeat (30000) @(posedge clk);
                    rd(DRAM + 32'h28, p1);
                    chk(p1 === p0, "CPU stays halted while the debugger reads the bus", p1, p0);
                    adp("C 00000102");                  // resume
                    halt_done = 1;
                end
                rd(DRAM + 32'h20, d);
                polls = polls + 1;
            end
            chk(d === 32'h600D, "soak program finished with no error", d, 32'h600D);
            chk(halt_done == 1, "debugger halt and resume during the run", halt_done, 1);
            for (i = 0; i < 11; i = i + 1) begin rd(DRAM + 32'h24 + 4*i, t); res[i] = t; end
            $display("[GLS] errors=%0d iterations=%0d timer_irqs=%0d accel_results=%0d uart_ok=%0d checksum=%08h gpio_ok=%0d first_error=%0h",
                     res[0], res[1], res[2], res[3], res[4], res[5], res[6], res[7]);
            chk(res[0] === 0,              "no error inside the program",               res[0], 0);
            chk(res[1] === n_iter,         "all iterations done",                       res[1], n_iter);
            chk(res[2] >= n_iter,          "timer interrupts kept firing",              res[2], n_iter);
            chk(res[3] === n_iter,         "one accelerator interrupt per inference",   res[3], n_iter);
            chk(res[4] === 2 * n_iter,     "UART loopback bytes",                       res[4], 2 * n_iter);
            chk(res[6] === 2 * n_iter,     "GPIO loopback checks",                      res[6], 2 * n_iter);
            chk(res[9] === 32'h1C,         "accelerator model loaded, no error",        res[9], 32'h1C);
            if (golden !== 32'h0)
                chk(res[5] === golden,     "CPU checksum equals the RTL value",         res[5], golden);
        end
    endtask

    // ================================================================== main
    task automatic finish_run;
        begin
            if (xbytes != 0) fails = fails + 1;
            $display("[GLS] %0d checks passed, %0d failed, %0d bytes with X, t=%0t", passes, fails, xbytes, $time);
            if (fails == 0 && passes > 0) $display("[GLS RESULT] PASSED");
            else                          $display("[GLS RESULT] FAILED");
            $finish;
            #1;
        end
    endtask

    initial begin
        n_images = 3;
        if (!$value$plusargs("FW=%s", fw_dir))       fw_dir    = "fw";
        if (!$value$plusargs("MODEL=%s", model_dir)) model_dir = "model";
        void'($value$plusargs("ITER=%d", n_iter));
        void'($value$plusargs("IMAGES=%d", n_images));
        void'($value$plusargs("CLAUSES=%d", n_cl));
        void'($value$plusargs("CHECKSUM=%h", golden));
        if (n_cl != 140) begin n_cl = 8; $display("[GLS] quick accelerator model: 8 of 140 clauses"); end
        if (n_images < 1) n_images = 1;
        if (n_images > 3) n_images = 3;
        void'($value$plusargs("DIV=%d", fast_div));
        void'($value$plusargs("HALF_CLK=%f", half_clk_ns));
        bit_ns = 2.0 * half_clk_ns * div;

        repeat (20) @(posedge clk);
        @(negedge clk) reset = 1'b0;
        wait_prompt(0, "reset");
        adp($sformatf("B %04h", fast_div[15:0]));
        div = fast_div; bit_ns = 2.0 * half_clk_ns * div;
        repeat (200) @(posedge clk);
        t_soak;
        finish_run;
    end

endmodule
