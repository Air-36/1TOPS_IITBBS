// =============================================================================
// Test: hazard_forwarding_stress.S
// Purpose: Signal-level verification of all data hazard and forwarding paths:
//          1. EX -> EX Forwarding (rs1 and rs2)
//          2. MEM -> EX Forwarding (rs1 and rs2)
//          3. Load-Use Hazard Stall (1 cycle bubble + forward)
//          4. Load-to-Store Forwarding
//          5. Deep Dependency Chains (3-stage cumulative accumulation)
//          6. WAR, 7. WAW (incl. older load), 8. WB->ID distance 3,
//          9. CSR-use stall (distance 1/2, CSR as store data),
//          10. store->load->store through RAM, 11. load-use into branches and
//          back-to-back LSU accesses to both RAMs (checklist 4.13)
// =============================================================================

    .section .text.init
    .globl rvtest_entry_point
    .globl tohost

rvtest_entry_point:
    li sp, 0x80007ff0

    // -------------------------------------------------------------------------
    // Test 1: EX -> EX Forwarding on rs1 and rs2
    // -------------------------------------------------------------------------
    li a0, 10
    li a1, 20
    add a2, a0, a1       // a2 = 30 (computed in EX stage)
    add a3, a2, a2       // a3 = 30 + 30 = 60 (requires EX->EX on both rs1 and rs2!)
    li t0, 60
    bne a3, t0, fail_1

    // -------------------------------------------------------------------------
    // Test 2: MEM -> EX Forwarding on rs1 and rs2
    // -------------------------------------------------------------------------
    li a0, 5
    li a1, 15
    add a2, a0, a1       // a2 = 20
    nop                  // puts a2 into MEM stage
    add a3, a2, a2       // requires MEM->EX on both rs1 and rs2
    li t0, 40
    bne a3, t0, fail_2

    // -------------------------------------------------------------------------
    // Test 3: Cumulative 3-stage dependency chain
    // -------------------------------------------------------------------------
    li t1, 1
    add t1, t1, t1       // 2
    add t1, t1, t1       // 4
    add t1, t1, t1       // 8
    add t1, t1, t1       // 16
    add t1, t1, t1       // 32
    li t0, 32
    bne t1, t0, fail_3

    // -------------------------------------------------------------------------
    // Test 4: Load-Use Hazard (Stall 1 cycle + Forward)
    // -------------------------------------------------------------------------
    la s0, scratchpad
    li t2, 0x12345678
    sw t2, 0(s0)
    lw t3, 0(s0)         // Load into t3
    addi t4, t3, 1       // IMMEDIATELY uses t3: MUST trigger load-use stall!
    li t0, 0x12345679
    bne t4, t0, fail_4

    // -------------------------------------------------------------------------
    // Test 5: Load-to-Store Forwarding (Store immediately uses Load output)
    // -------------------------------------------------------------------------
    lw t5, 0(s0)
    sw t5, 4(s0)         // Store uses t5 from MEM stage
    lw t6, 4(s0)
    bne t6, t2, fail_5

    // -------------------------------------------------------------------------
    // Test 6: WAR - a later write to a source register must not change an
    //         earlier instruction's operand
    // -------------------------------------------------------------------------
    li   a0, 7
    li   a1, 9
    add  a2, a0, a1          // reads a1 = 9
    li   a1, 100             // writes a1 immediately after the read
    li   t0, 16
    bne  a2, t0, fail_6
    li   t0, 100
    bne  a1, t0, fail_6

    // -------------------------------------------------------------------------
    // Test 7: WAW - back-to-back writes to one register, the youngest wins
    //         (forwarding must pick M over W), also when the older write is a load
    // -------------------------------------------------------------------------
    li   a4, 1
    addi a4, zero, 2
    addi a4, zero, 3
    add  a5, a4, a4          // must see 3 (M stage), not 2 (W stage)
    li   t0, 6
    bne  a5, t0, fail_7
    lw   a4, 0(s0)           // a4 = 0x12345678 (load, older)
    addi a4, zero, 9         // younger ALU write to the same register
    add  a5, a4, zero        // must see 9
    li   t0, 9
    bne  a5, t0, fail_7

    // -------------------------------------------------------------------------
    // Test 8: WB -> ID at distance 3 (writer in W while the reader is in D:
    //         register file written on the falling edge, read in the same cycle)
    // -------------------------------------------------------------------------
    li   a6, 0x55
    nop
    nop
    add  a7, a6, zero
    li   t0, 0x55
    bne  a7, t0, fail_8

    // -------------------------------------------------------------------------
    // Test 9: CSR read then use (1-cycle CSR-use stall), distance 1 and 2,
    //         and CSR value used as store data
    // -------------------------------------------------------------------------
    li   t0, 0x1234
    csrw mscratch, t0
    csrr a0, mscratch
    addi a1, a0, 1           // distance 1: CSR-use stall
    li   t0, 0x1235
    bne  a1, t0, fail_9
    csrr a0, mscratch
    nop
    addi a1, a0, 2           // distance 2: forwarded from W
    li   t0, 0x1236
    bne  a1, t0, fail_9
    csrr a0, mscratch
    sw   a0, 8(s0)           // CSR value as store data, immediately
    lw   a1, 8(s0)
    li   t0, 0x1234
    bne  a1, t0, fail_9

    // -------------------------------------------------------------------------
    // Test 10: store -> load of the same word (RAM read-after-write wait state),
    //          then the loaded value as the next store's data
    // -------------------------------------------------------------------------
    li   t2, 0xCAFE0001
    sw   t2, 12(s0)
    lw   t3, 12(s0)
    sw   t3, 16(s0)          // store data = load result just before
    lw   t4, 16(s0)
    bne  t4, t2, fail_10

    // -------------------------------------------------------------------------
    // Test 11: load-use into a branch on both operands; back-to-back accesses to
    //          the two RAMs while fetches are in flight (structural, LSU vs IFU)
    // -------------------------------------------------------------------------
    lw   t5, 12(s0)
    lw   t6, 16(s0)
    bne  t5, t6, fail_11     // load-use on both branch operands
    beq  t5, t6, 1f
    j    fail_11
