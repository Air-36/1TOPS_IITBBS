// =============================================================================
// Test: trap_vectored_nested_stress.S
// Purpose: Cover remaining core trap / interrupt bins:
//   - Vectored interrupts (mtvec[1:0] == 1) for MSI (cause 3) & MTI (cause 7)
//   - Exceptions in vectored mode (causes 0, 2, 3, 4, 6, 11 jump to BASE)
//   - Simultaneous pending interrupts (MSI + MTI -> MSI wins by priority)
//   - Nested interrupt (MSI preempting MTI handler after re-enabling MIE)
//   - Nested exception (exception inside an ecall handler before mret)
//   - Interrupts landing on FENCE, WFI, MRET, branch, load, store
// =============================================================================

    .section .text.init
    .globl rvtest_entry_point
    .globl tohost

.equ CLINT_MSIP,      0x02000000
.equ CLINT_MTIMECMP,  0x02004000
.equ CLINT_MTIMECMPH, 0x02004004
.equ CLINT_MTIME,     0x0200BFF8

rvtest_entry_point:
    li   sp, 0x80007FF0
    li   s0, CLINT_MSIP
    li   s1, CLINT_MTIMECMP
    li   s2, CLINT_MTIMECMPH
    li   s3, CLINT_MTIME
    // Initialize all saved registers used by trap handlers (reg_file starts at X)
    li   s4, 0
    li   s5, 0
    li   s6, 0
    li   s7, 0
    li   s8, 0
    li   s9, 0
    li   s10, 0
    li   s11, 0

    // Disarm CLINT interrupts
    sw   zero, 0(s0)
    li   t0, -1
    sw   t0, 0(s2)

    // Install vectored trap table (mtvec = vec_table | 1)
    la   t0, vec_table
    ori  t0, t0, 1
    csrw mtvec, t0

    // -------------------------------------------------------------------------
    // 1. Exceptions in vectored mode (causes 0, 2, 3, 4, 6, 11 -> must hit BASE)
    // -------------------------------------------------------------------------
    li   s4, 0                      // exc count
    li   s5, 11                     // expected cause: ecall
    ecall
    li   s5, 3                      // ebreak
    ebreak
    li   s5, 2                      // illegal instruction
    .word 0x00000000
    li   s5, 0                      // misaligned jalr target (bit 1 = 1)
    la   t0, after_misal_j
    ori  t0, t0, 2
    jalr x0, 0(t0)
after_misal_j:
    li   s5, 4                      // misaligned load
    li   t1, 0x80010001
    lw   t2, 0(t1)
    li   s5, 6                      // misaligned store
    sw   t2, 0(t1)
    li   t0, 6
    bne  s4, t0, fail_1

    // -------------------------------------------------------------------------
    // 2. Nested exception: ecall handler triggers an inner ebreak
    // -------------------------------------------------------------------------
    li   s6, 1                      // enable nested ebreak on outer ecall
    li   s5, 11
    ecall
    li   t0, 8                      // 6 + outer ecall + inner ebreak
    bne  s4, t0, fail_2
    li   s6, 0

    // -------------------------------------------------------------------------
    // 3. Vectored MSI (cause 3) and MTI (cause 7), plus nested MSI inside MTI
    // -------------------------------------------------------------------------
    li   s7, 0                      // msi count
    li   s8, 0                      // mti count
    li   s9, 1                      // ask MTI handler to nest an MSI
    li   t0, 0x88                   // MTIE (bit 7) | MSIE (bit 3)
    csrw mie, t0

    // Arm MTI 20 cycles ahead
    sw   zero, 0(s2)
    lw   t0, 0(s3)
    addi t0, t0, 20
    sw   t0, 0(s1)
    csrsi mstatus, 0x8              // MIE = 1

    li   a0, 500
wait_nested:
    bnez s7, got_nested
    addi a0, a0, -1
    bnez a0, wait_nested
    j    fail_3
got_nested:
    beqz s8, fail_3
    csrci mstatus, 0x8
    li   s9, 0

    // -------------------------------------------------------------------------
    // 4. Simultaneous MSI + MTI pending while MIE=0 (msi_mti -> MSI wins first)
    // -------------------------------------------------------------------------
    li   s7, 0
    li   s8, 0
    li   s10, 0                     // first-cause tracker
    sw   zero, 0(s2)
    sw   zero, 0(s1)                // MTIMECMP = 0 -> MTI pending now
    li   t0, 1
    sw   t0, 0(s0)                  // MSIP = 1 -> MSI pending now
    nop
    nop
    nop
    csrsi mstatus, 0x8              // enable MIE: both pending, MSI (3) must win
    li   a0, 200
wait_both:
    bnez s8, got_both
    addi a0, a0, -1
    bnez a0, wait_both
    j    fail_4
got_both:
    li   t0, 3
    bne  s10, t0, fail_4            // verify MSI won priority first
    csrci mstatus, 0x8

    // -------------------------------------------------------------------------
    // 5. MSI landing on FENCE, WFI, MRET, branch, load, store, CSR, jump
    //    Use zero-branch inline sequences (0..2 nops + repeated target insns) so
    //    MSI reliably lands on the target instructions rather than a loop branch.
    // -------------------------------------------------------------------------
    la   a2, msi_sweep_data
    li   t0, 1

    // Pass A: MSI on FENCE
    csrsi mstatus, 0x8
    sw   t0, 0(s0)
    fence; fence; fence; fence; fence; fence; fence; fence
    csrci mstatus, 0x8
    sw   zero, 0(s0)

    // Pass B: MSI on WFI
    csrsi mstatus, 0x8
    sw   t0, 0(s0)
    .word 0x10500073; .word 0x10500073; .word 0x10500073; .word 0x10500073
    .word 0x10500073; .word 0x10500073; .word 0x10500073; .word 0x10500073
    csrci mstatus, 0x8
    sw   zero, 0(s0)

    // Pass C: MSI on MRET (vary delay by 0..3 nops across iterations)
    la   s11, mret_tgt1
    csrw mepc, s11
    li   t1, 0x1888
    csrw mstatus, t1
    sw   t0, 0(s0)
    nop
    nop
    mret
