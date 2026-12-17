// =============================================================================
// Test: alu_corner_stress.S
// Purpose: Exhaustive 7x7 operand value-class cross coverage for all 10 R-type
//          ALU ops (490 bins), all 6 I-type ALU ops (294 bins), and SRA shamt=1
//          positive-input corner (cg_alu_r, cg_alu_i, cg_shift).
// =============================================================================

    .section .text.init
    .globl rvtest_entry_point
    .globl tohost

rvtest_entry_point:
    // Load the 7 vclass_e representatives into s0..s6:
    //   s0 = V_ZERO   (0x00000000)
    //   s1 = V_ONE    (0x00000001)
    //   s2 = V_ALL1   (0xFFFFFFFF)
    //   s3 = V_MAXPOS (0x7FFFFFFF)
    //   s4 = V_MINNEG (0x80000000)
    //   s5 = V_POS    (0x12345678)
    //   s6 = V_NEG    (0x87654321)
    li   s0, 0
    li   s1, 1
    li   s2, -1
    li   s3, 0x7FFFFFFF
    li   s4, 0x80000000
    li   s5, 0x12345678
    li   s6, 0x87654321

    // Sanity checks on critical corner arithmetic
    add  t0, s3, s1                 // 0x7FFFFFFF + 1 = 0x80000000
    bne  t0, s4, fail_1
    sub  t0, s4, s1                 // 0x80000000 - 1 = 0x7FFFFFFF
    bne  t0, s3, fail_1
    slt  t0, s4, s3                 // signed: MINNEG < MAXPOS => 1
    bne  t0, s1, fail_1
    sltu t0, s3, s4                 // unsigned: MAXPOS < MINNEG => 1
    bne  t0, s1, fail_1
    sra  t0, s1, s1                 // <I_SRA, shamt=1, neg=0> => 0
    bnez t0, fail_1

    // -------------------------------------------------------------------------
    // 1. R-type 10 ops x 7 rs1 classes x 7 rs2 classes = 490 cross bins
    // -------------------------------------------------------------------------
    .irp op, add, sub, sll, slt, sltu, xor, srl, sra, or, and
      .irp ra, s0, s1, s2, s3, s4, s5, s6
        .irp rb, s0, s1, s2, s3, s4, s5, s6
          \op t0, \ra, \rb
        .endr
      .endr
    .endr

    // -------------------------------------------------------------------------
    // 2. I-type 6 ops x 7 rs1 classes x 7 12-bit imm classes = 294 cross bins
    //    (0, 1, -1, 2047=0x7FF, -2048=0x800, 0x123=M_POS, -0x123=M_NEG)
    // -------------------------------------------------------------------------
    .irp op, addi, slti, sltiu, xori, ori, andi
      .irp ra, s0, s1, s2, s3, s4, s5, s6
        .irp imm, 0, 1, -1, 2047, -2048, 0x123, -0x123
          \op t0, \ra, \imm
        .endr
      .endr
    .endr

    // Pass
    li   a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
pass_loop:
    j    pass_loop

fail_1:
    li   a0, 701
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
