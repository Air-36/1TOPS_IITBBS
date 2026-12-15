// =============================================================================
// Test: interrupt_bubble_stress.S   (checklist 4.12, bug N8)
// Purpose: Timer interrupts that land on pipeline bubbles and stalls.
//   The loop below is full of bubbles: load-use stalls, CSR-use stalls, taken
//   branches, jal/jalr flushes. The CLINT timer is re-armed in the handler with a
//   delay that changes every time (20..51 cycles after the handler reads mtime), so
//   interrupts arrive at many different pipeline states.
//   Pass 1 runs the loop with interrupts, pass 2 runs the same loop with interrupts
//   off. The loop is not idempotent (it accumulates in a register and in memory), so
//   the two results match only if every interrupted instruction ran exactly once:
//   mepc must point at the interrupted instruction and mret must resume there.
//   The handler also checks mcause and that mepc lies in the program text (never 0).
//   Fail codes (tohost = code<<1 | 1):
//     401 wrong mcause   402 mepc outside the program text (N8: mepc = 0)
//     403 too few interrupts in pass 1   404 register result differs
//     405 memory result differs
// =============================================================================

    .section .text.init
    .globl rvtest_entry_point
    .globl tohost

.equ CLINT_MTIMECMP,  0x02004000
.equ CLINT_MTIMECMPH, 0x02004004
.equ CLINT_MTIME,     0x0200bff8
.equ LOOP_COUNT,      300
.equ MIN_IRQS,        40

rvtest_entry_point:
    li   sp, 0x80007ff0
    la   t0, trap_handler
    csrw mtvec, t0
    li   t0, 3
    csrw mscratch, t0          // the loop adds mscratch (CSR-use stall); handler never touches it
    li   s10, 0                // interrupt count
    li   s11, 0                // delay step for the next timer interrupt

    // ---------------- pass 1: with timer interrupts
    li   t1, CLINT_MTIMECMPH
    sw   zero, 0(t1)
    li   t1, CLINT_MTIME
    lw   t2, 0(t1)
    addi t2, t2, 50
    li   t1, CLINT_MTIMECMP
    sw   t2, 0(t1)
    li   t0, 0x80
    csrs mie, t0               // MTIE
    csrsi mstatus, 0x8         // MIE

    la   s0, acc_word
    li   t0, 0x11
    sw   t0, 0(s0)
    li   a3, 0x1234
    li   a2, LOOP_COUNT
    jal  ra, run_loop

    csrci mstatus, 0x8         // interrupts off
    li   t1, CLINT_MTIMECMPH
    li   t2, -1
    sw   t2, 0(t1)
    mv   s2, a3                // pass-1 register result
    lw   s3, 0(s0)             // pass-1 memory result
    li   t0, MIN_IRQS
    bltu s10, t0, fail_few

    // ---------------- pass 2: same loop, no interrupts
    li   t0, 0x11
    sw   t0, 0(s0)
    li   a3, 0x1234
    li   a2, LOOP_COUNT
    jal  ra, run_loop
    bne  a3, s2, fail_reg
    lw   t0, 0(s0)
    bne  t0, s3, fail_mem

    li   a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
pass_loop:
    j    pass_loop

// -----------------------------------------------------------------------------
// The bubble-rich, non-idempotent loop. Uses a2, a3, s0, t1-t4, s4 only.
// Returns with ret (jalr through s4, the saved return address).
// -----------------------------------------------------------------------------
    .align 4
run_loop:
    mv   s4, ra
loop_start:
    lw   t1, 0(s0)             // load
    add  t2, t1, a3            // load-use stall -> bubble
    sw   t2, 0(s0)             // memory accumulates
    csrr t3, mscratch
    add  a3, a3, t3            // CSR-use stall -> bubble
    andi t4, a3, 1
    beqz t4, skip              // data-dependent branch -> flush when taken
    addi a3, a3, 5
skip:
    jal  ra, leaf              // jump -> flush
    xor  a3, a3, t1
    addi a2, a2, -1
    bnez a2, loop_start        // taken branch -> flush
    mv   ra, s4
    ret
leaf:
    xori a3, a3, 0x55
    slli t4, a3, 3
    add  a3, a3, t4
    jalr x0, 0(ra)             // return -> flush
loop_end:

// -----------------------------------------------------------------------------
// Timer interrupt handler. Uses only t5, t6, s10, s11 (not used by the loop).
// -----------------------------------------------------------------------------
    .align 4
trap_handler:
    csrr t5, mcause
    li   t6, 0x80000007
    bne  t5, t6, fail_cause
    csrr t5, mepc              // interrupted instruction: anywhere in the program text
    la   t6, rvtest_entry_point // before the handler (never 0, never in the handler)
    bltu t5, t6, fail_mepc
    la   t6, loop_end
    bgeu t5, t6, fail_mepc
    addi s10, s10, 1
    // next interrupt: mtime + 20 + s11, s11 = (s11 + 7) mod 32
    addi s11, s11, 7
    andi s11, s11, 31
    li   t5, CLINT_MTIME
    lw   t6, 0(t5)
    add  t6, t6, s11
    addi t6, t6, 20
    li   t5, CLINT_MTIMECMP
    sw   t6, 0(t5)
    mret

fail_cause:
    li   a0, 401
    j    fail_exit
fail_mepc:
    li   a0, 402
    j    fail_exit
fail_few:
    li   a0, 403
    j    fail_exit
fail_reg:
    li   a0, 404
    j    fail_exit
fail_mem:
    li   a0, 405
    j    fail_exit

fail_exit:
    csrci mstatus, 0x8
    slli a0, a0, 1
    ori  a0, a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
fail_loop:
    j    fail_loop

    .section .tohost, "aw", @progbits
    .align 4
tohost:
    .word 0
    .word 0

    .section .data
    .align 4
acc_word:
    .word 0
    .word 0
