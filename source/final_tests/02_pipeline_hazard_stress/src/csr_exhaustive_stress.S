// =============================================================================
// Test: csr_exhaustive_stress.S
// Purpose: Exercise all 25 implemented CSRs across read/write/set/clear (reg &
//          imm), mcountinhibit gating, mcycle/minstret writes, and WARL writes
//          to mtvec[1:0] (2/3) and mstatus.MPP (F-2, F-3).
// =============================================================================

    .section .text.init
    .globl rvtest_entry_point
    .globl tohost

rvtest_entry_point:
    li   sp, 0x80007ff0

    // Keep global interrupts disabled while poking mie/mstatus/mtvec
    csrw mie, zero
    li   t0, 0x1800
    csrw mstatus, t0

    // -------------------------------------------------------------------------
    // 1. Read-only CSRs (read-only by encoding: csr[11:10] == 2'b11)
    // -------------------------------------------------------------------------
    csrr t0, mvendorid
    csrr t1, marchid
    csrr t2, mimpid
    csrr t3, mhartid
    bnez t3, fail_1

    csrr t0, cycle
    csrr t1, cycleh
    csrr t2, time
    csrr t3, timeh
    csrr t4, instret
    csrr t5, instreth
    // Immediate read form (csrrsi with uimm=0 does not write)
    csrrsi t0, cycle, 0

    // -------------------------------------------------------------------------
    // 2. Read/Write CSRs: Read, Write, Set, Clear (register & immediate)
    // -------------------------------------------------------------------------
    // mscratch (0x340): exercise all 8 x_op_imm bins + all 4 x_csr_op bins
    li   t1, 0xA5A50000
    csrw mscratch, t1
    csrr t0, mscratch
    bne  t0, t1, fail_2
    li   t2, 0x00001234
    csrs mscratch, t2
    csrc mscratch, t2
    csrrwi t0, mscratch, 0x15
    csrrsi t0, mscratch, 0x0A
    csrrci t0, mscratch, 0x0A
    csrrsi t0, mscratch, 0          // imm K_READ
    csrrci t0, mscratch, 0          // imm K_READ (clear with 0)
    li   t1, 0x15
    bne  t0, t1, fail_2

    // mepc (0x341)
    li   t1, 0x80001234
    csrw mepc, t1
    csrr t0, mepc
    bne  t0, t1, fail_2
    li   t2, 0x4
    csrs mepc, t2
    csrc mepc, t2

    // mcause (0x342)
    li   t1, 0x80000007
    csrw mcause, t1
    csrr t0, mcause
    bne  t0, t1, fail_2
    csrsi mcause, 0x1
    csrci mcause, 0x1

    // mtval (0x343)
    li   t1, 0x12345678
    csrw mtval, t1
    csrr t0, mtval
    bne  t0, t1, fail_2
    csrsi mtval, 0x3
    csrci mtval, 0x3

    // mstatus (0x300): keep MIE (bit 3) = 0; toggle MPIE (bit 7 = 0x80)
    li   t1, 0x1800
    csrw mstatus, t1
    li   t2, 0x80
    csrs mstatus, t2
    csrr t0, mstatus
    andi t0, t0, 0x80
    beqz t0, fail_2
    csrc mstatus, t2

    // misa (0x301): read-only-in-hardware RW-encoded CSR
    csrr t0, misa
    li   t1, 0x40000100
    csrw misa, t1
    csrs misa, t1
    csrc misa, t1

    // mie (0x304) and mip (0x344)
    li   t1, 0x888
    csrw mie, t1
    csrr t0, mie
    bne  t0, t1, fail_2
    csrs mie, t1
    csrc mie, t1
    csrr t0, mip
    li   t1, 0x888
    csrw mip, t1
    csrs mip, t1
    csrc mip, t1

    // mtvec (0x305)
    la   t1, dummy_vec
    csrw mtvec, t1
    csrr t0, mtvec
    csrsi mtvec, 1
    csrci mtvec, 1

    // mcounteren (0x306)
    li   t1, 0x7
    csrw mcounteren, t1
    csrr t0, mcounteren
    bne  t0, t1, fail_2
    csrsi mcounteren, 0x1
    csrci mcounteren, 0x1

    // mcountinhibit (0x320): gate CY (bit 0) and IR (bit 2)
    li   t1, 0x5
    csrw mcountinhibit, t1
    csrr t0, mcountinhibit
    andi t0, t0, 0x5
    li   t2, 0x5
    bne  t0, t2, fail_2
    csrr t3, mcycle
    csrr t4, minstret
    nop
    nop
    nop
    csrr t5, mcycle
    csrr t6, minstret
    bne  t3, t5, fail_3             // mcycle inhibited
    bne  t4, t6, fail_3             // minstret inhibited
    csrsi mcountinhibit, 0x2
    csrci mcountinhibit, 0x7        // un-inhibit counters

    // mcycle / mcycleh / minstret / minstreth (0xB00, 0xB80, 0xB02, 0xB82)
    li   t1, 0x100
    csrw mcycle, t1
    csrr t0, mcycle
    csrsi mcycle, 1
    csrci mcycle, 1

    li   t1, 0x2
    csrw mcycleh, t1
    csrr t0, mcycleh
    bne  t0, t1, fail_2
    csrsi mcycleh, 1
    csrci mcycleh, 1

    li   t1, 0x200
    csrw minstret, t1
    csrr t0, minstret
    csrsi minstret, 1
    csrci minstret, 1

    li   t1, 0x3
    csrw minstreth, t1
    csrr t0, minstreth
    bne  t0, t1, fail_2
    csrsi minstreth, 1
    csrci minstreth, 1

    // -------------------------------------------------------------------------
    // 3. WARL write attempts (cg_csr_warl: mtvec reserved MODE 2/3, mstatus.MPP)
    // -------------------------------------------------------------------------
    la   t1, dummy_vec
    ori  t2, t1, 2                  // mtvec MODE = 2 (reserved)
    csrw mtvec, t2
    ori  t2, t1, 3                  // mtvec MODE = 3 (reserved)
    csrw mtvec, t2
    csrw mtvec, t1                  // restore legal mode

    csrw mstatus, zero              // MPP = 00 (U-mode, illegal on M-only hart)
    li   t1, 0x1800
    csrw mstatus, t1                // restore MPP = 11

    // Pass
    li   a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
pass_loop:
    j    pass_loop

    .align 4
dummy_vec:
    mret

fail_1:
    li   a0, 601
    j    fail_exit
fail_2:
    li   a0, 602
    j    fail_exit
fail_3:
    li   a0, 603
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
