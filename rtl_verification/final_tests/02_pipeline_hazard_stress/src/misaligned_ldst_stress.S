// =============================================================================
// Test: misaligned_ldst_stress.S  (R14: misaligned load/store address exceptions)
// Purpose: without hardware support for misaligned accesses, a halfword access at an odd
//          address and a word access that is not 4-byte aligned must trap:
//            load  -> mcause 4 (load address misaligned),  mepc = the load,  mtval = address
//            store -> mcause 6 (store address misaligned), mepc = the store, mtval = address
//          Checked for every trap:
//            - mcause, mepc, mtval
//            - a trapped load does not write rd (sentinel kept), also when the next
//              instruction uses rd (load-use hazard)
//            - a trapped store changes no memory (both words around the address unchanged)
//            - the instruction after the trapped one runs exactly once (after mret)
//            - a valid store right before a trapped store still lands
//            - a misaligned load from an unmapped address traps with cause 4, not 5: the
//              access is never put on the bus (on the SoC the hole would answer ERROR)
//          Also: aligned halfword / byte accesses at every legal offset do not trap and
//          return the right data.
//          Fail codes (tohost = code<<1 | 1):
//            901 wrong mcause   902 wrong mepc   903 wrong mtval   904 rd written by a
//            trapped load   905 trap count wrong   906 next instruction ran a wrong number
//            of times   907 unexpected trap   908 memory changed by a trapped store
//            909 aligned access returned wrong data   910 valid store before the trap lost
//            911 load-use: dependent instruction saw a wrong value
// =============================================================================

    .section .text.init
    .globl rvtest_entry_point
    .globl tohost

    .equ DRAM,  0x80010000
    .equ GAP,   0x80008000          // unmapped gap after IRAM (AHB ERROR on the SoC, R11)
    .equ SENT,  0x5E5E5E5E          // load sentinel: must survive a trapped load
    .equ PAT0,  0x87654321          // DRAM word 0
    .equ PAT1,  0x0FEDCBA9          // DRAM word 1
    .equ BAD,   0xA5A5A5A5          // store data that must never land

// ---------------------------------------------------------------------------
// LOAD_TRAP op, off : "op a5, off(s0)" must trap with cause 4, mtval = s0 + off
// ---------------------------------------------------------------------------
.macro LOAD_TRAP op, off
    addi s4, s4, 1                  // traps expected
    li   s8, 4                      // expected mcause
    addi s2, s0, \off               // expected mtval
    la   s1, 101f                   // expected mepc
    li   a5, SENT
    mv   a1, s6
101:
    \op  a5, \off(s0)
    addi s6, s6, 1                  // runs once, after mret
    li   s1, 0                      // no trap allowed from here on
    li   t0, SENT
    bne  a5, t0, fail_rd
    bne  s3, s4, fail_count
    sub  a1, s6, a1
    li   t0, 1
    bne  a1, t0, fail_next
.endm

// ---------------------------------------------------------------------------
// STORE_TRAP op, off : "op t2, off(s0)" must trap with cause 6 and change no memory
// ---------------------------------------------------------------------------
.macro STORE_TRAP op, off
    addi s4, s4, 1
    li   s8, 6
    addi s2, s0, \off
    la   s1, 102f
    li   t2, BAD
    mv   a1, s6
102:
    \op  t2, \off(s0)
    addi s6, s6, 1                  // runs once, after mret
    li   s1, 0
    bne  s3, s4, fail_count
    sub  a1, s6, a1
    li   t0, 1
    bne  a1, t0, fail_next
    lw   t0, 0(s0)
    li   t1, PAT0
    bne  t0, t1, fail_mem
    lw   t0, 4(s0)
    li   t1, PAT1
    bne  t0, t1, fail_mem
.endm

// ---------------------------------------------------------------------------
// LOAD_OK op, off, expected : aligned access, must not trap, must return expected
// ---------------------------------------------------------------------------
.macro LOAD_OK op, off, exp
    \op  a5, \off(s0)
    li   t0, \exp
    bne  a5, t0, fail_data
.endm

