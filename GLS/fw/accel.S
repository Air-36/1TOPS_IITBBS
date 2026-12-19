# accel.S - drives the rconvcotm accelerator from the CPU (used by tb_gls_soc.sv, TEST=accel)
# The testbench puts the data in DRAM first:
#   +0x00 number of model words   +0x04 number of images   +0x100 model words, then 28 rows/image
# Results:
#   +0x20 0x600D when finished    +0x24 STATUS after the model load    +0x28 accelerator ID
#   +0x40 + 4*i   {STATUS[7:0], RESULT[7:0]} of image i
# Build: riscv64-unknown-elf-gcc -march=rv32i -mabi=ilp32 -nostdlib -nostartfiles \
#          -Wl,-Ttext=0x80000000 accel.S -o accel.elf
#        riscv64-unknown-elf-objcopy -O binary accel.elf accel.bin
    .section .text
    .globl _start
_start:
    li   s0, 0x30000000        # DATA
    addi s1, s0, 0x80          # CONTROL / STATUS
    li   s2, 0x80010000
    lw   t0, 8(s1)             # ID
    sw   t0, 0x28(s2)
    li   t0, 1                 # software reset pulse
    sw   t0, 0(s1)
    sw   zero, 0(s1)
    lw   s3, 0(s2)
    lw   s4, 4(s2)
    addi s5, s2, 0x100
    addi s6, s2, 0x40
1:  lw   t0, 0(s5)             # model
    sw   t0, 0(s0)
    addi s5, s5, 4
    addi s3, s3, -1
    bnez s3, 1b
    lw   t0, 0(s1)
    sw   t0, 0x24(s2)
image:
    li   s3, 28
2:  lw   t0, 0(s5)
    sw   t0, 0(s0)
    addi s5, s5, 4
    addi s3, s3, -1
    bnez s3, 2b
3:  lw   t1, 0(s1)             # wait for result pending
    andi t0, t1, 1
    beqz t0, 3b
    lw   t0, 4(s1)             # RESULT (releases the accelerator)
    slli t1, t1, 8
    or   t0, t0, t1
    sw   t0, 0(s6)
    addi s6, s6, 4
    addi s4, s4, -1
    bnez s4, image
    li   t0, 0x600D
    sw   t0, 0x20(s2)
4:  j    4b
