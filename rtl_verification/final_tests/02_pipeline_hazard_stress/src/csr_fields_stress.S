// =============================================================================
// Test: csr_fields_stress.S
// Purpose (functional coverage, core_cov section 12):
//   1. a write, set and clear of every read-only CSR (mvendorid, marchid, mimpid, mhartid,
//      cycle[h], time[h], instret[h] and an unimplemented read-only address, 0xC03) traps
//      as an illegal instruction (33 traps, mcause 2, mtval = the instruction)
//   2. fields by software: mstatus.MIE / MPIE set and cleared, each mie enable set and
//      cleared, reserved bits of mstatus / mie written (read back without them), mepc
//      written misaligned (reads back aligned), mtvec direct / vectored, misa and mip
//      written (ignored)
//   3. zero, all ones and another value written to every writable CSR
//   4. ordering: mtvec written right before an exception, mepc / mstatus written right
//      before mret
// Interrupts stay disabled (mie = 0 whenever mstatus.MIE can be 1). Findings F-2 / F-3 / F-9
// are reported once by core_cov (mtvec MODE 3, mstatus.MPP 0, mcountinhibit.TM).
// Failure codes 721..727.
// =============================================================================

    .section .text.init
    .globl rvtest_entry_point
    .globl tohost
rvtest_entry_point:
    la   t0, main
    jr   t0

    .text
