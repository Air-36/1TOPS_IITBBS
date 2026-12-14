// =============================================================================
// Test: isa_operands_stress.S
// Purpose (functional coverage, core_cov sections 9 and 10):
//   1. every register x1..x31 as rd, rs1 and rs2 (value checked)
//   2. load / store address offsets: 0, 1, -1, +2047, -2048, other +, other - (read back)
//   3. branch offsets forward / backward: near (< 64 B), mid (< 2 KiB), far (>= 2 KiB) and
//      the extremes +4092 / -4096; JAL near / mid / far both ways
//   4. JALR immediates 0, 1, -1, +2047, -2048, other +, other - (rs1 = target - imm)
// Code lives in .text (0x8000_2000 up); .text.init only jumps there, so tohost stays at
// 0x8000_1000 whatever the code size. Failure codes 701..704.
// =============================================================================

    .section .text.init
    .globl rvtest_entry_point
    .globl tohost
rvtest_entry_point:
    la   t0, main
    jr   t0

    .text
main:
    // -------------------------------------------------------------------------
    // 1. registers: xR = R, xR = xR + xR (rd, rs1, rs2 = xR), checked against 2R
    // -------------------------------------------------------------------------
    addi x1, x0, 1
    add  x1, x1, x1
    addi x31, x0, 2
    bne  x1, x31, fail_1
    addi x2, x0, 2
    add  x2, x2, x2
    addi x31, x0, 4
    bne  x2, x31, fail_1
    addi x3, x0, 3
    add  x3, x3, x3
    addi x31, x0, 6
    bne  x3, x31, fail_1
    addi x4, x0, 4
    add  x4, x4, x4
    addi x31, x0, 8
    bne  x4, x31, fail_1
    addi x5, x0, 5
    add  x5, x5, x5
    addi x31, x0, 10
    bne  x5, x31, fail_1
    addi x6, x0, 6
    add  x6, x6, x6
    addi x31, x0, 12
    bne  x6, x31, fail_1
    addi x7, x0, 7
    add  x7, x7, x7
    addi x31, x0, 14
    bne  x7, x31, fail_1
    addi x8, x0, 8
    add  x8, x8, x8
    addi x31, x0, 16
    bne  x8, x31, fail_1
    addi x9, x0, 9
    add  x9, x9, x9
    addi x31, x0, 18
    bne  x9, x31, fail_1
    addi x10, x0, 10
    add  x10, x10, x10
    addi x31, x0, 20
    bne  x10, x31, fail_1
    addi x11, x0, 11
    add  x11, x11, x11
    addi x31, x0, 22
    bne  x11, x31, fail_1
    addi x12, x0, 12
    add  x12, x12, x12
    addi x31, x0, 24
    bne  x12, x31, fail_1
    addi x13, x0, 13
    add  x13, x13, x13
    addi x31, x0, 26
    bne  x13, x31, fail_1
    addi x14, x0, 14
    add  x14, x14, x14
    addi x31, x0, 28
    bne  x14, x31, fail_1
    addi x15, x0, 15
    add  x15, x15, x15
    addi x31, x0, 30
    bne  x15, x31, fail_1
    addi x16, x0, 16
    add  x16, x16, x16
    addi x31, x0, 32
    bne  x16, x31, fail_1
    addi x17, x0, 17
    add  x17, x17, x17
    addi x31, x0, 34
    bne  x17, x31, fail_1
    addi x18, x0, 18
    add  x18, x18, x18
    addi x31, x0, 36
    bne  x18, x31, fail_1
    addi x19, x0, 19
    add  x19, x19, x19
    addi x31, x0, 38
    bne  x19, x31, fail_1
    addi x20, x0, 20
    add  x20, x20, x20
    addi x31, x0, 40
    bne  x20, x31, fail_1
    addi x21, x0, 21
    add  x21, x21, x21
    addi x31, x0, 42
    bne  x21, x31, fail_1
    addi x22, x0, 22
    add  x22, x22, x22
    addi x31, x0, 44
    bne  x22, x31, fail_1
    addi x23, x0, 23
    add  x23, x23, x23
    addi x31, x0, 46
    bne  x23, x31, fail_1
    addi x24, x0, 24
    add  x24, x24, x24
    addi x31, x0, 48
    bne  x24, x31, fail_1
    addi x25, x0, 25
    add  x25, x25, x25
    addi x31, x0, 50
    bne  x25, x31, fail_1
    addi x26, x0, 26
    add  x26, x26, x26
    addi x31, x0, 52
    bne  x26, x31, fail_1
    addi x27, x0, 27
    add  x27, x27, x27
    addi x31, x0, 54
    bne  x27, x31, fail_1
    addi x28, x0, 28
    add  x28, x28, x28
    addi x31, x0, 56
    bne  x28, x31, fail_1
    addi x29, x0, 29
    add  x29, x29, x29
    addi x31, x0, 58
    bne  x29, x31, fail_1
    addi x30, x0, 30
    add  x30, x30, x30
    addi x31, x0, 60
    bne  x30, x31, fail_1
    addi x31, x0, 31
    add  x31, x31, x31
    addi x1, x0, 62
    bne  x31, x1, fail_1
    li   sp, 0x80007FF0                  // x2 was used above

    // -------------------------------------------------------------------------
    // 2. load / store offsets (base in the middle of DRAM)
    // -------------------------------------------------------------------------
    li   s0, 0x80014000
    li   t1, 90
    sb   t1, 0(s0)
    lb   t2, 0(s0)
    bne  t1, t2, fail_2
    li   t1, 97
    sb   t1, 1(s0)
    lb   t2, 1(s0)
    bne  t1, t2, fail_2
    li   t1, 83
    sb   t1, -1(s0)
    lb   t2, -1(s0)
    bne  t1, t2, fail_2
    li   t1, 83
    sb   t1, 2047(s0)
    lb   t2, 2047(s0)
    bne  t1, t2, fail_2
    li   t1, 90
    sb   t1, -2048(s0)
    lb   t2, -2048(s0)
    bne  t1, t2, fail_2
    li   t1, 22
    sb   t1, 100(s0)
    lb   t2, 100(s0)
    bne  t1, t2, fail_2
    li   t1, 30
    sb   t1, -100(s0)
    lb   t2, -100(s0)
    bne  t1, t2, fail_2
    li   t1, 0x13572468
    sw   t1, 0(s0)
    lw   t2, 0(s0)
    bne  t1, t2, fail_2
    li   t1, 0x1357246c
    sw   t1, 4(s0)
    lw   t2, 4(s0)
    bne  t1, t2, fail_2
    li   t1, 0x13572464
    sw   t1, -4(s0)
    lw   t2, -4(s0)
    bne  t1, t2, fail_2
    li   t1, 0x13572c64
    sw   t1, 2044(s0)
    lw   t2, 2044(s0)
    bne  t1, t2, fail_2
    li   t1, 0x13571c68
    sw   t1, -2048(s0)
    lw   t2, -2048(s0)
    bne  t1, t2, fail_2
    j    sec3
    // local failure stubs (the code below spans more than a branch can reach)