1:
    li   a0, 0x80010100      // data RAM
    li   a1, 0xA5A5A5A5
    sw   a1, 0(a0)
    lw   a2, 0(a0)
    sw   a2, 20(s0)          // instruction RAM scratch
    lw   a3, 20(s0)
    bne  a3, a1, fail_11
    lw   a4, 0(a0)
    lw   a5, 20(s0)
    bne  a4, a5, fail_11

    // -------------------------------------------------------------------------
    // Test 12: Load-use & CSR-use on BOTH operands (O_BOTH), plus CSR->CSR
    //          and CSR->JALR stalls
    // -------------------------------------------------------------------------
    li   t0, 21
    sw   t0, 0(s0)
    lw   a0, 0(s0)
    add  a1, a0, a0          // load-use on both rs1 and rs2
    li   t0, 42
    bne  a1, t0, fail_12
    li   t0, 13
    csrw mscratch, t0
    csrr a0, mscratch
    add  a1, a0, a0          // CSR-use on both rs1 and rs2
    li   t0, 26
    bne  a1, t0, fail_12
    csrr a0, mscratch
    csrw mscratch, a0        // CSR-use into CSR write
    la   t0, csr_jalr_tgt
    csrw mscratch, t0
    csrr a0, mscratch
    jalr ra, 0(a0)           // CSR-use into JALR
    j    fail_12
csr_jalr_tgt:

    // -------------------------------------------------------------------------
    // Test 13: Boot ROM read (R_BOOTROM), and rs1=x0 for JALR and all 8
    //          load/store ops via SYSCTRL low-alias remap (0x0000_0700 -> IRAM)
    // -------------------------------------------------------------------------
    li   t0, 0x00001000      // Boot ROM read (REMAP_EN=0)
    lw   t1, 0(t0)
    beqz t1, fail_13

    li   t2, 0x1008000C      // SYSCTRL REMAP_CTRL
    li   t3, 1
    sw   t3, 0(t2)           // enable low alias: 0x0000_0000..7FFF -> IRAM

    li   t4, 0x12345678
    sw   t4, 0x700(zero)
    lw   a0, 0x700(zero)
    bne  a0, t4, fail_13
    li   t4, 0xABCD
    sh   t4, 0x704(zero)
    lh   a0, 0x704(zero)
    lhu  a1, 0x704(zero)
    bne  a1, t4, fail_13
    li   t4, 0x80
    sb   t4, 0x706(zero)
    lb   a0, 0x706(zero)
    lbu  a1, 0x706(zero)
    bne  a1, t4, fail_13

    // Place `jalr x0, 0(ra)` (0x00008067) at 0x8000_0710, jump via 0x710(zero)
    li   t4, 0x00008067
    sw   t4, 0x710(zero)
    .word 0x0000100F         // fence.i
    jalr ra, 0x710(zero)

    sw   zero, 0(t2)         // disable remap

    // -------------------------------------------------------------------------
    // Test Passed
    // -------------------------------------------------------------------------
    li a0, 1
    la t0, tohost
    sw a0, 0(t0)
pass_loop:
    j pass_loop

fail_1:
    li a0, 101
    j fail_exit
fail_2:
    li a0, 102
    j fail_exit
fail_3:
    li a0, 103
    j fail_exit
fail_4:
    li a0, 104
    j fail_exit
fail_5:
    li a0, 105
    j fail_exit
fail_6:
    li a0, 106
    j fail_exit
fail_7:
    li a0, 107
    j fail_exit
fail_8:
    li a0, 108
    j fail_exit
fail_9:
    li a0, 109
    j fail_exit
fail_10:
    li a0, 110
    j fail_exit
fail_11:
    li a0, 111
    j fail_exit
fail_12:
    li a0, 112
    j fail_exit
fail_13:
    li a0, 113
    j fail_exit

fail_exit:
    slli a0, a0, 1
    ori a0, a0, 1
    la t0, tohost
    sw a0, 0(t0)
fail_loop:
    j fail_loop

    .section .tohost, "aw", @progbits
    .align 4
tohost:
    .word 0
    .word 0

    .section .data
    .align 4
scratchpad:
    .word 0, 0, 0, 0, 0, 0, 0, 0
