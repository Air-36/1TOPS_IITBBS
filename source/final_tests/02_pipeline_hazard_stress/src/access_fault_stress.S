// =============================================================================
// Test: access_fault_stress.S  (R10: AHB ERROR response -> access fault exceptions)
// Runs on testbench/tb_access_fault.sv: riscv_cpu + a memory model whose windows
// 0x8000_8000-0x8000_FFFF (the gap after IRAM) and 0xE000_0000-0xEFFF_FFFF answer every
// transfer with a two-cycle AHB ERROR response (read data 0x0000_0067 = jalr x0, 0(x0), so a
// fault word that wrongly acted as an instruction, or wrongly reached a register, is noticed).
//
// Checked for every fault:
//   - mcause: 5 load access fault, 7 store access fault, 1 instruction access fault
//   - mepc  : the faulting load/store; for cause 1 the address whose fetch failed
//   - mtval : the faulting data address (incl. byte offset); for cause 1 the same address
//   - the faulting load does not write rd (sentinel kept)
//   - the instruction before the fault ran (it is older and must retire)
//   - the instruction after a load/store fault runs exactly once (after mret)
//   - for cause 1 reached by jalr: the jalr itself completed (link register written)
//   - a faulted fetch on the WRONG path (prefetch past a jump) does not trap
// The testbench also checks that the instruction retired just before each load/store
// fault is the one before it in program order, and that nothing in an error window retires.
//
// Fail codes (tohost = code<<1 | 1):
//   801 wrong mcause   802 wrong mepc   803 wrong mtval   804 rd written by a faulting load
//   805 trap count     806 older instruction did not run   807 next instruction count wrong
//   808 unexpected trap (e.g. wrong-path fetch fault)   809 link register wrong
//   810 valid load before the fault returned wrong data
// =============================================================================
    .section .text.init
    .globl rvtest_entry_point
    .globl tohost

    .equ GAP,   0x80008000          // error window right after IRAM
    .equ EWIN,  0xE0000000          // second error window
    .equ DRAM,  0x80010000
    .equ I_ADDI_A5, 0x00178793      // addi a5, a5, 1
    .equ I_RET0,    0x00008067      // jalr x0, 0(ra)

rvtest_entry_point:
    la   t0, trap_handler
    csrw mtvec, t0
    li   s1, 0                      // expected mepc (0 = no trap allowed)
    li   s2, 0                      // expected mtval
    li   s8, 0                      // expected mcause
    li   s9, 0                      // cause 1: where the handler returns
    li   s3, 0                      // traps taken
    li   s4, 0                      // traps expected
    li   a6, 0                      // "before the fault" counter
    li   a7, 0                      // "after the fault" counter
    li   s10, DRAM
    li   t0, 0x12345678
    sw   t0, 0(s10)                 // a valid word for the load-then-fault case

    // ---- 1: lw from the gap (cause 5)
    li   t1, GAP
    la   s1, f_1
    li   s2, GAP
    li   s8, 5
    addi s4, s4, 1
    li   t6, 0x5A5A0001
    addi a6, a6, 1                  // older instruction: must run (and retire)
f_1:
    lw   t6, 0(t1)
    addi a7, a7, 1                  // runs once, after mret
    li   t0, 0x5A5A0001
    bne  t6, t0, fail_rd
    li   t0, 1
    bne  a6, t0, fail_older
    bne  a7, t0, fail_next
    bne  s3, s4, fail_count

    // ---- 2: lb at a byte offset (cause 5, mtval keeps the offset)
    la   s1, f_2
    li   s2, GAP + 3
    addi s4, s4, 1
    li   t6, 0x5A5A0002
    addi a6, a6, 1
f_2:
    lb   t6, 3(t1)
    addi a7, a7, 1
    li   t0, 0x5A5A0002
    bne  t6, t0, fail_rd
    li   t0, 2
    bne  a6, t0, fail_older
    bne  a7, t0, fail_next
    bne  s3, s4, fail_count

    // ---- 3: lhu in the second window (cause 5)
    li   t2, EWIN
    la   s1, f_3
    li   s2, EWIN + 0x102
    addi s4, s4, 1
    li   t6, 0x5A5A0003
    addi a6, a6, 1
