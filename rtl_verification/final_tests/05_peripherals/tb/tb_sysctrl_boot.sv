// =============================================================================
// Testbench: tb_sysctrl_boot
// Project: 1TOPS RISC-V System-on-Chip
// Purpose: Verification of:
//          1. Power-on: SYSCTRL releases the system reset synchronously (2 + 16 cycles after
//             the pad), the core starts in the boot ROM, the ROM's SPI stream loader runs, and
//             with no boot partner answering (MISO idle high) it reports error 0xE1 (bad magic)
//             at 0x8001_7FFC
//          2. SYSCTRL as the SoC reset controller (R12): ID, RESET_CTRL reset value (POR flag),
//             RESET_VEC default and its effect on the core, the soft core reset pulse, the
//             peripheral reset, and the ROM-to-RAM remap
//          3. SPI boot: the ROM loader pulls a "BOOT" stream from an SPI mode-3 partner,
//             copies the program into IMEM (0x8000_0000), jumps to it, and the program writes
//             42 to DRAM 0x8001_4000
//
// The boot ROM is the unified SPI stream loader (software/bootrom_int/bootrom_int.S +
// software/common/loader.S). The SoC has no boot-mode pin (R12). Stream format: "BOOT" magic,
// then {addr, size, data} chunks, then {entry, size = 0}; all words little-endian.
// The SPI partner is the suite 09 model (09_spi_boot_e2e/tb/spi_partner_model.sv).
// =============================================================================

