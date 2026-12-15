// =============================================================================
// Test: trap_corner_stress.S
// Purpose (functional coverage, core_cov sections 12 and 13, cg_int "WFI x cause"):
//   1. FENCE.I with self-modifying code: a store rewrites the next instruction, fence.i,
//      the new instruction runs (twice, two encodings)
//   2. an interrupt (MSI) taken on an instruction that raises an exception itself: ecall,
//      ebreak, illegal, misaligned load, misaligned store, misaligned jalr target. The
//      interrupt wins; after mret the instruction runs again and takes its exception.
//      The same on a CSR write (csrw mscratch): the cancelled write must not happen
//      (core_cov checks), the re-executed one does (checked here)
//   3. MSI, MTI and MEI (GPIO HIGH level -> PLIC source 2) each taken on a WFI
//   4. ordering: an interrupt taken right after the csrw / csrs that enables it (mstatus
//      in every case of 2 and 3, mie here) and right after a csrw mtvec (timer fires inside
//      a run of csrw mtvec)
// The interrupt is made pending first, then enabled by "csrsi mstatus, 8": it is taken on
// the very next instruction in program order, whatever the stalls (suite-02 5.6 sweep).
// Failure codes 731..739.
// =============================================================================

    .section .text.init
    .globl rvtest_entry_point
    .globl tohost
rvtest_entry_point:
    la   t0, main
    jr   t0

.equ CLINT_MSIP,      0x02000000
.equ CLINT_MTIMECMP,  0x02004000
.equ CLINT_MTIMECMPH, 0x02004004
.equ CLINT_MTIME,     0x0200BFF8
.equ GPIO_INPUT_EN,   0x10060004
.equ GPIO_HIGH_IE,    0x10060028
.equ PLIC_ENABLE,     0x0C002000
.equ PLIC_CLAIM,      0x0C200004

    .text
main:
    li   sp, 0x80007FF0
    la   t0, trap_handler
    csrw mtvec, t0
    csrw mie, zero
    li   t0, 0x1800
    csrw mstatus, t0
    li   s4, 0                          // exceptions taken
    li   s5, 0                          // interrupts taken
    li   s9, 0                          // last exception cause
    li   s10, 0                         // last interrupt cause
    li   s0, CLINT_MSIP
    li   s1, 0x80014000                 // DRAM base (misaligned accesses)
    li   t0, CLINT_MTIMECMPH            // timer disarmed
    li   t1, -1
    sw   t1, 0(t0)

    // -------------------------------------------------------------------------
    // 1. FENCE.I: rewrite the next instruction, run it
    // -------------------------------------------------------------------------
    la   t0, smc_slot1
    li   t1, 0x05500593                 // addi a1, x0, 0x55
    sw   t1, 0(t0)
    fence.i
smc_slot1:
    addi a1, x0, 0x11                   // replaced before it runs
    li   t2, 0x55
    bne  a1, t2, fail_1
    la   t0, smc_slot2
    li   t1, 0x06600613                 // addi a2, x0, 0x66
    sw   t1, 0(t0)
    fence.i