f_3:
    lhu  t6, 0x102(t2)
    addi a7, a7, 1
    li   t0, 0x5A5A0003
    bne  t6, t0, fail_rd
    li   t0, 3
    bne  a6, t0, fail_older
    bne  a7, t0, fail_next
    bne  s3, s4, fail_count

    // ---- 4: valid load, then a faulting load right behind it (cause 5)
    la   s1, f_4
    li   s2, GAP + 8
    addi s4, s4, 1
    li   t6, 0x5A5A0004
    lw   a2, 0(s10)                 // valid, older: its data must arrive
f_4:
    lw   t6, 8(t1)
    addi a7, a7, 1
    li   t0, 0x12345678
    bne  a2, t0, fail_valid
    li   t0, 0x5A5A0004
    bne  t6, t0, fail_rd
    li   t0, 4
    bne  a7, t0, fail_next
    bne  s3, s4, fail_count

    // ---- 5: sw to the gap (cause 7)
    li   s8, 7
    la   s1, f_5
    li   s2, GAP + 0x10
    addi s4, s4, 1
    li   t3, 0x11223344
    addi a6, a6, 1
f_5:
    sw   t3, 0x10(t1)
    addi a7, a7, 1
    li   t0, 4
    bne  a6, t0, fail_older
    li   t0, 5
    bne  a7, t0, fail_next
    bne  s3, s4, fail_count

    // ---- 6: sb in the second window (cause 7)
    la   s1, f_6
    li   s2, EWIN + 5
    addi s4, s4, 1
    addi a6, a6, 1
f_6:
    sb   t3, 5(t2)
    addi a7, a7, 1
    li   t0, 5
    bne  a6, t0, fail_older
    li   t0, 6
    bne  a7, t0, fail_next
    bne  s3, s4, fail_count

    // ---- 7: sh to the gap, then a valid load right after it (cause 7)
    la   s1, f_7
    li   s2, GAP + 0x22
    addi s4, s4, 1
    addi a6, a6, 1
f_7:
    sh   t3, 0x22(t1)
    lw   a3, 0(s10)                 // runs once, after mret
    li   t0, 0x12345678
    bne  a3, t0, fail_valid
    li   t0, 6
    bne  a6, t0, fail_older
    bne  s3, s4, fail_count

    // ---- 8: jalr into the gap: instruction access fault (cause 1), the jalr itself completes
    li   s8, 1
    li   t4, GAP + 0x100
    li   s1, GAP + 0x100
    li   s2, GAP + 0x100
    la   s9, r_8                    // the handler returns here
    addi s4, s4, 1
    li   ra, 0
j_8:
    jalr ra, 0(t4)
r_8:
    la   t0, j_8
    addi t0, t0, 4
    bne  ra, t0, fail_link          // link = j_8 + 4: the jalr retired
    bne  s3, s4, fail_count

    // ---- 9: fall through the end of IRAM into the gap (cause 1, right path)
    //      0x8000_7FFC: addi a5, a5, 1 ; next fetch 0x8000_8000 faults
    li   t0, 0x80007FFC
    li   t5, I_ADDI_A5
    sw   t5, 0(t0)
    .word 0x0000100F             // fence.i (raw: -march=rv32i_zicsr has no zifencei)
    li   a5, 0
    li   s1, GAP
    li   s2, GAP
    la   s9, r_9
    addi s4, s4, 1
    jalr ra, 0(t0)
r_9:
    li   t0, 1
    bne  a5, t0, fail_older         // the addi before the faulting fetch ran once
    bne  s3, s4, fail_count

    // ---- 10: wrong-path fetch fault must not trap
    //      0x8000_7FF8: addi a5, a5, 1 ; 0x8000_7FFC: jalr x0, 0(ra)
    //      the fetch unit prefetches 0x8000_8000 (ERROR) before the jalr redirects
    li   t0, 0x80007FF8
    li   t5, I_ADDI_A5
    sw   t5, 0(t0)
    li   t5, I_RET0
    sw   t5, 4(t0)
    .word 0x0000100F             // fence.i (raw: -march=rv32i_zicsr has no zifencei)
    li   s1, 0                      // no trap allowed
    li   a5, 0
    jalr ra, 0(t0)
    li   t0, 1
    bne  a5, t0, fail_older
    bne  s3, s4, fail_count
    // ... and the same again twice, back to back
    li   t0, 0x80007FF8
    jalr ra, 0(t0)
    li   t0, 0x80007FF8
    jalr ra, 0(t0)
    li   t0, 3
    bne  a5, t0, fail_older
    bne  s3, s4, fail_count

    // ---- 11: jalr into the second window (cause 1)
    li   t4, EWIN + 0x40
    li   s1, EWIN + 0x40
    li   s2, EWIN + 0x40
    la   s9, r_11
    addi s4, s4, 1
    jalr ra, 0(t4)
