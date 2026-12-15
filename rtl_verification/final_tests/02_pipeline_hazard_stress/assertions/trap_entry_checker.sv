`timescale 1ns/1ps

// =============================================================================
// Module: trap_entry_checker
// Purpose: Reset and interrupt/trap entry assertions (checklist 4.12)
//   a_reset_pc     first fetch after a core reset is RESET_PC (system / SYSCTRL soft reset)
//                  or DBG_RESET_PC (debugger core reset)
//   a_trap_clean   a trap is taken only on a real, non-stalled M-stage instruction
//                  (bug N8: an interrupt on a bubble saved mepc = 0)
//   a_mepc_saved   mepc after trap entry = PC of the trapped instruction
//   a_trap_vector  the next fetch after a trap is the trap vector (mtvec, direct or vectored)
//   resume check   after mret the next instruction to retire is the one at mepc
//                  (the interrupted instruction runs exactly once, nothing is skipped)
//   a_irq_latency  an enabled, pending interrupt with mstatus.MIE = 1 is taken within
//                  MAX_IRQ_LATENCY cycles (lost / starved interrupt)
// Counters printed at the end are the evidence that interrupts really arrived on bubbles
// and stalls (the N8 scenario).
// =============================================================================

module trap_entry_checker #(
    parameter [31:0] RESET_PC        = 32'h8000_0000,
    parameter [31:0] DBG_RESET_PC    = 32'h8000_0000,
    parameter int    MAX_IRQ_LATENCY = 2000
)(
    input             clk,
    input             core_reset,     // active high (~core_HRESETn)
    input             DbgBoot,        // last core reset came from the debugger
    input      [31:0] PC,             // fetch PC (PCF)
    input             TrapM,
    input             InterruptM,
    input             ValidM,
    input             StallM,
    input      [31:0] PCM,
    input      [31:0] mepc,
    input      [31:0] mtvec,
    input      [31:0] TrapVectorM,
    input             mretM,
    input             InstrRetired,
    input             irq_ready       // mstatus.MIE & |(mip & mie)
);

    // ---------------------------------------------------------------- (a) reset PC
    reg reset_q = 1'b1;
    always @(posedge clk) reset_q <= core_reset;

    a_reset_pc: assert property (@(posedge clk)
        (reset_q && !core_reset) |-> (PC == (DbgBoot ? DBG_RESET_PC : RESET_PC)))
        else $error("[TRAP CHECK] first fetch after reset is 0x%08x, expected 0x%08x at %0t",
                    PC, DbgBoot ? DBG_RESET_PC : RESET_PC, $time);

    // ---------------------------------------------------------------- (b) trap entry
    a_trap_clean: assert property (@(posedge clk) disable iff (core_reset)
        TrapM |-> (ValidM && !StallM))
        else $error("[TRAP CHECK] trap taken on a bubble or a stalled M stage (ValidM=%b StallM=%b PCM=0x%08x) at %0t",
                    ValidM, StallM, PCM, $time);

    a_mepc_saved: assert property (@(posedge clk) disable iff (core_reset)
        TrapM |=> (mepc == {$past(PCM[31:2]), 2'b00}))
        else $error("[TRAP CHECK] mepc = 0x%08x after a trap at PCM = 0x%08x at %0t", mepc, $past(PCM), $time);

    a_mepc_nonzero: assert property (@(posedge clk) disable iff (core_reset)
        (TrapM && InterruptM) |=> (mepc != 32'h0))
        else $error("[TRAP CHECK] interrupt saved mepc = 0 (bug N8) at %0t", $time);

    a_trap_vector: assert property (@(posedge clk) disable iff (core_reset)
        TrapM |=> (PC == $past(TrapVectorM)))
        else $error("[TRAP CHECK] fetch after trap is 0x%08x, trap vector was 0x%08x at %0t", PC, $past(TrapVectorM), $time);

    // ---------------------------------------------------------------- resume after mret
    reg        resume_pending = 1'b0;
    reg [31:0] resume_pc;
    integer    n_resume_ok = 0, n_resume_bad = 0;
    always @(posedge clk) begin
        if (core_reset) begin
            resume_pending <= 1'b0;
        end else if (mretM && ValidM && !StallM && !TrapM) begin
            resume_pending <= 1'b1;
            resume_pc      <= mepc;
        end else if (resume_pending && (InstrRetired || TrapM)) begin
            // first instruction after mret either retires or is itself interrupted:
            // in both cases it must be the instruction at mepc
            if (PCM !== resume_pc) begin
                n_resume_bad = n_resume_bad + 1;
                $error("[TRAP CHECK] after mret the next instruction is at 0x%08x, mepc was 0x%08x at %0t",
                       PCM, resume_pc, $time);
            end else n_resume_ok = n_resume_ok + 1;
            resume_pending <= 1'b0;
        end
    end

    // ---------------------------------------------------------------- interrupt latency
    integer irq_wait = 0, max_irq_wait = 0;
    always @(posedge clk) begin
        if (core_reset || !irq_ready || TrapM) irq_wait <= 0;
        else                                   irq_wait <= irq_wait + 1;
        if (irq_wait > max_irq_wait) max_irq_wait <= irq_wait;
    end
    a_irq_latency: assert property (@(posedge clk) disable iff (core_reset)
        irq_wait < MAX_IRQ_LATENCY)
        else $error("[TRAP CHECK] enabled interrupt pending for %0d cycles without being taken at %0t", irq_wait, $time);

    // ---------------------------------------------------------------- evidence counters
    integer n_traps = 0, n_irqs = 0, n_irq_arrive_bubble = 0, n_irq_arrive_stall = 0;
    reg     irq_ready_q = 1'b0;
    always @(posedge clk) begin
        irq_ready_q <= irq_ready & !core_reset;
        if (!core_reset) begin
            if (TrapM)              n_traps = n_traps + 1;
            if (TrapM & InterruptM) n_irqs  = n_irqs + 1;
            if (irq_ready && !irq_ready_q) begin       // interrupt became takeable this cycle
                if (!ValidM)     n_irq_arrive_bubble = n_irq_arrive_bubble + 1;
                else if (StallM) n_irq_arrive_stall  = n_irq_arrive_stall + 1;
            end
        end
    end

    final $display("[TRAP CHECK] traps %0d (interrupts %0d); interrupts that became pending on a bubble %0d, on a stall %0d; mret resumes checked %0d (bad %0d); longest interrupt latency %0d cycles",
                   n_traps, n_irqs, n_irq_arrive_bubble, n_irq_arrive_stall, n_resume_ok, n_resume_bad, max_irq_wait);

endmodule