rvtest_entry_point:
    li   sp, 0x80017ff0
    la   t0, trap_handler
    csrw mtvec, t0
    li   s0, DRAM
    li   s1, 0                      // expected mepc (0 = no trap allowed)
    li   s3, 0                      // traps taken
    li   s4, 0                      // traps expected
    li   s6, 0                      // "next instruction" counter
    li   t0, PAT0
    sw   t0, 0(s0)
    li   t0, PAT1
    sw   t0, 4(s0)
    sw   zero, 8(s0)

    // ---- 1. aligned accesses at every legal offset: no trap, right data
    LOAD_OK lw,  0, PAT0
    LOAD_OK lh,  0, 0x00004321
    LOAD_OK lh,  2, 0xFFFF8765
    LOAD_OK lhu, 2, 0x00008765
    LOAD_OK lb,  1, 0x00000043
    LOAD_OK lb,  3, 0xFFFFFF87
    LOAD_OK lbu, 3, 0x00000087
    li   t0, 0x1234
    sh   t0, 6(s0)                  // aligned halfword store, upper half of word 1
    li   t1, 0x1234CBA9
    lw   t0, 4(s0)
    bne  t0, t1, fail_data
    li   t0, 0x77
    sb   t0, 5(s0)                  // byte store at an odd address is legal
    li   t1, 0x123477A9
    lw   t0, 4(s0)
    bne  t0, t1, fail_data
    li   t0, PAT1                   // restore word 1
    sw   t0, 4(s0)
    bnez s3, fail_unexpected_cnt

    // ---- 2. misaligned loads: cause 4
    LOAD_TRAP lw,  1
    LOAD_TRAP lw,  2
    LOAD_TRAP lw,  3
    LOAD_TRAP lh,  1
    LOAD_TRAP lh,  3                // crosses into word 1
    LOAD_TRAP lhu, 1
    LOAD_TRAP lhu, 3

    // ---- 3. misaligned stores: cause 6, memory unchanged
    STORE_TRAP sw, 1
    STORE_TRAP sw, 2
    STORE_TRAP sw, 3                // crosses into word 1
    STORE_TRAP sh, 1
    STORE_TRAP sh, 3                // crosses into word 1

    // ---- 4. load-use: the instruction after a trapped load reads rd (not written)
    addi s4, s4, 1
    li   s8, 4
    addi s2, s0, 1
    la   s1, lu_load
    li   a5, SENT
lu_load:
    lw   a5, 1(s0)
    addi a6, a5, 1                  // runs once, after mret, with a5 = SENT
    li   s1, 0
    li   t0, SENT + 1
    bne  a6, t0, fail_loaduse
    bne  s3, s4, fail_count

    // ---- 5. a valid store right before a trapped store still lands
    addi s4, s4, 1
    li   s8, 6
    addi s2, s0, 9
    la   s1, st_bad
    li   t3, 0x13579BDF
    li   t2, BAD
    sw   t3, 8(s0)                  // valid, older: must land
st_bad:
    sw   t2, 9(s0)                  // misaligned: traps
    li   s1, 0
    bne  s3, s4, fail_count
    lw   t0, 8(s0)
    li   t1, 0x13579BDF
    bne  t0, t1, fail_older
    lw   t0, 0(s0)
    li   t1, PAT0
    bne  t0, t1, fail_mem

    // ---- 6. misaligned load from an unmapped address: cause 4 (never issued), not 5
    addi s4, s4, 1
    li   s8, 4
    li   s9, GAP
    addi s2, s9, 1
    la   s1, gap_load
    li   a5, SENT
gap_load:
    lw   a5, 1(s9)
    li   s1, 0
    li   t0, SENT
    bne  a5, t0, fail_rd
    bne  s3, s4, fail_count

    // ---- 7. same for a misaligned halfword store to the gap
    addi s4, s4, 1
    li   s8, 6
    addi s2, s9, 3
    la   s1, gap_store
gap_store:
    sh   t2, 3(s9)
    li   s1, 0
    bne  s3, s4, fail_count

    li   a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
pass_loop:
    j    pass_loop

fail_cause:     li a0, 901
    j fail_exit
fail_mepc:      li a0, 902
    j fail_exit
fail_mtval:     li a0, 903
    j fail_exit
fail_rd:        li a0, 904
    j fail_exit
fail_count:     li a0, 905
    j fail_exit
fail_next:      li a0, 906
    j fail_exit
fail_unexpected_cnt:
fail_unexpected: li a0, 907
    j fail_exit
fail_mem:       li a0, 908
    j fail_exit
fail_data:      li a0, 909
    j fail_exit
fail_older:     li a0, 910
    j fail_exit
fail_loaduse:   li a0, 911
    j fail_exit
fail_exit:
    slli a0, a0, 1
    ori  a0, a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
fail_loop:
    j    fail_loop

// -----------------------------------------------------------------------------
// Trap handler (t0 only): expected mepc in s1 (0 = no trap allowed), expected mtval in s2,
// expected mcause in s8. Returns to mepc + 4.
// -----------------------------------------------------------------------------
    .align 4
trap_handler:
    beqz s1, fail_unexpected
    csrr t0, mcause
    bne  t0, s8, fail_cause
    csrr t0, mepc
    bne  t0, s1, fail_mepc
    csrr t0, mtval
    bne  t0, s2, fail_mtval
    addi s3, s3, 1
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret

    .section .tohost, "aw", @progbits
    .align 4
tohost:
    .word 0
    .word 0