mret_tgt1:
    csrci mstatus, 0x8
    li   s11, 0
    sw   zero, 0(s0)

    la   s11, mret_tgt2
    csrw mepc, s11
    csrw mstatus, t1
    sw   t0, 0(s0)
    mret
mret_tgt2:
    csrci mstatus, 0x8
    li   s11, 0
    sw   zero, 0(s0)

    // Pass D: MSI on load, store, csr, branch, jump
    csrsi mstatus, 0x8
    sw   t0, 0(s0)
    lw   t2, 0(a2); lw t2, 0(a2); lw t2, 0(a2); lw t2, 0(a2); lw t2, 0(a2); lw t2, 0(a2)
    csrci mstatus, 0x8
    sw   zero, 0(s0)

    csrsi mstatus, 0x8
    sw   t0, 0(s0)
    sw   t2, 4(a2); sw t2, 4(a2); sw t2, 4(a2); sw t2, 4(a2); sw t2, 4(a2); sw t2, 4(a2)
    csrci mstatus, 0x8
    sw   zero, 0(s0)

    csrsi mstatus, 0x8
    sw   t0, 0(s0)
    csrr t2, mscratch; csrr t2, mscratch; csrr t2, mscratch; csrr t2, mscratch; csrr t2, mscratch
    csrci mstatus, 0x8
    sw   zero, 0(s0)

    csrsi mstatus, 0x8
    sw   t0, 0(s0)
    beq  zero, zero, br_1
br_1: beq zero, zero, br_2
br_2: beq zero, zero, br_3
br_3: beq zero, zero, br_4
br_4: beq zero, zero, br_5
br_5:
    csrci mstatus, 0x8
    sw   zero, 0(s0)

    csrsi mstatus, 0x8
    sw   t0, 0(s0)
    jal  zero, j_1
j_1: jal zero, j_2
j_2: jal zero, j_3
j_3: jal zero, j_4
j_4: jal zero, j_5
j_5:
    csrci mstatus, 0x8
    sw   zero, 0(s0)

    // Done!
    li   a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
pass_loop:
    j    pass_loop

// -----------------------------------------------------------------------------
// Vectored trap table (aligned to 64 bytes; slot 0 = exceptions, 3 = MSI, 7 = MTI)
// -----------------------------------------------------------------------------
    .align 6
vec_table:
    j    exc_handler                // 0: all exceptions
    j    unexpected_trap            // 1
    j    unexpected_trap            // 2
    j    msi_handler                // 3: MSI
    j    unexpected_trap            // 4
    j    unexpected_trap            // 5
    j    unexpected_trap            // 6
    j    mti_handler                // 7: MTI
    j    unexpected_trap            // 8
    j    unexpected_trap            // 9
    j    unexpected_trap            // 10
    j    unexpected_trap            // 11

    .align 4
exc_handler:
    csrr t0, mcause
    bne  t0, s5, fail_exc
    addi s4, s4, 1
    // Check if outer ecall wants a nested ebreak before mret
    beqz s6, exc_ret
    li   t1, 11
    bne  t0, t1, exc_ret
    // Save outer mepc in a4, trigger nested ebreak with s5=3
    csrr a4, mepc
    li   s6, 0
    li   s5, 3
    ebreak
    addi a4, a4, 4
    csrw mepc, a4
    mret
exc_ret:
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret

    .align 4
msi_handler:
    csrr t0, mcause
    li   t1, 0x80000003
    bne  t0, t1, fail_irq
    bnez s10, 1f
    li   s10, 3
1:
    sw   zero, 0(s0)                // clear MSIP
    addi s7, s7, 1
    beqz s11, 2f
    csrw mepc, s11                  // Pass C: avoid re-executing MRET with overwritten mepc
2:
    mret

    .align 4
mti_handler:
    csrr t0, mcause
    li   t1, 0x80000007
    bne  t0, t1, fail_irq
    bnez s10, 1f
    li   s10, 7
1:
    li   t0, -1
    sw   t0, 0(s2)                  // clear MTI
    addi s8, s8, 1
    beqz s9, mti_done
    // Save mepc/mstatus across nested MSI
    csrr a4, mepc
    csrr a5, mstatus
    li   s9, 0
    li   t0, 1
    sw   t0, 0(s0)                  // trigger MSI
    csrsi mstatus, 0x8              // re-enable MIE -> nested MSI fires here!
    nop
    nop
    nop
    nop
    csrci mstatus, 0x8
    csrw mepc, a4
    csrw mstatus, a5
mti_done:
    mret

unexpected_trap:
    li   a0, 909
    j    fail_exit
fail_1:
    li   a0, 901
    j    fail_exit
fail_2:
    li   a0, 902
    j    fail_exit
fail_3:
    li   a0, 903
    j    fail_exit
fail_4:
    li   a0, 904
    j    fail_exit
fail_exc:
    li   a0, 905
    j    fail_exit
fail_irq:
    li   a0, 906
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

    .section .data
    .align 4
msi_sweep_data:
    .word 0x11223344
    .word 0
