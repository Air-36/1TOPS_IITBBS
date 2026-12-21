// =============================================================================
// tb_gls_soc.sv - Must-run functional GLS tests for riscv_soc_chip (pins only)
//
// Pin-level version of the most important tests of rtl_verification/final_tests.
// Nothing inside the chip is referenced, so it runs on RTL and on soc_synth.v.
// Programs and data are loaded through the debugger UART.
//
//   +TEST=mem     64 KB SRAM: every address bit of both macros, data lines, byte lanes
//   +TEST=dbg     halt, GPR/CSR readback, step, illegal / ebreak traps, MExtInt pin,
//                 unmapped access, FT1248 link          (from 08_debugger_verification)
//   +TEST=periph  GPIO + PLIC, UART, CLINT programs     (from 05_peripherals)
//   +TEST=accel   load the trained model, classify images (from rconvcotm/testbench)
//   +TEST=all     all of the above (default)
//
// Other plusargs:
//   +HALF_CLK=<ns>   clock half-period (default 1.25 = 400 MHz)
//   +FW=<dir>        folder with progD.bin gpio.bin uart.bin clint.bin accel.bin (default fw)
//   +MODEL=<dir>     folder with the accelerator .hex files (default ../rconvcotm/testbench)
//   +DIV=<n>         debugger UART clocks per bit after the first command (default 8 = fastest that works)
//   +IMAGES=<n>      images to classify, 1..15 (default 2)
//   +CLAUSES=8       quick run: load only the first 8 of 140 clauses. On RTL, images 0..2
//                    still give the label with 8 clauses, so IMAGES is limited to 3.
// =============================================================================
`timescale 1ns/1ps

module tb_gls_soc;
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

    // ================================================================== mem
    function automatic [31:0] pat(input [31:0] a); pat = {~a[15:0], a[15:0]} ^ 32'h5A00_00A5; endfunction
    task automatic mem_one(input [31:0] base, input string nm);
        integer b;
        reg [31:0] a, d;
        reg [7:0]  by;
        begin
            // word 0, one word per address bit, and the last word
            for (b = 1; b <= 15; b = b + 1) begin
                a = base + ((b == 1) ? 32'h0 : (32'h1 << b) & 32'h7FFF); if (b == 15) a = base + 32'h7FFC;
                wr(a, pat(a));
            end
            wr(base + 32'h4000, pat(base + 32'h4000));
            for (b = 1; b <= 15; b = b + 1) begin
                a = base + ((b == 1) ? 32'h0 : (32'h1 << b) & 32'h7FFF); if (b == 15) a = base + 32'h7FFC;
                rd(a, d); chk(d === pat(a), $sformatf("%s word %08h", nm, a), d, pat(a));
            end
            wr(base, 32'hFFFF_FFFF); rd_chk(base, 32'hFFFF_FFFF, {nm, " all ones"});
            wr(base, 32'h0000_0000); rd_chk(base, 32'h0000_0000, {nm, " all zeros"});
            for (b = 0; b < 4; b = b + 1) begin         // byte lanes (2 digits = byte access)
                by = 8'h11 * (b + 1);
                adp($sformatf("A %08h", base + b)); adp($sformatf("W %02h", by));
            end
            rd_chk(base, 32'h4433_2211, {nm, " byte lanes"});
        end
    endtask
    task automatic t_mem;
        begin
            $display("[GLS] === mem: 64 KB SRAM ===");
            core_hold;
            mem_one(IRAM, "IRAM"); mem_one(DRAM, "DRAM");
        end
    endtask

    // ================================================================== dbg
    task automatic scenario(input integer sel, input [31:0] ctrl);
        integer i;
        begin
            core_hold;
            wr(DRAM + 32'h2C, 0); wr(DRAM + 32'h44, 0); wr(DRAM + 8, 0); wr(DRAM, 0);
            wr(DRAM + 32'h40, sel);
            wr(DBG + 32'hD0, ctrl);
            core_run;
            repeat (2000) @(posedge clk);
        end
    endtask
    task automatic t_dbg;
        reg [31:0] a, b;
        reg [7:0]  s;
        integer    i;
        begin
            $display("[GLS] === dbg: debugger, core, traps, interrupt, FT1248 ===");
            rd_chk(SYSC + 32'h18, 32'h1709_50C1, "SYS_ID");
            load_fw("progD.bin");

            scenario(0, 0);
            rd(DRAM, a); rd(DRAM, b); chk(b > a && a > 0, "core runs (live counter grows)", b, a);
            rd_chk(DRAM + 8, 0, "program self-check clean");
            adp("C 00000202"); status(s); chk(s[0] === 1'b1, "halted", s, 1);
            rd_chk(DBG + 4*10, 32'h1111_1111, "x10 readback");
            rd_chk(DBG + 4*17, 32'h8888_8888, "x17 readback");
            rd_chk(DBG + 4*27, 32'h8765_4321, "x27 readback");
            rd_chk(DBG + 32'hBC, 32'h5A5A_1234, "mscratch readback");
            for (i = 0; i < 4; i = i + 1) begin
                rd(DBG + 32'hC8, a);
                adp("C 00000204"); adp("C 00000104");
                rd(DBG + 32'hC8, b);
                chk(b === a + 1, "single step retires one instruction", b, a + 1);
            end

            scenario(1, 32'h1); status(s);
            chk(s[0] === 1'b1 && s[3] === 1'b1, "illegal instruction halts the core", s, 8'h19);
            rd_chk(DBG + 32'hD4, 32'h2, "trap cause = illegal instruction");
            wr(DBG + 32'hD0, 32'h5); repeat (2000) @(posedge clk);      // clear latch, resume
            rd_chk(DRAM + 32'h44, 32'h600D, "trap handler returned, program finished");
            scenario(2, 32'h1); rd_chk(DBG + 32'hD4, 32'h3, "trap cause = ebreak");

            scenario(6, 32'h0);
            @(negedge clk) MExtInt = 1'b1; repeat (200) @(posedge clk);
            @(negedge clk) MExtInt = 1'b0; repeat (2000) @(posedge clk);
            rd_chk(DRAM + 32'h20, 32'h8000_000B, "MExtInt pin: mcause");
            rd(DRAM, a); rd(DRAM, b); chk(b > a, "program continues after the interrupt", b, a);

            rd(32'h5000_0000, a); chk(bang && a === 32'hDEAD_C0DE, "unmapped address gives bus error", a, 32'hDEAD_C0DE);

            wr(DRAM + 32'h100, 32'hCAFE_F00D);
            @(negedge clk) dbg_sel = 1'b1; repeat (100) @(posedge clk);
            rd_chk(DRAM + 32'h100, 32'hCAFE_F00D, "FT1248 read");
            wr(DRAM + 32'h104, 32'h1357_9BDF);
            rd_chk(DRAM + 32'h104, 32'h1357_9BDF, "FT1248 write and read back");
            @(negedge clk) dbg_sel = 1'b0; repeat (100) @(posedge clk);
            rd_chk(DRAM + 32'h104, 32'h1357_9BDF, "back on UART");
        end
    endtask

    // ================================================================== periph
    task automatic run_periph(input [8*16-1:0] f, input string nm, input integer cycles);
        reg [31:0] d;
        integer    n;
        begin
            load_fw(f);
            wr(SYSC, 32'h2); wr(SYSC, 32'h0);           // peripheral reset pulse
            core_run;
            d = 0; n = 0;
            while (d === 32'h0 && n < 40) begin         // tohost: 1 = pass
                repeat (cycles) @(posedge clk);
                rd(32'h8000_1000, d); n = n + 1;
            end
            chk(d === 32'h1, {nm, " self-checking program (tohost)"}, d, 32'h1);
        end
    endtask
    task automatic t_periph;
        begin
            $display("[GLS] === periph: GPIO + PLIC, UART, CLINT ===");
            run_periph("gpio.bin",  "GPIO/PLIC", 5000);
            run_periph("uart.bin",  "UART",      20000);
            run_periph("clint.bin", "CLINT",     5000);
        end
    endtask

    // ================================================================== accel
    reg [31:0] m_par [0:0], m_cl [0:1119], m_we [0:559], m_im [0:2799];
    reg [3:0]  m_lab [0:9999];
    integer    n_images = 2, n_cl = 140;
    integer    wp;                          // bytes placed in mem_b
    task automatic put32(input [31:0] w);
        begin {mem_b[wp+3], mem_b[wp+2], mem_b[wp+1], mem_b[wp]} = w; wp = wp + 4; end
    endtask
    task automatic hexfile(input [8*16-1:0] f); $sformat(fname, "%0s/%0s", model_dir, f); endtask
    // The model and images go to DRAM; the CPU program fw/accel.S copies them to the
    // accelerator with word writes (debugger uploads are byte writes, which it cannot use).
    task automatic t_accel;
        integer    i, n;
        reg [31:0] d;
        begin
            $display("[GLS] === accel: rconvcotm model load and inference ===");
            hexfile("params.hex");  $readmemh(fname, m_par);
            hexfile("clauses.hex"); $readmemh(fname, m_cl);
            hexfile("weights.hex"); $readmemh(fname, m_we);
            hexfile("images.hex");  $readmemh(fname, m_im);
            hexfile("labels.hex");  $readmemh(fname, m_lab);
            load_fw("accel.bin");                       // leaves the core in reset
            m_par[0][15:6] = n_cl;                      // clause limit (140 in params.hex)
            wp = 0;
            put32(m_par[0]);
            for (i = 0; i < 8 * n_cl;      i = i + 1) put32(m_cl[i]);
            for (i = 0; i < 4 * n_cl;      i = i + 1) put32(m_we[i]);
            for (i = 0; i < 28 * n_images; i = i + 1) put32(m_im[i]);
            upload(DRAM + 32'h100, 0, wp);
            $display("[GLS] model and images in DRAM (%0d bytes) at %0t", wp, $time);
            wr(DRAM, 1 + 12 * n_cl); wr(DRAM + 4, n_images); wr(DRAM + 32'h20, 0);
            core_run;
            d = 0; n = 0;
            while (d !== 32'h600D && n < 100) begin
                repeat (5000) @(posedge clk);
                rd(DRAM + 32'h20, d); n = n + 1;
            end
            chk(d === 32'h600D, "CPU finished the inference program", d, 32'h600D);
            rd_chk(DRAM + 32'h28, 32'h5243_6F6E, "accelerator ID");
            rd_chk(DRAM + 32'h24, 32'h0000_001C, "model loaded, no error (STATUS)");
            for (i = 0; i < n_images; i = i + 1) begin
                rd(DRAM + 32'h40 + 4*i, d);
                chk(d[9:8] === 2'b01 && d[7:0] === {4'h0, m_lab[i]}, $sformatf("image %0d class", i), d[7:0], m_lab[i]);
            end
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

    reg [8*16-1:0] test;
    initial begin
        if (!$value$plusargs("TEST=%s", test))       test      = "all";
        if (!$value$plusargs("FW=%s", fw_dir))       fw_dir    = "fw";
        if (!$value$plusargs("MODEL=%s", model_dir)) model_dir = "../rconvcotm/testbench";
        void'($value$plusargs("IMAGES=%d", n_images));
        void'($value$plusargs("CLAUSES=%d", n_cl));
        if (n_cl != 140) begin
            n_cl = 8;
            if (n_images > 3) n_images = 3;
            $display("[GLS] quick accelerator model: 8 of 140 clauses");
        end
        if (n_images > 15) n_images = 15;
        void'($value$plusargs("DIV=%d", fast_div));
        void'($value$plusargs("HALF_CLK=%f", half_clk_ns));
        bit_ns = 2.0 * half_clk_ns * div;
        if (test != "all" && test != "mem" && test != "dbg" && test != "periph" && test != "accel") begin
            $display("[GLS FAIL] unknown +TEST=%0s", test); fails = 1; finish_run;
        end

        repeat (20) @(posedge clk);
        @(negedge clk) reset = 1'b0;
        wait_prompt(0, "reset");
        adp($sformatf("B %04h", fast_div[15:0]));   // speed the debugger UART up
        div = fast_div; bit_ns = 2.0 * half_clk_ns * div;
        repeat (200) @(posedge clk);

        if (test == "all" || test == "mem")    t_mem;
        if (test == "all" || test == "dbg")    t_dbg;
        if (test == "all" || test == "periph") t_periph;
        if (test == "all" || test == "accel")  t_accel;
        finish_run;
    end

endmodule
