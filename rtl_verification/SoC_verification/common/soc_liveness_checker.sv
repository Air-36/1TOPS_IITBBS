// =============================================================================
// Module: soc_liveness_checker
// Purpose: No-deadlock / liveness assertions for the SoC testbenches (6.18).
//          Bound in the coreless and the full-SoC UVM testbenches.
//            1. AHB:  HREADY is never low for MAX_HREADY_LOW consecutive cycles
//                     (a slave or the interconnect hung).
//            2. APB:  an access phase (PSEL & PENABLE) ends within MAX_APB_ACCESS cycles.
//            3. Core: while the core runs, an instruction retires at least once every
//                     MAX_NO_RETIRE cycles (pipeline deadlock / livelock).
//            4. IRQ:  an enabled, pending interrupt with MIE = 1 is taken within
//                     MAX_IRQ_WAIT cycles (interrupt starvation / lost interrupt).
//          Prints the longest observed gaps at the end, as evidence for long runs.
// =============================================================================

`ifndef SOC_LIVENESS_CHECKER_SV
`define SOC_LIVENESS_CHECKER_SV

`timescale 1ns/1ps

module soc_liveness_checker #(
    parameter int unsigned MAX_HREADY_LOW = 64,
    parameter int unsigned MAX_APB_ACCESS = 16,
    parameter int unsigned MAX_NO_RETIRE  = 20000,
    parameter int unsigned MAX_IRQ_WAIT   = 2000
)(
    input logic       clk,
    input logic       rst_n,      // checks are off while the system is in reset
    input logic [1:0] HTRANS,
    input logic       HREADY,
    input logic       PENABLE,
    input logic       PSEL_ANY,
    input logic       retired,    // 1 in each cycle an instruction retires
    input logic       core_run,   // 1 = core out of reset and not halted / stalled by the debugger
    input logic       irq_ready = 1'b0, // 1 = an enabled interrupt is pending and mstatus.MIE = 1
    input logic       trap      = 1'b0  // TrapM
);

    int unsigned     hready_low_cnt = 0, apb_cnt = 0, no_retire_cnt = 0, irq_wait_cnt = 0;
    int unsigned     max_hready_low = 0, max_apb = 0, max_no_retire = 0, max_irq_wait = 0;
    longint unsigned cycles = 0, retired_cnt = 0, traps = 0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hready_low_cnt <= 0;
            apb_cnt        <= 0;
            no_retire_cnt  <= 0;
            irq_wait_cnt   <= 0;
        end else begin
            cycles         <= cycles + 1;
            if (retired) retired_cnt <= retired_cnt + 1;
            if (trap)    traps       <= traps + 1;
            hready_low_cnt <= (HREADY === 1'b1) ? 0 : hready_low_cnt + 1;
            apb_cnt        <= (PSEL_ANY && PENABLE) ? apb_cnt + 1 : 0;
            no_retire_cnt  <= (!core_run || retired) ? 0 : no_retire_cnt + 1;
            irq_wait_cnt   <= (irq_ready && !trap && core_run) ? irq_wait_cnt + 1 : 0;
            if (hready_low_cnt > max_hready_low) max_hready_low <= hready_low_cnt;
            if (apb_cnt        > max_apb)        max_apb        <= apb_cnt;
            if (no_retire_cnt  > max_no_retire)  max_no_retire  <= no_retire_cnt;
            if (irq_wait_cnt   > max_irq_wait)   max_irq_wait   <= irq_wait_cnt;
        end
    end

    a_ahb_no_deadlock: assert property (@(posedge clk) disable iff (!rst_n)
        hready_low_cnt < MAX_HREADY_LOW)
        else $error("[LIVENESS] AHB deadlock: HREADY low for %0d cycles (limit %0d) at %0t",
                    hready_low_cnt, MAX_HREADY_LOW, $time);

    a_apb_no_deadlock: assert property (@(posedge clk) disable iff (!rst_n)
        apb_cnt < MAX_APB_ACCESS)
        else $error("[LIVENESS] APB deadlock: access phase open for %0d cycles (limit %0d) at %0t",
                    apb_cnt, MAX_APB_ACCESS, $time);

    a_core_progress: assert property (@(posedge clk) disable iff (!rst_n)
        no_retire_cnt < MAX_NO_RETIRE)
        else $error("[LIVENESS] Core deadlock: no instruction retired for %0d cycles (limit %0d) at %0t",
                    no_retire_cnt, MAX_NO_RETIRE, $time);

    a_irq_taken: assert property (@(posedge clk) disable iff (!rst_n)
        irq_wait_cnt < MAX_IRQ_WAIT)
        else $error("[LIVENESS] Interrupt starvation: enabled interrupt pending for %0d cycles without a trap (limit %0d) at %0t",
                    irq_wait_cnt, MAX_IRQ_WAIT, $time);

    final begin
        $display("[LIVENESS] %0d cycles checked, %0d instructions retired, %0d traps", cycles, retired_cnt, traps);
        $display("[LIVENESS] longest: HREADY low %0d (limit %0d), APB access %0d (limit %0d), no retire %0d (limit %0d), IRQ wait %0d (limit %0d)",
                 max_hready_low, MAX_HREADY_LOW, max_apb, MAX_APB_ACCESS, max_no_retire, MAX_NO_RETIRE,
                 max_irq_wait, MAX_IRQ_WAIT);
    end

endmodule : soc_liveness_checker

`endif