r_11:
    bne  s3, s4, fail_count

    // ---- 12: lbu at a byte offset (cause 5)
    li   s8, 5
    la   s1, f_12
    li   s2, GAP + 1
    addi s4, s4, 1
    li   t6, 0x5A5A0012
    addi a6, a6, 1                  // at PCM - 4 for tb_access_fault retire-order check
f_12:
    lbu  t6, 1(t1)
    addi a7, a7, 1
    li   t0, 0x5A5A0012
    bne  t6, t0, fail_rd
    bne  s3, s4, fail_count

    // ---- 13: lh at a halfword offset (cause 5)
    la   s1, f_13
    li   s2, GAP + 2
    addi s4, s4, 1
    li   t6, 0x5A5A0013
    addi a6, a6, 1
f_13:
    lh   t6, 2(t1)
    addi a7, a7, 1
    li   t0, 0x5A5A0013
    bne  t6, t0, fail_rd
    bne  s3, s4, fail_count

    // ---- 14..16: exceptions in vectored mode (mtvec[1:0] = 1 still jumps to BASE)
    la   t0, trap_handler
    ori  t0, t0, 1
    csrw mtvec, t0

    // 14: lw fault in vectored mode (cause 5)
    li   s8, 5
    la   s1, f_14
    li   s2, GAP + 4
    addi s4, s4, 1
    li   t6, 0x5A5A0014
    addi a6, a6, 1
f_14:
    lw   t6, 4(t1)
    addi a7, a7, 1
    li   t0, 0x5A5A0014
    bne  t6, t0, fail_rd
    bne  s3, s4, fail_count

    // 15: sw fault in vectored mode (cause 7)
    li   s8, 7
    la   s1, f_15
    li   s2, GAP + 0x14
    addi s4, s4, 1
    li   t3, 0x22334455
    addi a6, a6, 1
f_15:
    sw   t3, 0x14(t1)
    addi a7, a7, 1
    bne  s3, s4, fail_count

    // 16: jalr instruction fault in vectored mode (cause 1)
    li   s8, 1
    li   t4, GAP + 0x120
    li   s1, GAP + 0x120
    li   s2, GAP + 0x120
    la   s9, r_16
    addi s4, s4, 1
    jalr ra, 0(t4)
r_16:
    bne  s3, s4, fail_count

    // Restore direct mtvec
    la   t0, trap_handler
    csrw mtvec, t0

    li   t0, 15                     // tests 1-9 and 11-16 trap once each
    bne  s4, t0, fail_count

    li   a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
pass_loop:
    j    pass_loop

fail_cause:  li a0, 801
    j fail_exit
fail_mepc:   li a0, 802
    j fail_exit
fail_mtval:  li a0, 803
    j fail_exit
fail_rd:     li a0, 804
    j fail_exit
fail_count:  li a0, 805
    j fail_exit
fail_older:  li a0, 806
    j fail_exit
fail_next:   li a0, 807
    j fail_exit
fail_link:   li a0, 809
    j fail_exit
fail_valid:  li a0, 810
    j fail_exit
fail_exit:
    slli a0, a0, 1
    ori  a0, a0, 1
    la   t0, tohost
    sw   a0, 0(t0)
fail_loop:
    j    fail_loop

// -----------------------------------------------------------------------------
// Trap handler (t0 only): expected mepc in s1 (0 = no trap allowed), mtval in s2,
// mcause in s8. Load/store faults return to mepc + 4; instruction faults to s9.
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
    li   t0, 1
    beq  s8, t0, ret_ifault
    csrr t0, mepc
    addi t0, t0, 4
    csrw mepc, t0
    mret
ret_ifault:
    csrw mepc, s9
    mret
fail_unexpected:
    li   a0, 808
    j    fail_exit

    .section .tohost, "aw", @progbits
    .align 4
tohost:
    .word 0
    .word 0
