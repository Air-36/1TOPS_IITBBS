// =============================================================================
// tb_access_fault.sv - R10: the core's handling of AHB ERROR responses
//
// DUT: riscv_cpu (source/components, the RTL that goes to synthesis), alone on an AHB-Lite
// memory model. The SoC uncore never answers ERROR today (unmapped = OKAY + 0xDEADC0DE), so
// the access-fault path can only be exercised with a slave that does; this bench is that slave:
//   0x8000_0000-0x8000_7FFF  IRAM, loaded from test_instr.mem (writable)
//   0x8001_0000-0x8001_7FFF  DRAM, loaded from test_data.mem
//   0x8000_8000-0x8000_FFFF  ERROR window (the gap after IRAM)
//   0xE000_0000-0xEFFF_FFFF  ERROR window
//   anything else            OKAY, reads 0
// ERROR is the AHB-Lite two-cycle response (HREADY 0 + HRESP 1, then HREADY 1 + HRESP 1); the
// read data during ERROR is 0x0000_0067 (jalr x0, 0(x0)): a faulted fetch word that acted as an
// instruction would jump to address 0, and a faulting load that wrote rd is noticed by the program. Optional random wait states before any response (+WAITS=<max>) and random
// debugger stalls (+STALL_PCT=<0..90>), seeded with +SEED=<n>.
//
// Program: src/access_fault_stress.S (self-checking, tohost at 0x8000_1000).
// Checks done here, independent of the program:
//   - an access-fault trap (cause 1/5/7) is never taken on a bubble
//   - cause 5/7: the instruction retired last is the one before the faulting load/store in
//     program order (PCM - 4): older instructions retire, the faulting one does not
//   - cause 1 at 0x8000_8000 (fall-through): the instruction at 0x8000_7FFC retired last
//   - no instruction whose PC lies in an error window ever retires
//   - AHB: a transfer presented while HREADY is low is held unchanged (address, control)
//   - no transfer below 0x8000_0000 (a fault word acting as a jump would fetch from 0)
// Pass: "[ACCESS FAULT] Result: PASSED" and "[AF CHECK] ... bad 0".
// =============================================================================
`timescale 1ns/1ps

module tb_access_fault;
    reg clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;

    // ------------------------------------------------------------------ DUT
    wire [31:0] HADDR, HWDATA, HRDATA;
    wire [ 3:0] HWSTRB, HPROT;
    wire        HWRITE, HMASTLOCK, HREADY, HRESP;
    wire [ 2:0] HSIZE, HBURST;
    wire [ 1:0] HTRANS;
    wire        InstrRetired, TrapM, mretM;
    wire [31:0] PCM, TrapCause, TrapVal;
    reg         ext_stall = 1'b0;

    riscv_cpu #(.RESET_PC(32'h8000_0000), .DBG_RESET_PC(32'h8000_0000)) cpu (
        .HCLK(clk), .HRESETn(rst_n), .DbgBoot(1'b0), .ResetVector(32'h8000_0000),
        .HADDR(HADDR), .HWDATA(HWDATA), .HWSTRB(HWSTRB), .HWRITE(HWRITE), .HSIZE(HSIZE),
        .HBURST(HBURST), .HPROT(HPROT), .HTRANS(HTRANS), .HMASTLOCK(HMASTLOCK),
        .HRDATA(HRDATA), .HREADY(HREADY), .HRESP(HRESP),
        .PC(), .PCW(), .ALUResultW(), .WriteDataW(), .Result(),
        .MTimerInt(1'b0), .MSwInt(1'b0), .MExtInt(1'b0), .MTIME_CLINT(64'd0),
        .ExternalStall(ext_stall),
        .InstrRetired(InstrRetired), .TrapM(TrapM), .mretM(mretM),
        .dbg_rf_raddr(5'd0), .dbg_rf_rdata(),
        .dbg_PCD(), .dbg_PCE(), .dbg_PCM(PCM), .dbg_InstrM(), .dbg_InstrD(),
        .dbg_TrapCauseM(TrapCause), .dbg_TrapValM(TrapVal),
        .dbg_mstatus(), .dbg_mcause(), .dbg_mtval(), .dbg_mepc(), .dbg_mtvec(), .dbg_mie(),
        .dbg_mip(), .dbg_mscratch(), .dbg_cycle_cnt(), .dbg_instret_cnt(),
        .dbg_stall_flags(), .dbg_flush_flags()
    );

    // ------------------------------------------------------------------ memory model
    reg [31:0] iram [0:8191];
    reg [31:0] dram [0:8191];
    integer i, max_waits, stall_pct, seed;

    function automatic bit is_err(input [31:0] a);
        is_err = (a >= 32'h8000_8000 && a <= 32'h8000_FFFF) || (a[31:28] == 4'hE);
    endfunction
    function automatic bit is_iram(input [31:0] a); is_iram = (a >= 32'h8000_0000 && a <= 32'h8000_7FFF); endfunction
    function automatic bit is_dram(input [31:0] a); is_dram = (a >= 32'h8001_0000 && a <= 32'h8001_7FFF); endfunction

    // data phase state
    reg        dp_v, dp_w, dp_err, dp_err2, dp_data;   // dp_data: HPROT[0] (1 = data, 0 = opcode fetch)
    reg [31:0] dp_a;
    reg [ 2:0] dp_size;
    integer    dp_wait;

    wire waiting   = dp_v && (dp_wait > 0);
    wire err_cyc1  = dp_v && !waiting && dp_err && !dp_err2;
    wire err_cyc2  = dp_v && !waiting && dp_err &&  dp_err2;
    assign HREADY  = !(waiting || err_cyc1);
    assign HRESP   = err_cyc1 || err_cyc2;
    wire [31:0] rd_word = is_iram(dp_a) ? iram[dp_a[14:2]] : is_dram(dp_a) ? dram[dp_a[14:2]] : 32'd0;
    assign HRDATA  = (dp_v && dp_err) ? 32'h0000_0067 : rd_word;   // jalr x0, 0(x0)

    function automatic [3:0] strobes(input [1:0] a, input [2:0] sz);
        case (sz)
            3'd0: strobes = 4'b0001 << a;
            3'd1: strobes = a[1] ? 4'b1100 : 4'b0011;
            default: strobes = 4'b1111;
        endcase
    endfunction

    integer tohost_val = 0;
    always @(posedge clk) begin
        if (!rst_n) begin
            dp_v <= 1'b0; dp_err <= 1'b0; dp_err2 <= 1'b0; dp_wait <= 0;
        end else begin
            // data phase progress
            if (dp_v) begin
                if (dp_wait > 0) dp_wait <= dp_wait - 1;
                else if (dp_err && !dp_err2) dp_err2 <= 1'b1;
                else begin
                    if (dp_w && !dp_err) begin : wr
                        reg [3:0] st; st = strobes(dp_a[1:0], dp_size);
                        if (is_iram(dp_a) || is_dram(dp_a)) begin
                            if (is_iram(dp_a)) begin
                                if (st[0]) iram[dp_a[14:2]][ 7: 0] <= HWDATA[ 7: 0];
                                if (st[1]) iram[dp_a[14:2]][15: 8] <= HWDATA[15: 8];
                                if (st[2]) iram[dp_a[14:2]][23:16] <= HWDATA[23:16];
                                if (st[3]) iram[dp_a[14:2]][31:24] <= HWDATA[31:24];
                            end else begin
                                if (st[0]) dram[dp_a[14:2]][ 7: 0] <= HWDATA[ 7: 0];
                                if (st[1]) dram[dp_a[14:2]][15: 8] <= HWDATA[15: 8];
                                if (st[2]) dram[dp_a[14:2]][23:16] <= HWDATA[23:16];
                                if (st[3]) dram[dp_a[14:2]][31:24] <= HWDATA[31:24];
                            end
                        end
                        if (dp_a == 32'h8000_1000) tohost_val = HWDATA;
                    end
                    dp_v <= 1'b0; dp_err <= 1'b0; dp_err2 <= 1'b0;
                end
            end
            // address phase accepted (HREADY high this cycle)
            if (HREADY && HTRANS[1]) begin
                dp_v    <= 1'b1;
                dp_w    <= HWRITE;
                dp_data <= HPROT[0];
                dp_a    <= HADDR;
                dp_size <= HSIZE;
                dp_err  <= is_err(HADDR);
                dp_err2 <= 1'b0;
                dp_wait <= (max_waits > 0) ? ($urandom % (max_waits + 1)) : 0;
            end
            // random debugger stall
            ext_stall <= (stall_pct > 0) && (($urandom % 100) < stall_pct);
        end
    end

    // ------------------------------------------------------------------ checkers
    integer n_f1 = 0, n_f5 = 0, n_f7 = 0, n_order = 0, bad = 0, hold_viol = 0, n_ret = 0;
    integer n_ferr = 0;   // ERROR responses to instruction fetches (incl. wrong-path prefetches)
    integer n_ferr_gap = 0;   // ... of them at 0x8000_8000: 1 from test 9 (right path), the rest test 10
    reg [31:0] last_ret_pc = 32'd0;
    reg        prev_held = 1'b0;
    reg [31:0] prev_addr; reg prev_write; reg [2:0] prev_size; reg [1:0] prev_trans;

    always @(posedge clk) if (rst_n) begin
        // AHB: a transfer presented while HREADY is low is held unchanged
        if (prev_held && (HTRANS != prev_trans || HADDR != prev_addr || HWRITE != prev_write || HSIZE != prev_size)) begin
            hold_viol = hold_viol + 1;
            if (hold_viol < 5) $display("[AF CHECK] %0t AHB request changed during a wait: %h -> %h", $time, prev_addr, HADDR);
        end
        prev_held  <= HTRANS[1] && !HREADY;
        if (HTRANS[1] && HREADY && HADDR < 32'h8000_0000) begin
            bad = bad + 1; $display("[AF CHECK] %0t stray transfer to %h (fault word acted as an instruction?)", $time, HADDR);
        end
        prev_trans <= HTRANS; prev_addr <= HADDR; prev_write <= HWRITE; prev_size <= HSIZE;

        if (err_cyc2 && !dp_data) begin
            n_ferr = n_ferr + 1;
            if (dp_a == 32'h8000_8000) n_ferr_gap = n_ferr_gap + 1;
        end
        if (InstrRetired) begin
            n_ret = n_ret + 1;
            if (is_err(PCM)) begin
                bad = bad + 1; $display("[AF CHECK] %0t instruction in an error window retired: PC %h", $time, PCM);
            end
        end
        if (TrapM && !TrapCause[31]) begin
            case (TrapCause[4:0])
                5'd1: begin
                    n_f1 = n_f1 + 1;
                    if (PCM == 32'h8000_8000) begin
                        n_order = n_order + 1;
                        if (last_ret_pc != 32'h8000_7FFC) begin
                            bad = bad + 1;
                            $display("[AF CHECK] %0t cause 1 at %h: last retired %h, expected 8000_7ffc", $time, PCM, last_ret_pc);
                        end
                    end
                end
                5'd5, 5'd7: begin
                    if (TrapCause[4:0] == 5'd5) n_f5 = n_f5 + 1; else n_f7 = n_f7 + 1;
                    n_order = n_order + 1;
                    if (last_ret_pc != PCM - 32'd4) begin
                        bad = bad + 1;
                        $display("[AF CHECK] %0t cause %0d at %h: last retired %h, expected %h (older instruction lost)",
                                 $time, TrapCause[4:0], PCM, last_ret_pc, PCM - 32'd4);
                    end
                end
                default: ;
            endcase
            if (PCM == 32'd0) begin bad = bad + 1; $display("[AF CHECK] %0t trap on a bubble", $time); end
        end
        if (InstrRetired) last_ret_pc <= PCM;
    end

    // ------------------------------------------------------------------ run
    integer cyc = 0, timeout_cycles;
    initial begin
        for (i = 0; i < 8192; i = i + 1) begin iram[i] = 32'h0000_0013; dram[i] = 32'd0; end
        $readmemh("test_instr.mem", iram);
        $readmemh("test_data.mem", dram);
        if (!$value$plusargs("WAITS=%d", max_waits)) max_waits = 0;
        if (!$value$plusargs("STALL_PCT=%d", stall_pct)) stall_pct = 0;
        if (!$value$plusargs("SEED=%d", seed)) seed = 1;
        if (!$value$plusargs("TIMEOUT_CYCLES=%d", timeout_cycles)) timeout_cycles = 400000;
        $display("[ACCESS FAULT] waits 0..%0d, debugger stall %0d %%, seed %0d", max_waits, stall_pct, seed);
        i = $urandom(seed);
        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        while (tohost_val == 0 && cyc < timeout_cycles) begin @(posedge clk); cyc = cyc + 1; end
        repeat (5) @(posedge clk);
        // test 10 must really have prefetched into an error window without trapping
        if (n_ferr <= n_f1 || n_ferr_gap < 2) begin
            bad = bad + 1;
            $display("[AF CHECK] wrong-path fetch fault not exercised (fetch errors %0d, at 8000_8000 %0d)", n_ferr, n_ferr_gap);
        end
        $display("[AF CHECK] faults: cause1 %0d, cause5 %0d, cause7 %0d; fetch ERROR responses %0d (%0d at 8000_8000); retire-order checks %0d; retired %0d; AHB hold violations %0d (bad %0d)",
                 n_f1, n_f5, n_f7, n_ferr, n_ferr_gap, n_order, n_ret, hold_viol, bad + hold_viol);
        if (tohost_val == 1 && bad == 0 && hold_viol == 0)
            $display("[ACCESS FAULT] Result: PASSED (cycles %0d)", cyc);
        else if (tohost_val == 0)
            $display("[ACCESS FAULT] Result: FAILED - TIMEOUT after %0d cycles (PCM %h)", cyc, PCM);
        else if (tohost_val != 1)
            $display("[ACCESS FAULT] Result: FAILED - program fail code %0d", tohost_val >> 1);
        else
            $display("[ACCESS FAULT] Result: FAILED - testbench checks (bad %0d, hold %0d)", bad, hold_viol);
        $finish;
    end
endmodule