smc_slot2:
    addi a2, x0, 0x22                   // replaced before it runs
    li   t2, 0x66
    bne  a2, t2, fail_1

    // -------------------------------------------------------------------------
    // 2. MSI on an instruction that raises an exception (and on a CSR write)
    // -------------------------------------------------------------------------
    // ecall
    li   t0, 1
    sw   t0, 0(s0)                      // MSIP = 1
    lw   t0, 0(s0)
    csrsi mie, 8
    csrsi mstatus, 8                    // interrupt taken on the next instruction
    ecall
    csrci mstatus, 8
    li   t1, 1
    bne  s5, t1, fail_2
    li   t1, 1
    bne  s4, t1, fail_2
    li   t1, 11
    bne  s9, t1, fail_2
    li   t1, 3
    bne  s10, t1, fail_2
    // ebreak
    li   t0, 1
    sw   t0, 0(s0)                      // MSIP = 1
    lw   t0, 0(s0)
    csrsi mie, 8
    csrsi mstatus, 8                    // interrupt taken on the next instruction
    ebreak
    csrci mstatus, 8
    li   t1, 2
    bne  s5, t1, fail_2
    li   t1, 2
    bne  s4, t1, fail_2
    li   t1, 3
    bne  s9, t1, fail_2
    li   t1, 3
    bne  s10, t1, fail_2
    // illegal
    li   t0, 1
    sw   t0, 0(s0)                      // MSIP = 1
    lw   t0, 0(s0)
    csrsi mie, 8
    csrsi mstatus, 8                    // interrupt taken on the next instruction
    .word 0x00000000
    csrci mstatus, 8
    li   t1, 3
    bne  s5, t1, fail_2
    li   t1, 3
    bne  s4, t1, fail_2
    li   t1, 2
    bne  s9, t1, fail_2
    li   t1, 3
    bne  s10, t1, fail_2
    // misaligned load
    li   t0, 1
    sw   t0, 0(s0)                      // MSIP = 1
    lw   t0, 0(s0)
    csrsi mie, 8
    csrsi mstatus, 8                    // interrupt taken on the next instruction
    lw   t2, 1(s1)
    csrci mstatus, 8
    li   t1, 4
    bne  s5, t1, fail_2
    li   t1, 4
    bne  s4, t1, fail_2
    li   t1, 4
    bne  s9, t1, fail_2
    li   t1, 3
    bne  s10, t1, fail_2
    // misaligned store
    li   t0, 1
    sw   t0, 0(s0)                      // MSIP = 1
    lw   t0, 0(s0)
    csrsi mie, 8
    csrsi mstatus, 8                    // interrupt taken on the next instruction
    sw   t2, 1(s1)
    csrci mstatus, 8
    li   t1, 5
    bne  s5, t1, fail_2
    li   t1, 5
    bne  s4, t1, fail_2
    li   t1, 6
    bne  s9, t1, fail_2
    li   t1, 3
    bne  s10, t1, fail_2
    // misaligned jalr target (target = jx_after + 2)
    la   t4, jx_after
    li   t0, 1
    sw   t0, 0(s0)                      // MSIP = 1
    lw   t0, 0(s0)
    csrsi mie, 8
    csrsi mstatus, 8
    jalr x0, 2(t4)
jx_after:
    csrci mstatus, 8
    li   t1, 6
    bne  s5, t1, fail_2
    li   t1, 6
    bne  s4, t1, fail_2
    li   t1, 0
    bne  s9, t1, fail_2
    // CSR write: cancelled by the interrupt, done when re-executed
    csrw mscratch, zero
    li   t3, 0x1234ABCD
    li   t0, 1
    sw   t0, 0(s0)                      // MSIP = 1
    lw   t0, 0(s0)
    csrsi mie, 8
    csrsi mstatus, 8
    csrw mscratch, t3
    csrr t2, mscratch
    bne  t2, t3, fail_2
    csrci mstatus, 8
    li   t1, 7
    bne  s5, t1, fail_2
    li   t1, 6
    bne  s4, t1, fail_2
    csrci mie, 8

    // -------------------------------------------------------------------------
    // 3. each interrupt cause taken on a WFI
    // -------------------------------------------------------------------------
    // MSI
    li   t0, 1
    sw   t0, 0(s0)                      // MSIP = 1
    lw   t0, 0(s0)
    csrsi mie, 8
    csrsi mstatus, 8
    wfi
    csrci mstatus, 8
    li   t1, 8
    bne  s5, t1, fail_3
    li   t1, 6
    bne  s4, t1, fail_3
    li   t1, 3
    bne  s10, t1, fail_3
    csrci mie, 8
    // MTI: mtimecmp = 0
    li   t0, CLINT_MTIMECMPH
    sw   zero, 0(t0)
    li   t0, CLINT_MTIMECMP
    sw   zero, 0(t0)
    lw   t0, 0(t0)
    li   t0, 0x80
    csrs mie, t0
    csrsi mstatus, 8
    wfi
    csrci mstatus, 8
    li   t1, 9
    bne  s5, t1, fail_3
    li   t1, 6
    bne  s4, t1, fail_3
    li   t1, 7
    bne  s10, t1, fail_3
    li   t0, 0x80
    csrc mie, t0
    // MEI: GPIO pin 1 (GPIOIN bit 1 is 1 in the suite-02 bench) HIGH level -> PLIC source 2
    li   t0, GPIO_INPUT_EN
    li   t1, 2
    sw   t1, 0(t0)
    li   t0, GPIO_HIGH_IE
    sw   t1, 0(t0)
    li   t0, PLIC_ENABLE
    li   t1, 4
    sw   t1, 0(t0)
    li   t0, PLIC_CLAIM
    li   t2, 50
