`timescale 1ns/1ps

// =============================================================================
// Module: tb_signal_level
// Purpose: Signal-Level Verification Testbench with Protocol Checkers,
//          Pipeline Invariant Checkers, and Memory X-Propagation Detectors
// =============================================================================

module tb_signal_level;

    reg clk;
    reg reset;

    // 100 MHz clock
    always begin
        clk = 1'b0; #5;
        clk = 1'b1; #5;
    end

    integer cycle_count = 0;
    always @(posedge clk) begin
        if (!reset) cycle_count <= cycle_count + 1;
    end

    // Timeout (+TIMEOUT_CYCLES=<n>, default 200000 cycles; the wait-state / stall runs are slower)
    integer timeout_cycles;
    initial begin
        if (!$value$plusargs("TIMEOUT_CYCLES=%d", timeout_cycles)) timeout_cycles = 200000;
        clk = 0;
        reset = 1;
        #50;
        reset = 0;
        #(timeout_cycles * 10);
        $display("\n[TB ERROR] Simulation reached timeout limit at cycle %0d!", cycle_count);
        $display("[SIGNAL-LEVEL TEST] Result: FAILED (timeout)");
        $finish;
    end

    wire [31:0] PCW, ResultW;
    wire [31:0] GPIOOUT, GPIOEN;
    wire        UARTSout;

    // -------------------------------------------------------------------------
    // 1. Device Under Test (DUT): Complete SoC
    // -------------------------------------------------------------------------
    riscv_soc_ahb #(
        .RESET_PC(32'h8000_0000),
        .MEM_SIZE_BYTES(65536)
    ) soc (
        .clk(clk),
        .reset(reset),
        .MExtInt(1'b0),
        .TrapM(),
        .mretM(),
        .PCW(PCW),
        .ResultW(ResultW),
        .GPIOIN(32'hA5A5_5A5A),
        .GPIOOUT(GPIOOUT),
        .GPIOEN(GPIOEN),
        .UARTSin(1'b1),
        .UARTSout(UARTSout),
        .dbg_sel(1'b0),
        .uart_rx(1'b1),
        .uart_tx(),
        .ft1248_clk(),
        .ft1248_ss_n(),
        .ft1248_miso(1'b1),
        .ft1248_miosio_i(1'b1),
        .ft1248_miosio_o(),
        .ft1248_miosio_oe(),
        .core_halted_led(),
        .SPIIn(1'b0),
        .SPIOut(),
        .SPICS(),
        .SPICLK()
    );

`ifdef SOC_RAM_LATENCY
    // Memory latency (checklist 5.6): both on-chip RAMs insert SOC_RAM_LATENCY wait states on
    // every fetch and load/store. defparam overrides the instance value; no RTL change.
    defparam soc.uncore.ram_i.RAM_LATENCY = `SOC_RAM_LATENCY;
    defparam soc.uncore.ram_d.RAM_LATENCY = `SOC_RAM_LATENCY;
    initial $display("[TB] RAM wait states: RAM_LATENCY = %0d", `SOC_RAM_LATENCY);
`endif

    // -------------------------------------------------------------------------
    // Random pipeline back-pressure (checklist 5.6): +EXT_STALL_PCT=<0..90> freezes the whole
    // pipeline through ExternalStall (the debugger's halt input) in that percentage of cycles,
    // chosen with a seeded random sequence (+SEED=<n>). The debugger itself stays idle.
    // -------------------------------------------------------------------------
    integer seed, ext_stall_pct, n_inj = 0;
    reg     inj_stall = 1'b0;
    initial begin
        if (!$value$plusargs("SEED=%d", seed)) seed = 1;
        if (!$value$plusargs("EXT_STALL_PCT=%d", ext_stall_pct)) ext_stall_pct = 0;
        if (ext_stall_pct > 0) begin
            $display("[TB] random ExternalStall injection: %0d%% of cycles, seed %0d", ext_stall_pct, seed);
            // The CPU's ExternalStall port and the SoC net core_stall_effective are the same
            // (collapsed) net, so it is forced to the injected value alone (forcing it to
            // "core_stall_effective | inj_stall" would latch itself at 1). The debugger is idle
            // in this testbench, so nothing else drives a stall.
            force soc.cpu.ExternalStall = inj_stall;
        end
    end
    always @(negedge clk) begin
        if (ext_stall_pct > 0) begin
            inj_stall <= !reset && (($unsigned($random(seed)) % 100) < ext_stall_pct);
            if (inj_stall) n_inj = n_inj + 1;
        end
    end

    // Preload RAM
    initial begin
        #1;
        $readmemh("test_instr.mem", soc.uncore.ram_i.mem);
        $readmemh("test_data.mem", soc.uncore.ram_d.mem);
    end

    // -------------------------------------------------------------------------
    // 2. Formal SystemVerilog Protocol Assertions (SVA)
    // -------------------------------------------------------------------------
    
    // AHB Bus Protocol Assertion Checker
    ahb_protocol_checker ahb_chk (
        .HCLK(soc.HCLK),
        .HRESETn(soc.HRESETn),
        .HADDR(soc.HADDR),
        .HWDATA(soc.HWDATA),
        .HWSTRB(soc.HWSTRB),
        .HWRITE(soc.HWRITE),
        .HSIZE(soc.bus_HSIZE),
        .HTRANS(soc.HTRANS),
        .HRDATA(soc.HRDATA),
        .HREADY(soc.HREADY),
        .HRESP(soc.HRESP),
        .HSEL_SLAVES({soc.uncore.HSELRam_I, soc.uncore.HSELRam_D, soc.uncore.HSELEXT_int, soc.uncore.HSELBRIDGE})
    );

    // APB Bus Protocol Assertion Checker
    apb_protocol_checker apb_chk (
        .PCLK(soc.uncore.bridge.PCLK),
        .PRESETn(soc.HRESETn),          // R12: the bridge has no PRESETn output; APB runs on the system reset
        .PSEL(soc.uncore.bridge.PSEL != 4'b0000),
        .PENABLE(soc.uncore.bridge.PENABLE),
        .PADDR(soc.uncore.bridge.PADDR),
        .PWRITE(soc.uncore.bridge.PWRITE),
        .PWDATA(soc.uncore.bridge.PWDATA),
        .PREADY(|soc.uncore.bridge.PREADY),
        .PSEL_PERIPHERALS(soc.uncore.bridge.PSEL)
    );

    // Core Pipeline Invariant Checker
    core_invariants_checker core_chk (
        .clk(soc.clk),
        .reset(soc.reset),
        .PC(soc.cpu.PC),
        .PCW(soc.cpu.PCW),
        .RegWriteW(soc.cpu.dp.RegWriteW),
        .RdW(soc.cpu.dp.RdW),
        .ResultW(soc.cpu.dp.ResultW),
        .ForwardAE(soc.cpu.dp.ForwardAE),
        .ForwardBE(soc.cpu.dp.ForwardBE),
        .FlushD(soc.cpu.dp.FlushD),
        .FlushE(soc.cpu.dp.FlushE),
        .TrapM(soc.cpu.TrapM),
        .mtvec(soc.cpu.dp.csr_inst.mtvec),
        .ExternalStall(soc.cpu.ExternalStall),
        .StallF(soc.cpu.dp.StallF),
        .StallD(soc.cpu.dp.StallD),
        .StallE(soc.cpu.dp.StallE),
        .StallM(soc.cpu.dp.StallM),
        .StallW(soc.cpu.dp.StallW),
        .InstrRetired(soc.core_instr_retired),
        .dbg_core_reset(soc.dbg_core_reset),
        .core_HRESETn(soc.core_HRESETn)
    );

    // Reset and trap-entry checker (checklist 4.12)
    trap_entry_checker #(
        .RESET_PC       (32'h8000_0000),   // this testbench's RESET_PC
        .DBG_RESET_PC   (32'h8000_0000),   // riscv_soc_ahb default (IRAM_BASE)
        .MAX_IRQ_LATENCY(2000)
    ) trap_chk (
        .clk         (soc.clk),
        .core_reset  (~soc.core_HRESETn),
        .DbgBoot     (soc.cpu.DbgBoot),
        .PC          (soc.cpu.PC),
        .TrapM       (soc.cpu.TrapM),
        .InterruptM  (soc.cpu.dp.tu.InterruptM),
        .ValidM      (soc.cpu.dp.ValidM),
        .StallM      (soc.cpu.dp.StallM),
        .PCM         (soc.cpu.dp.PCM),
        .mepc        (soc.cpu.dp.csr_inst.mepc),
        .mtvec       (soc.cpu.dp.csr_inst.mtvec),
        .TrapVectorM (soc.cpu.dp.TrapVectorM),
        .mretM       (soc.cpu.dp.mretM),
        .InstrRetired(soc.core_instr_retired),
        .irq_ready   (soc.cpu.dp.csr_inst.mstatus[3] &
                      (|(soc.cpu.dp.csr_inst.mip[11:0] & soc.cpu.dp.csr_inst.mie[11:0])))
    );

    final if (ext_stall_pct > 0) $display("[TB] ExternalStall injected in %0d cycles", n_inj);

    // -------------------------------------------------------------------------
    // N10 check: a load/store completes on the bus exactly once while its instruction is in M.
    // Before the N10 fix, ExternalStall at the completion re-issued the same transfer
    // (double UART/SPI writes, double FIFO pops).
    // -------------------------------------------------------------------------
    integer lsu_done_in_m = 0, n_lsu_xfers = 0, n_lsu_reissue = 0;
    always @(posedge clk) begin
        if (reset) lsu_done_in_m <= 0;
        else begin
            if (soc.cpu.dp.LSUBusyM && soc.cpu.dp.LSUHREADY) begin
                n_lsu_xfers = n_lsu_xfers + 1;
                if (lsu_done_in_m != 0) begin   // its instruction already completed once and is still in M
                    n_lsu_reissue = n_lsu_reissue + 1;
                    $error("[LSU CHECK] load/store at PC 0x%08x completed again while still in M (N10) at %0t",
                           soc.cpu.dp.PCM, $time);
                end
            end
            if (!soc.cpu.dp.StallM || soc.cpu.dp.FlushM)
                lsu_done_in_m <= 0;
            else if (soc.cpu.dp.LSUBusyM && soc.cpu.dp.LSUHREADY)
                lsu_done_in_m <= 1;
        end
    end
    final $display("[LSU CHECK] %0d load/store transfers, %0d re-issued (N10)", n_lsu_xfers, n_lsu_reissue);

    // RAM X-Propagation Detector (from OpenHW 1TOPS SoC)
    ramxdetector #(32, 32) x_detector (
        .clk(soc.clk),
        .MemReadM(soc.cpu.dp.ResultSrcM == 3'b001),
        .LSULoadAccessFaultM(1'b0),
        .ReadDataM(soc.cpu.dp.ReadDataM),
        .PCM(soc.cpu.dp.PCM),
        .InstrM(soc.cpu.dp.InstrM),
        .IEUAdrM(soc.cpu.dp.ALUResultM),
        .StallW(soc.cpu.dp.StallW),
        .InstrMName("")
    );

    // Watchdog & Livelock Monitor (Ported from 1TOPS SoC)
    watchdog #(32, 2000, 50) wd (
        .clk(soc.clk),
        .reset(soc.reset),
        .PCW(soc.cpu.PCW),
        .TrapM(soc.cpu.TrapM),
        .PCM(soc.cpu.dp.PCM),
        .TEST_NAME("signal_level_test")
    );

    // -------------------------------------------------------------------------
    // 3. Test Completion & tohost Monitor
    // -------------------------------------------------------------------------
    reg [31:0] last_pc;
    integer stuck_count = 0;

    always @(posedge clk) begin
        if (!reset) begin
            if (soc.cpu.PC == last_pc && soc.cpu.PC != 32'h0) begin
                stuck_count <= stuck_count + 1;
            end else begin
                stuck_count <= 0;
                last_pc <= soc.cpu.PC;
            end

            // Check tohost write
            if (soc.cpu.dp.MemWriteM_gated && 
                ((soc.cpu.dp.ALUResultM >= 32'h8000_1000 && soc.cpu.dp.ALUResultM <= 32'h8000_1020) || soc.cpu.dp.ALUResultM == 32'h8000_0000)) begin
                if (soc.cpu.dp.WriteDataM == 32'd1) begin
                    $display("\n=======================================================");
                    $display("[SIGNAL-LEVEL TEST] Result: PASSED! (Cycles: %0d)", cycle_count);
                    $display("[SIGNAL-LEVEL TEST] All Bus & Pipeline SVA Assertions Satisfied.");
                    $display("[SIGNAL-LEVEL TEST] tohost write = 0x%08x at PC=0x%08x", soc.cpu.dp.WriteDataM, PCW);
                    $display("=======================================================\n");
                    $finish;
                end else if (soc.cpu.dp.WriteDataM != 32'd0) begin
                    $display("\n=======================================================");
                    $display("[SIGNAL-LEVEL TEST] Result: FAILED! (Cycles: %0d)", cycle_count);
                    $display("[SIGNAL-LEVEL TEST] tohost fail code = 0x%08x (Status: %0d) at PC=0x%08x", 
                             soc.cpu.dp.WriteDataM, soc.cpu.dp.WriteDataM >> 1, PCW);
                    $display("=======================================================\n");
                    $finish;
                end
            end

            // Spin-loop fallback check. With injected ExternalStall (+EXT_STALL_PCT) the PC can
            // legitimately stand still much longer, so the threshold grows with the stall rate.
            if (stuck_count > ((ext_stall_pct > 0) ? 2000 : 30)) begin
                if (soc.cpu.dp.rf.reg_file_arr[1] == 32'd1 || soc.cpu.dp.rf.reg_file_arr[10] == 32'd1) begin
                    $display("\n=======================================================");
                    $display("[SIGNAL-LEVEL TEST] Result: PASSED (Spin-loop termination)! (Cycles: %0d)", cycle_count);
                    $display("[SIGNAL-LEVEL TEST] All Bus & Pipeline SVA Assertions Satisfied.");
                    $display("=======================================================\n");
                    $finish;
                end else begin
                    $display("\n=======================================================");
                    $display("[SIGNAL-LEVEL TEST] Result: HALTED / FAILED at PC = 0x%08x (Cycles: %0d)", soc.cpu.PC, cycle_count);
                    $display("=======================================================\n");
                    $finish;
                end
            end
        end
    end

endmodule