fail_1:
    li   a0, 701
    j    fail_exit
fail_2:
    li   a0, 702
    j    fail_exit
sec3:

    // -------------------------------------------------------------------------
    // 3. branch / JAL offsets
    // -------------------------------------------------------------------------
    li   s1, 0                       // count of taken transfers that reached their target
    // near, forward and backward
    beq  x0, x0, br_nf
    j    fail_3
br_nf:
    addi s1, s1, 1
    li   t0, 2
br_nb:
    addi t0, t0, -1
    bnez t0, br_nb                   // backward, 4 B
    jal  x0, jl_nf                   // JAL near forward
    j    fail_3
jl_nf:
    addi s1, s1, 1
    j    jl_nb_go
jl_nb_dst:
    addi s1, s1, 1
    j    jl_nb_done
jl_nb_go:
    j    jl_nb_dst                   // JAL near backward
jl_nb_done:

    // mid (200 B), forward and backward, branch and JAL
    beq  x0, x0, br_mf
    .space 200
br_mf:
    addi s1, s1, 1
    j    br_mb_go
br_mb_dst:
    addi s1, s1, 1
    j    br_mb_done
    .space 200
br_mb_go:
    beq  x0, x0, br_mb_dst           // branch mid backward
br_mb_done:
    jal  x0, jl_mf                   // JAL mid forward
    .space 200