mei_wait:
    lw   t1, 0(t0)                      // claim ID 2 once GPIO -> PLIC -> MExtInt is up
    addi t2, t2, -1
    beqz t2, fail_3
    li   t3, 2
    bne  t1, t3, mei_wait
    csrr t1, mip
    li   t3, 0x800
    and  t1, t1, t3
    beqz t1, mei_wait
    li   t0, 0x800
    csrs mie, t0
    csrsi mstatus, 8
    wfi
    csrci mstatus, 8
    li   t1, 10
    bne  s5, t1, fail_3
    li   t1, 6
    bne  s4, t1, fail_3
    li   t1, 11
    bne  s10, t1, fail_3
    li   t0, 0x800
    csrc mie, t0

    // -------------------------------------------------------------------------
    // 4. ordering: interrupt right after the csrs mie that enables it ...
    // -------------------------------------------------------------------------
    csrsi mstatus, 8                    // MIE = 1, nothing enabled
    li   t0, 1
    sw   t0, 0(s0)                      // MSIP = 1
    lw   t0, 0(s0)
    csrsi mie, 8                        // interrupt taken on the next instruction
    nop
    csrci mstatus, 8
    li   t1, 11
    bne  s5, t1, fail_4
    li   t1, 6
    bne  s4, t1, fail_4
    csrci mie, 8
    // ... and right after a csrw mtvec: the timer fires inside a run of csrw mtvec
    la   t0, trap_handler
    li   t1, 0x80
    csrs mie, t1
    csrsi mstatus, 8
    li   t6, CLINT_MTIME
    lw   t2, 0(t6)
    addi t2, t2, 40
    li   t6, CLINT_MTIMECMP
    sw   t2, 0(t6)                      // mtimecmp = {0xFFFF_FFFF, mtime + 40}
    li   t6, CLINT_MTIMECMPH
    sw   zero, 0(t6)                    // mtimecmp = {0, mtime + 40}: fires in ~40 cycles
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    csrw mtvec, t0
    li   t1, 0x80
    csrc mie, t1
    csrci mstatus, 8
    li   t1, 12
    bne  s5, t1, fail_4
    li   t1, 6
    bne  s4, t1, fail_4
    li   t1, 7
    bne  s10, t1, fail_4

    // pass
    li   a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
pass_loop:
    j    pass_loop

    // -------------------------------------------------------------------------
    // trap handler (direct mode): exceptions skip the instruction; interrupts clear
    // their source and return to the interrupted instruction
    // -------------------------------------------------------------------------
    .align 2
trap_handler:
    csrr t5, mcause
    bltz t5, th_irq
    addi s4, s4, 1
    mv   s9, t5
    csrr t5, mepc
    addi t5, t5, 4
    csrw mepc, t5
    mret
th_irq:
    addi s5, s5, 1
    andi t5, t5, 31
    mv   s10, t5
    li   t6, 3
    beq  t5, t6, th_msi
    li   t6, 7
    beq  t5, t6, th_mti
    li   t6, 11
    beq  t5, t6, th_mei
    j    fail_5
th_msi:
    li   t6, CLINT_MSIP
    sw   zero, 0(t6)
    lw   t6, 0(t6)
    mret
th_mti:
    li   t6, CLINT_MTIMECMPH
    li   t5, -1
    sw   t5, 0(t6)
    lw   t6, 0(t6)
    mret
th_mei:
    li   t6, GPIO_HIGH_IE
    sw   zero, 0(t6)
    lw   t6, 0(t6)
    li   t6, PLIC_CLAIM                 // MExtInt is registered in the PLIC: let it fall
    lw   t5, 0(t6)
    lw   t5, 0(t6)
    mret

fail_1:
    li   a0, 731
    j    fail_exit
fail_2:
    li   a0, 732
    j    fail_exit
fail_3:
    li   a0, 733
    j    fail_exit
fail_4:
    li   a0, 734
    j    fail_exit
fail_5:
    li   a0, 735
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