main:
    li   sp, 0x80007FF0
    la   t0, trap_handler
    csrw mtvec, t0
    csrw mie, zero
    li   t0, 0x1800
    csrw mstatus, t0
    li   s4, 0                          // exceptions taken
    li   s6, 0                          // last mcause
    li   s7, 0                          // mtval mismatches

    // -------------------------------------------------------------------------
    // 1. read-only CSRs: write / set / clear trap (rs1 = t0 != 0, so set / clear write)
    // -------------------------------------------------------------------------
    li   t0, 1
    csrrw x0, mvendorid, t0
    csrrs x0, mvendorid, t0
    csrrc x0, mvendorid, t0
    csrrw x0, marchid, t0
    csrrs x0, marchid, t0
    csrrc x0, marchid, t0
    csrrw x0, mimpid, t0
    csrrs x0, mimpid, t0
    csrrc x0, mimpid, t0
    csrrw x0, mhartid, t0
    csrrs x0, mhartid, t0
    csrrc x0, mhartid, t0
    csrrw x0, cycle, t0
    csrrs x0, cycle, t0
    csrrc x0, cycle, t0
    csrrw x0, cycleh, t0
    csrrs x0, cycleh, t0
    csrrc x0, cycleh, t0
    csrrw x0, time, t0
    csrrs x0, time, t0
    csrrc x0, time, t0
    csrrw x0, timeh, t0
    csrrs x0, timeh, t0
    csrrc x0, timeh, t0
    csrrw x0, instret, t0
    csrrs x0, instret, t0
    csrrc x0, instret, t0
    csrrw x0, instreth, t0
    csrrs x0, instreth, t0
    csrrc x0, instreth, t0
    csrrw x0, 0xC03, t0
    csrrs x0, 0xC03, t0
    csrrc x0, 0xC03, t0
    li   t1, 33
    bne  s4, t1, fail_1
    li   t1, 2
    bne  s6, t1, fail_1
    bnez s7, fail_1

    // -------------------------------------------------------------------------
    // 2. fields
    // -------------------------------------------------------------------------
    csrsi mstatus, 8                    // MIE 0 -> 1 (mie = 0: no interrupt)
    csrci mstatus, 8                    // MIE 1 -> 0
    li   t0, 0x80
    csrs mstatus, t0                    // MPIE 0 -> 1
    csrc mstatus, t0                    // MPIE 1 -> 0
    li   t0, -1
    csrw mstatus, t0                    // reserved bits dropped
    csrr t1, mstatus
    li   t2, 0x1888
    bne  t1, t2, fail_2
    li   t0, 0x1800
    csrw mstatus, t0                    // MIE = 0 again
    csrsi mie, 8                        // MSIE
    csrci mie, 8
    li   t0, 0x80                       // MTIE
    csrs mie, t0
    csrc mie, t0
    li   t0, 0x800                      // MEIE
    csrs mie, t0
    csrc mie, t0
    li   t0, -1
    csrw mie, t0                        // reserved bits dropped
    csrr t1, mie
    li   t2, 0x888
    bne  t1, t2, fail_2
    csrw mie, zero
    li   t0, 0x80001237
    csrw mepc, t0                       // misaligned: reads back aligned
    csrr t1, mepc
    li   t2, 0x80001234
    bne  t1, t2, fail_2
    la   t0, trap_handler
    ori  t1, t0, 1
    csrw mtvec, t1                      // vectored
    csrw mtvec, t0                      // direct
    csrr t1, misa
    csrw misa, zero                     // ignored
    csrr t2, misa
    bne  t1, t2, fail_2
    li   t0, -1
    csrw mip, t0                        // ignored: mip reflects the interrupt inputs
    csrr t1, mip
    bnez t1, fail_2

    // -------------------------------------------------------------------------
    // 3. values: zero, all ones, other, written with csrw to every writable CSR
    //    (mtvec and mstatus restored at once; no trap can happen in between)
    // -------------------------------------------------------------------------
    li   t3, -1
    li   t4, 0x5A5A1234
    csrw mstatus, zero
    csrw mstatus, t3
    csrw mstatus, t4
    li   t0, 0x1800
    csrw mstatus, t0
    csrw mie, zero
    csrw mie, t3
    csrw mie, t4
    csrw mie, zero
    csrw mtvec, zero
    csrw mtvec, t3
    csrw mtvec, t4
    la   t0, trap_handler
    csrw mtvec, t0
    csrw mcounteren, zero
    csrw mcounteren, t3
    csrw mcounteren, t4
    csrw mcountinhibit, zero
    csrw mcountinhibit, t3
    csrw mcountinhibit, t4
    csrw mcountinhibit, zero
    csrw mscratch, zero
    csrw mscratch, t3
    csrw mscratch, t4
    csrw mepc, zero
    csrw mepc, t3
    csrw mepc, t4
    csrw mcause, zero
    csrw mcause, t3
    csrw mcause, t4
    csrw mtval, zero
    csrw mtval, t3
    csrw mtval, t4
    csrw mcycle, zero
    csrw mcycle, t3
    csrw mcycle, t4
    csrw mcycleh, zero
    csrw mcycleh, t3
    csrw mcycleh, t4
    csrw minstret, zero
    csrw minstret, t3
    csrw minstret, t4
    csrw minstreth, zero
    csrw minstreth, t3
    csrw minstreth, t4
    csrr t1, mscratch
    bne  t1, t4, fail_3
    csrr t1, mtval
    bne  t1, t4, fail_3

    // -------------------------------------------------------------------------
    // 4. ordering
    // -------------------------------------------------------------------------
    la   t0, trap_handler
    csrw mtvec, t0
    ecall                               // mtvec written by the previous instruction
    li   t1, 34
    bne  s4, t1, fail_4
    li   t1, 11
    bne  s6, t1, fail_4
    la   t0, after_mret1
    csrw mepc, t0
    li   t1, 0x1800
    csrw mstatus, t1
    mret                                // mstatus written by the previous instruction
    j    fail_4
after_mret1:
    li   t1, 0x1800
    csrw mstatus, t1
    la   t0, after_mret2
    csrw mepc, t0
    mret                                // mepc written by the previous instruction
    j    fail_4
after_mret2:
    csrr t1, mstatus
    andi t1, t1, 8
    bnez t1, fail_4                     // MIE = MPIE = 0

    // pass
    li   a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
pass_loop:
    j    pass_loop

    // exception handler (no interrupt is expected): record mcause, check mtval for
    // illegal instructions, skip the instruction
    .align 2
trap_handler:
    csrr t5, mcause
    mv   s6, t5
    bltz t5, fail_5
    li   t6, 2
    bne  t5, t6, th_skip
    csrr t5, mepc
    lw   t6, 0(t5)                      // the trapping instruction
    csrr t5, mtval
    beq  t5, t6, th_skip
    addi s7, s7, 1
th_skip:
    csrr t5, mepc
    addi t5, t5, 4
    csrw mepc, t5
    addi s4, s4, 1
    mret

fail_1:
    li   a0, 721
    j    fail_exit
fail_2:
    li   a0, 722
    j    fail_exit
fail_3:
    li   a0, 723
    j    fail_exit
fail_4:
    li   a0, 724
    j    fail_exit
fail_5:
    li   a0, 725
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