jl_mf:
    addi s1, s1, 1
    j    jl_mb_go
jl_mb_dst:
    addi s1, s1, 1
    j    jl_mb_done
    .space 200
jl_mb_go:
    jal  x0, jl_mb_dst               // JAL mid backward
jl_mb_done:

    // far (2100 B), forward and backward, branch and JAL
    bne  s1, x0, br_ff               // taken (s1 != 0)
    .space 2100
br_ff:
    addi s1, s1, 1
    j    br_fb_go                    // JAL far forward
br_fb_dst:
    addi s1, s1, 1
    j    br_fb_done                  // JAL far forward
    .space 2100
br_fb_go:
    blt  x0, s1, br_fb_dst           // branch far backward (taken)
br_fb_done:
    j    jl_fb_go
jl_fb_dst:
    addi s1, s1, 1
    j    jl_fb_done
    .space 2100
jl_fb_go:
    jal  x0, jl_fb_dst               // JAL far backward
jl_fb_done:

    // extremes: +4092 and -4096
    bgeu s1, x0, br_max_f            // taken, offset +4092
    .space 4088
br_max_f:
    addi s1, s1, 1
    j    br_max_src
br_max_dst:
    addi s1, s1, 1
    j    br_max_done
    .space 4088
br_max_src:
    bge  s1, x0, br_max_dst          // taken, offset -4096
br_max_done:
    li   t0, 12
    beq  s1, t0, sec4
    j    fail_3
sec4:

    // -------------------------------------------------------------------------
    // 4. JALR immediate classes: t0 = target - imm, so t0 + imm = target
    // -------------------------------------------------------------------------
    li   s2, 0
    la   t0, jr_t0
    li   t1, 0
    sub  t0, t0, t1
    jalr ra, 0(t0)
    j    fail_4
jr_t0:
    addi s2, s2, 1
    la   t0, jr_t1
    li   t1, 1
    sub  t0, t0, t1
    jalr ra, 1(t0)
    j    fail_4
jr_t1:
    addi s2, s2, 1
    la   t0, jr_t2
    li   t1, -1
    sub  t0, t0, t1
    jalr ra, -1(t0)
    j    fail_4
jr_t2:
    addi s2, s2, 1
    la   t0, jr_t3
    li   t1, 2047
    sub  t0, t0, t1
    jalr ra, 2047(t0)
    j    fail_4
jr_t3:
    addi s2, s2, 1
    la   t0, jr_t4
    li   t1, -2048
    sub  t0, t0, t1
    jalr ra, -2048(t0)
    j    fail_4
jr_t4:
    addi s2, s2, 1
    la   t0, jr_t5
    li   t1, 100
    sub  t0, t0, t1
    jalr ra, 100(t0)
    j    fail_4
jr_t5:
    addi s2, s2, 1
    la   t0, jr_t6
    li   t1, -100
    sub  t0, t0, t1
    jalr ra, -100(t0)
    j    fail_4
jr_t6:
    addi s2, s2, 1
    li   t0, 7
    bne  s2, t0, fail_4

    // pass
    li   a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
pass_loop:
    j    pass_loop

fail_3:
    li   a0, 703
    j    fail_exit
fail_4:
    li   a0, 704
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