`timescale 1ns / 1ps

module tb_sysctrl_boot;

    localparam [31:0] MAGIC_BOOT = 32'h544F_4F42;   // "BOOT", little-endian
    localparam [31:0] IRAM_BASE  = 32'h8000_0000;
    localparam [31:0] ERR_ADDR   = 32'h8001_7FFC;   // loader error code (top word of DRAM)
    localparam [31:0] ERR_CLEAR  = 32'hC1EA_C1EA;   // backdoor value: "no error written"
    localparam [31:0] POISON     = 32'hDEAD_10CC;   // illegal instruction: IMEM must be reloaded
    localparam integer PROG_WORDS = 8;
    localparam [31:0] RESULT_ADDR = 32'h8001_4000;  // the loaded program writes 42 here

    // -------------------------------------------------------------------------
    // Clock & Reset Generation
    // -------------------------------------------------------------------------
    logic clk;
    logic reset;

    // 100 MHz clock (SPI SCLK = 500 kHz with the loader's SCKDIV = 99)
    always begin
        clk = 1'b0; #5;
        clk = 1'b1; #5;
    end

    // -------------------------------------------------------------------------
    // Program loaded over SPI into IMEM (0x8000_0000):
    //   0x00: addi a0, zero, 42    (0x02a00513)
    //   0x04: lui  t0, 0x80014     (0x800142b7 - DRAM 0x8001_4000)
    //   0x08: sw   a0, 0(t0)       (0x00a2a023 - Write 42 to RESULT_ADDR)
    //   0x0C: lui  t1, 0x80001     (0x80001337)
    //   0x10: li   t2, 1           (0x00100393)
    //   0x14: sw   t2, 0(t1)       (0x00732023)
    //   0x18: wfi                  (0x10500073)
    //   0x1C: j    .               (0x0000006f)
    // -------------------------------------------------------------------------
    logic [31:0] prog [0:PROG_WORDS-1];
    initial begin
        prog[0] = 32'h02a0_0513; prog[1] = 32'h8001_42b7; prog[2] = 32'h00a2_a023; prog[3] = 32'h8000_1337;
        prog[4] = 32'h0010_0393; prog[5] = 32'h0073_2023; prog[6] = 32'h1050_0073; prog[7] = 32'h0000_006f;
    end

    // -------------------------------------------------------------------------
    // SoC Top Level Instance and SPI boot partner
    // -------------------------------------------------------------------------
    wire [31:0] PCW, ResultW;
    wire [31:0] GPIOOUT, GPIOEN;
    wire        UARTSout;
    wire [ 3:0] SPICS;
    wire        SPIOut;
    wire        SPICLK;
    wire        SPIIn;

    riscv_soc_ahb #(
        .RESET_PC(32'h0000_1000),      // Default Boot ROM reset vector
        .MEM_SIZE_BYTES(65536),
        .CLK_FREQ(100_000_000),
        .BAUD_RATE(115200)
    ) dut (
        .clk              (clk),
        .reset            (reset),
        .MExtInt          (1'b0),
        .TrapM            (),
        .mretM            (),
        .PCW              (PCW),
        .ResultW          (ResultW),
        .GPIOIN           (32'h0),
        .GPIOOUT          (GPIOOUT),
        .GPIOEN           (GPIOEN),
        .UARTSin          (1'b1),
        .UARTSout         (UARTSout),
        .SPIIn            (SPIIn),
        .SPIOut           (SPIOut),
        .SPICS            (SPICS),
        .SPICLK           (SPICLK),
        .dbg_sel          (1'b0),
        .uart_rx          (1'b1),
        .uart_tx          (),
        .ft1248_clk       (),
        .ft1248_ss_n      (),
        .ft1248_miso      (1'b1),
        .ft1248_miosio_i  (1'b1),
        .ft1248_miosio_o  (),
        .ft1248_miosio_oe (),
        .core_halted_led  ()
    );

    // Ideal mode-3 slave; MISO = 1 (0xFF bytes) while it is not armed
    spi_partner_model partner (.cs_n(SPICS[0]), .sclk(SPICLK), .miso(SPIIn));

    // Boot stream: "BOOT", one chunk {IRAM_BASE, 4*PROG_WORDS, program}, end {entry = IRAM_BASE, 0}
    task automatic put_word(input [31:0] w);
        for (int b = 0; b < 4; b++) begin
            partner.mem[partner.len] = w[8*b +: 8];
            partner.len = partner.len + 1;
        end
    endtask

    task automatic build_stream;
        partner.len = 0;
        put_word(MAGIC_BOOT);
        put_word(IRAM_BASE);
        put_word(4 * PROG_WORDS);
        for (int i = 0; i < PROG_WORDS; i++) put_word(prog[i]);
        put_word(IRAM_BASE);
        put_word(32'd0);
    endtask

    // -------------------------------------------------------------------------
    // Backdoor helpers
    // -------------------------------------------------------------------------
    function automatic [31:0] err_word();
        err_word = dut.uncore.ram_d.mem[(ERR_ADDR - 32'h8001_0000) >> 2];
    endfunction

    task automatic set_err_word(input [31:0] v);
        dut.uncore.ram_d.mem[(ERR_ADDR - 32'h8001_0000) >> 2] = v;
    endtask

    function automatic [31:0] result_word();
        result_word = dut.uncore.ram_d.mem[(RESULT_ADDR - 32'h8001_0000) >> 2];
    endfunction

    function automatic [31:0] gpr(input integer r);
        gpr = dut.cpu.dp.rf.reg_file_arr[r];
    endfunction

    // -------------------------------------------------------------------------
    // Verification Procedures & Self-Checking Checks
    // -------------------------------------------------------------------------
    integer pass_count = 0;
    integer fail_count = 0;
    integer fails_before;
    integer windows_before;
    integer k;
    integer n_low;
    logic   imem_ok;

    task check(input string test_name, input logic condition);
        if (condition) begin
            $display("  [PASS] %s", test_name);
            pass_count = pass_count + 1;
        end else begin
            $display("  [FAIL] %s", test_name);
            fail_count = fail_count + 1;
        end
    endtask

    initial begin
        $display("\n==================================================================");
        $display(" 1TOPS SoC: System Control Block & SPI Boot ROM Verification");
        $display("==================================================================\n");

        // ---------------------------------------------------------------------
        // TEST 1: Power-on reset release and Boot ROM entry, no boot partner
        // ---------------------------------------------------------------------
        $display("[TEST 1] Power-on: synchronised reset release, Boot ROM entry, no SPI partner...");
        fails_before = fail_count;
        partner.disarm();
        set_err_word(ERR_CLEAR);
        reset = 1'b1;
        #100;
        check("System reset asserted while the pad reset is held", dut.HRESETn == 1'b0);
        @(negedge clk); reset = 1'b0;   // release the pad reset between clock edges
        // SYSCTRL releases the system reset after 2 synchroniser flops + a 16-cycle hold
        n_low = 0;
        for (k = 0; k < 40 && dut.HRESETn == 1'b0; k++) begin @(posedge clk); #1; n_low++; end
        check("System reset released synchronously, 18-20 cycles after the pad", n_low >= 18 && n_low <= 20);
        @(posedge clk); #1;
        check("Core reset released one cycle after the system reset", dut.core_HRESETn == 1'b1);
        check("Peripheral reset released with the core reset", dut.PERIPH_RESETn == 1'b1);

        #2000;

        // Check: Core fetched from Boot ROM aperture
        check("Core PC reached Boot ROM range (0x0000_1000 - 0x0000_1FFF)",
              (dut.cpu.PC >= 32'h0000_1000 && dut.cpu.PC <= 32'h0000_1FFF));

        // Check: the loader reads 0xFFFFFFFF instead of "BOOT" and reports 0xE1
        for (k = 0; k < 400 && err_word() == ERR_CLEAR; k++) #1000;   // up to 400 us
        check("SPI loader selected the partner (CS went low)", partner.windows > 0);
        check("Loader reported bad magic: 0xE1 at 0x8001_7FFC", err_word() == 32'h0000_00E1);
        check("Loader received 0xFFFFFFFF as magic (a0)", gpr(10) == 32'hFFFF_FFFF);
        #2000;
        check("Core stays in the Boot ROM after the error",
              (dut.cpu.PC >= 32'h0000_1000 && dut.cpu.PC <= 32'h0000_1FFF));

        if (fail_count == fails_before)
            $display("  --> Test 1 Passed: synchronised reset release; the Boot ROM loader reported the missing image!\n");

        // ---------------------------------------------------------------------
        // TEST 2: SYSCTRL as the SoC reset controller (backdoor stimulus)
        // ---------------------------------------------------------------------
        $display("[TEST 2] SYSCTRL reset controller: registers, RESET_VEC, soft core reset, peripheral reset, remap...");
        fails_before = fail_count;
        check("SYSCTRL System ID matches 0x170950C1", dut.u_sysctrl.SYS_ID_VAL == 32'h1709_50C1);
        check("RESET_VEC default is 0x0000_1000 and drives the core", dut.u_sysctrl.reg_reset_vector == 32'h0000_1000 && dut.reset_vector == 32'h0000_1000);
        check("RESET_CTRL: POR flag set after power-on, no soft reset running, peripherals running",
              dut.u_sysctrl.por_occurred == 1'b1 && dut.u_sysctrl.soft_core_cnt == 4'd0 && dut.u_sysctrl.reg_periph_rst == 1'b0);

        // Soft core reset pulse with a programmed RESET_VEC: the core must restart at the new vector
        force dut.u_sysctrl.reg_reset_vector = IRAM_BASE;
        for (k = 0; k < PROG_WORDS; k++) dut.uncore.ram_i.mem[k] = prog[k];   // something to run there
        dut.uncore.ram_d.mem[(RESULT_ADDR - 32'h8001_0000) >> 2] = 32'd0;
        @(negedge clk); force dut.u_sysctrl.soft_core_trigger = 1'b1;
        @(negedge clk); release dut.u_sysctrl.soft_core_trigger;
        n_low = 0;
        for (k = 0; k < 40; k++) begin @(posedge clk); #1; if (dut.core_HRESETn == 1'b0) n_low++; end
        check("Soft core reset: core held in reset for 15-16 cycles", n_low >= 15 && n_low <= 16);
        check("Soft core reset does not reset the system (bus, memories, debugger)", dut.HRESETn == 1'b1);
        for (k = 0; k < 200 && result_word() != 32'd42; k++) @(posedge clk);
        check("Core restarted at the programmed RESET_VEC (0x8000_0000) and ran the program", result_word() == 32'd42);
        release dut.u_sysctrl.reg_reset_vector;

        // Peripheral reset (RESET_CTRL[1])
        @(negedge clk); force dut.u_sysctrl.reg_periph_rst = 1'b1;
        @(posedge clk); #1; @(posedge clk); #1;
        check("PERIPH_RST = 1 holds the peripherals in reset", dut.PERIPH_RESETn == 1'b0);
        check("PERIPH_RST does not reset the core or the system", dut.core_HRESETn == 1'b1 && dut.HRESETn == 1'b1);
        @(negedge clk); force dut.u_sysctrl.reg_periph_rst = 1'b0;
        @(posedge clk); #1; @(posedge clk); #1;
        check("PERIPH_RST = 0 releases the peripherals", dut.PERIPH_RESETn == 1'b1);
        release dut.u_sysctrl.reg_periph_rst;

        // Remap (REMAP_CTRL[0]) reaches the uncore decoder, plus soft reset via low alias (0x0000_0000)
        // and custom RESET_VEC (core_cov::cg_boot::cp_vec.other, soc_cov::cg_boot::low_alias)
        force dut.u_sysctrl.reg_remap_en = 1'b1;
        #20;
        check("ROM Remap enable active in uncore decoder", dut.uncore.remap_en == 1'b1);
        force dut.u_sysctrl.reg_reset_vector = 32'h0000_0000;
        dut.uncore.ram_d.mem[(RESULT_ADDR - 32'h8001_0000) >> 2] = 32'd0;
        @(negedge clk); force dut.u_sysctrl.soft_core_trigger = 1'b1;
        @(negedge clk); release dut.u_sysctrl.soft_core_trigger;
        for (k = 0; k < 200 && result_word() != 32'd42; k++) @(posedge clk);
        check("Soft core reset via low alias (0x0000_0000) with remap=1 ran program", result_word() == 32'd42);
        force dut.u_sysctrl.reg_remap_en = 1'b0;
        #20;
        check("ROM Remap disabled cleanly", dut.uncore.remap_en == 1'b0);

        // Soft core reset with custom RESET_VEC (0x8000_0000 + 0x40) -> cp_vec.other
        for (k = 0; k < PROG_WORDS; k++) dut.uncore.ram_i.mem[16 + k] = prog[k];
        force dut.u_sysctrl.reg_reset_vector = 32'h8000_0040;
        dut.uncore.ram_d.mem[(RESULT_ADDR - 32'h8001_0000) >> 2] = 32'd0;
        @(negedge clk); force dut.u_sysctrl.soft_core_trigger = 1'b1;
        @(negedge clk); release dut.u_sysctrl.soft_core_trigger;
        for (k = 0; k < 200 && result_word() != 32'd42; k++) @(posedge clk);
        check("Soft core reset to custom RESET_VEC (0x8000_0040) ran program", result_word() == 32'd42);
        release dut.u_sysctrl.reg_reset_vector;
        release dut.u_sysctrl.reg_remap_en;
        if (fail_count == fails_before)
            $display("  --> Test 2 Passed: SYSCTRL reset control, RESET_VEC and remap verified!\n");

        // ---------------------------------------------------------------------
        // TEST 3: SPI boot of a program into IMEM
        // ---------------------------------------------------------------------
        $display("[TEST 3] SPI boot: BOOT stream -> IMEM -> run...");
        fails_before = fail_count;
        reset = 1'b1;
        for (k = 0; k < PROG_WORDS; k++) dut.uncore.ram_i.mem[k] = POISON;
        dut.uncore.ram_d.mem[(RESULT_ADDR - 32'h8001_0000) >> 2] = 32'd0;
        set_err_word(ERR_CLEAR);
        build_stream();
        partner.reload();
        windows_before = partner.windows;
        #100;
        reset = 1'b0;

        // 52 stream bytes at 500 kHz SCLK: about 1 ms. Wait up to 3 ms for the program's write.
        for (k = 0; k < 3000 && result_word() != 32'd42; k++) #1000;
        // The partner counts the last byte when CS rises; the SPI controller releases CS a few SPI
        // clock periods after the loader's CSMODE write, i.e. after the program may already run.
        for (k = 0; k < 100 && SPICS[0] == 1'b0; k++) #1000;

        // Check 2: the loader selected the partner and read the whole stream
        check("SPI loader selected the partner (CS went low)", partner.windows > windows_before);
        check("Loader read the whole boot stream", partner.ptr == partner.len);

        // Check 3: instructions from the stream were written into IMEM (0x8000_0000)
        check("IMEM contains instruction loaded over SPI (addi a0, zero, 42)",
              dut.uncore.ram_i.mem[0] == prog[0]);
        imem_ok = 1'b1;
        for (k = 0; k < PROG_WORDS; k++) if (dut.uncore.ram_i.mem[k] !== prog[k]) imem_ok = 1'b0;
        check("All 8 program words loaded into IMEM", imem_ok);

        // Check 4: the loader jumped to the entry and the program ran
        check("Loaded program ran: DRAM 0x8001_4000 = 42", result_word() == 32'd42);
        check("Loader reported no error", err_word() == ERR_CLEAR);

        if (fail_count == fails_before)
            $display("  --> Test 3 Passed: Program loaded over SPI into IMEM and executed!\n");

        // ---------------------------------------------------------------------
        // Summary
        // ---------------------------------------------------------------------
        $display("==================================================================");
        $display(" REGRESSION SUMMARY: %0d PASSED, %0d FAILED", pass_count, fail_count);
        $display("==================================================================\n");

        if (fail_count == 0) begin
            $display("[ALL TESTS PASSED SUCCESSFULLY!]\n");
        end else begin
            $display("[REGRESSION FAILED!]\n");
        end

        $finish;
    end

    // Watchdog simulation timeout
    initial begin
        #5_000_000;
        $display("[TB ERROR] Simulation watchdog TIMEOUT!");
        $finish;
    end

endmodule
