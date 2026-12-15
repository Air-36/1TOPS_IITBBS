// =============================================================================
// Test: zicntr_stress.S
// Purpose (functional coverage, core_cov section 11 "core_counters"; Zicntr behaviour):
//   1. every counter read while counting; minstret counts exactly the retired instructions
//   2. mcountinhibit CY / IR freeze mcycle / minstret (reads while inhibited)
//   3. mcycle written near 2^32: counts on from the written value and carries into mcycleh
//   4. minstret written near 2^32: same, exact value checked
//   5. time / timeh read the CLINT mtime (bus read compared), timeh across a carry
//   6. a trapped instruction (ecall) is not counted, a load held by APB wait states is
//      counted once (exact deltas)
// core_cov checks mcycle / minstret every cycle against a reference and every counter
// read against the counter. Failure codes 711..716.
// =============================================================================

    .section .text.init
    .globl rvtest_entry_point
    .globl tohost
rvtest_entry_point:
    la   t0, main
    jr   t0

.equ CLINT_MTIME, 0x0200BFF8

    .text
main:
    li   sp, 0x80007FF0
    la   t0, trap_handler
    csrw mtvec, t0
    csrw mie, zero
    li   t0, 0x1800
    csrw mstatus, t0
    csrwi mcountinhibit, 0
    li   s4, 0                          // exceptions taken

    // -------------------------------------------------------------------------
    // 1. counters running
    // -------------------------------------------------------------------------
    csrr a0, cycle
    csrr a1, mcycle
    csrr a2, cycleh
    csrr a3, mcycleh
    csrr a4, instret
    csrr a5, minstret
    csrr a6, instreth
    csrr a7, minstreth
    bgeu a0, a1, fail_1                 // mcycle read later is larger
    bgeu a4, a5, fail_1                 // minstret read later is larger
    csrr t1, minstret
    nop
    nop
    nop
    nop
    nop
    csrr t2, minstret
    sub  t2, t2, t1
    li   t3, 6                          // the first csrr + 5 nops
    bne  t2, t3, fail_1

    // -------------------------------------------------------------------------
    // 2. inhibited (CY = bit 0, IR = bit 2)
    // -------------------------------------------------------------------------
    csrwi mcountinhibit, 5
    csrr t1, mcycle
    csrr t2, minstret
    nop
    nop
    nop
    csrr t3, mcycle
    csrr t4, minstret
    csrr a0, cycle
    csrr a1, instret
    bne  t1, t3, fail_2
    bne  t2, t4, fail_2
    bne  t1, a0, fail_2
    bne  t2, a1, fail_2
    csrwi mcountinhibit, 0

    // -------------------------------------------------------------------------
    // 3. mcycle = 0x0000_0000_FFFF_FFE8: counts on and carries
    // -------------------------------------------------------------------------
    csrw mcycleh, zero
    li   t0, -24
    csrw mcycle, t0
    csrr a0, mcycleh
    bnez a0, fail_3
    li   t1, 200
cy_wait:
    csrr a1, mcycleh
    bnez a1, cy_done
    addi t1, t1, -1
    bnez t1, cy_wait
    j    fail_3
cy_done:
    li   t2, 1
    bne  a1, t2, fail_3
    csrr a2, cycle
    li   t3, 2000
    bgeu a2, t3, fail_3                 // low word restarted from 0 just now

    // -------------------------------------------------------------------------
    // 4. minstret = 0x0000_0000_FFFF_FFF8: 12 retired instructions later it is 0x1_0000_0004
    // -------------------------------------------------------------------------
    csrw minstreth, zero
    li   t0, -8
    csrw minstret, t0                   // the write wins: this csrw is not counted
    csrr a0, minstreth                  // 0  (reads 0xFFFF_FFF8 + 0 retired)
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    csrr a1, minstreth                  // 1  (11 retired since the write)
    csrr a2, minstret                   // 4  (12 retired since the write)
    bnez a0, fail_4
    li   t2, 1
    bne  a1, t2, fail_4
    li   t2, 4
    bne  a2, t2, fail_4

    // -------------------------------------------------------------------------
    // 5. time / timeh
    // -------------------------------------------------------------------------
    li   s0, CLINT_MTIME
    lw   t1, 0(s0)                      // mtime[31:0] over the bus
    csrr t2, time                       // read afterwards: not smaller, and close
    bltu t2, t1, fail_5
    sub  t3, t2, t1
    li   t4, 256
    bgeu t3, t4, fail_5
    sw   zero, 4(s0)                    // mtime = 0x0000_0000_FFFF_FFC0
    li   t0, -64
    sw   t0, 0(s0)
    csrr a0, timeh
    bnez a0, fail_5
    li   t1, 400
tm_wait:
    csrr a1, timeh
    bnez a1, tm_done
    addi t1, t1, -1
    bnez t1, tm_wait
    j    fail_5
tm_done:
    li   t2, 1
    bne  a1, t2, fail_5

    // -------------------------------------------------------------------------
    // 6. trapped instruction not counted; held load counted once
    // -------------------------------------------------------------------------
    csrr t1, minstret
    ecall                               // not counted; the handler retires 5 instructions
    csrr t2, minstret
    sub  t2, t2, t1
    li   t3, 6                          // the first csrr + 5 handler instructions
    bne  t2, t3, fail_6
    li   t0, 1
    bne  s4, t0, fail_6
    csrr t1, minstret
    lw   t3, 0(s0)                      // CLINT: APB wait states hold it in M
    csrr t2, minstret
    sub  t2, t2, t1
    li   t3, 2
    bne  t2, t3, fail_6

    // pass
    li   a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
pass_loop:
    j    pass_loop

    // exception handler: exactly 5 instructions (counted by test 6)
    .align 2
trap_handler:
    csrr t5, mepc
    addi t5, t5, 4
    csrw mepc, t5
    addi s4, s4, 1
    mret

fail_1:
    li   a0, 711
    j    fail_exit
fail_2:
    li   a0, 712
    j    fail_exit
fail_3:
    li   a0, 713
    j    fail_exit
fail_4:
    li   a0, 714
    j    fail_exit
fail_5:
    li   a0, 715
    j    fail_exit
fail_6:
    li   a0, 716
fail_exit:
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
