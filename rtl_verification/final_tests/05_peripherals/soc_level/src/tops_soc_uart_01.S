///////////////////////////////////////////
//
// 1TOPS_SOC-uart
//
// Author: David_Harris@hmc.edu and Nicholas Lucio <nlucio@hmc.edu>
//
// Created 2022-06-16
//
// Copyright (C) 2021 Harvey Mudd College & Oklahoma State University
//
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation
// files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy,
// modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software
// is furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES
// OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS
// BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT
// OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
///////////////////////////////////////////

#include "1tops_soc_test_lib.h"


INIT_TESTS

TRAP_HANDLER m

j run_test_loop // begin test loop/table tests instead of executing inline code.

INIT_TEST_TABLE

END_TESTS

TEST_STACK_AND_DATA

.align REGSHIFT

.equ UART, 0x10000000
.equ UART_RBR, (UART)
.equ UART_THR, (UART)
.equ UART_IER, (UART+0x01)
.equ UART_IIR, (UART+0x02)
.equ UART_FCR, (UART+0x02)
.equ UART_LCR, (UART+0x03)
.equ UART_MCR, (UART+0x04)
.equ UART_LSR, (UART+0x05)
.equ UART_MSR, (UART+0x06)
.equ UART_Scr, (UART+0x07)

test_cases:
# ---------------------------------------------------------------------------------------------
# Test Contents
#
#   Here is where the actual tests are held, or rather, what the actual tests do.
#   each entry consists of 3 values that will be read in as follows:
#
#   'WORD [x28 Value], [x29 Value], [x30 value]'
#                     or
#   'WORD [address], [value], [test type]'
#
#   The encoding for x30 test type values can be found in the test handler in the framework file
#
#   R17 (2026-12-14): the UART is a basic 8N1 TX / RX UART with the 16550 register layout (no
#   FIFOs, no modem pins, no internal loopback, no parity / word-length / stop-bit options).
#   The suite-05 bench (sim/tb.sv) wires UARTSout back to UARTSin, so every transmitted byte
#   is received. The old PC16550D table (formats, parity, FIFOs, modem interrupts) is in git
#   history.
# ---------------------------------------------------------------------------------------------

# =========== Reset values ===========

WORD UART_IER, 0x00, read08_test  # 0
WORD UART_IIR, 0x01, read08_test  # 1: no interrupt pending
WORD UART_LCR, 0x03, read08_test  # 2: 8N1
WORD UART_MCR, 0x00, read08_test  # 3: no modem control register
WORD UART_LSR, 0x60, read08_test  # 4: THRE and TEMT
WORD UART_MSR, 0x00, read08_test  # 5: no modem status register
WORD UART_Scr, 0x00, read08_test  # 6

# =========== Scratch register ===========

WORD UART_Scr, 0xA5, write08_test
WORD UART_Scr, 0xA5, read08_test  # 7
WORD UART_Scr, 0x00, write08_test

# =========== Transmit -> receive through the bench loopback (divisor 1) ===========

WORD UART_THR, 0x00, write08_test # write value to UART
WORD UART_LSR, 0x20, read08_test  # 8: THR empty, shift register busy, no data yet
WORD 0x0, 0x0101, uart_data_wait  # 9: wait for data ready, then IIR and LSR
WORD UART_RBR, 0x00, read08_test  # 10: read written value
WORD UART_LSR, 0x60, read08_test  # 11: data ready cleared by the RBR read

WORD UART_THR, 0x55, write08_test
WORD 0x0, 0x0101, uart_data_wait  # 12
WORD UART_RBR, 0x55, read08_test  # 13
WORD UART_THR, 0xAA, write08_test
WORD 0x0, 0x0101, uart_data_wait  # 14
WORD UART_RBR, 0xAA, read08_test  # 15
WORD UART_THR, 0x80, write08_test
WORD 0x0, 0x0101, uart_data_wait  # 16
WORD UART_RBR, 0x80, read08_test  # 17
WORD UART_THR, 0x7F, write08_test
WORD 0x0, 0x0101, uart_data_wait  # 18
WORD UART_RBR, 0x7F, read08_test  # 19
WORD UART_THR, 0xFF, write08_test
WORD 0x0, 0x0101, uart_data_wait  # 20
WORD UART_RBR, 0xFF, read08_test  # 21

# =========== LCR: only DLAB is kept, the format reads 8N1 ===========

WORD UART_LCR, 0x1F, write08_test
WORD UART_LCR, 0x03, read08_test  # 22

# =========== Divisor latches (DLAB = 1), one byte at divisor 2 ===========

WORD UART_LCR, 0x80, write08_test
WORD UART_RBR, 0x02, write08_test # DLL = 2
WORD UART_IER, 0x00, write08_test # DLM = 0
WORD UART_RBR, 0x02, read08_test  # 23: DLL
WORD UART_IER, 0x00, read08_test  # 24: DLM
WORD UART_LCR, 0x83, read08_test  # 25: DLAB + 8N1
WORD UART_LCR, 0x03, write08_test
WORD UART_THR, 0x3C, write08_test
WORD 0x0, 0x0101, uart_data_wait  # 26
WORD UART_RBR, 0x3C, read08_test  # 27
WORD UART_LCR, 0x80, write08_test # back to divisor 1
WORD UART_RBR, 0x01, write08_test
WORD UART_LCR, 0x03, write08_test

# =========== Interrupts: RX data available, THR empty ===========

WORD UART_IER, 0x0F, write08_test # only bits 1:0 exist
WORD UART_IER, 0x03, read08_test  # 28
WORD UART_IIR, 0x02, read08_test  # 29: THR empty
WORD UART_THR, 0x5A, write08_test
WORD 0x0, 0x0401, uart_data_wait  # 30: IIR reports RX data available
WORD UART_RBR, 0x5A, read08_test  # 31
WORD UART_IIR, 0x02, read08_test  # 32: back to THR empty
WORD UART_IER, 0x00, write08_test
WORD UART_IIR, 0x01, read08_test  # 33: no interrupt pending

# =========== Overrun: a second byte arrives before RBR is read ===========

WORD UART_THR, 0x11, write08_test
WORD 0x0, 0x0101, uart_data_wait  # 34: first byte received, not read
WORD UART_THR, 0x22, write08_test
WORD 0x0, 400, pwm_wait           # wait 400 cycles (one frame is 160 cycles at divisor 1)
WORD UART_LSR, 0x63, read08_test  # 35: DR, OE, THRE, TEMT
WORD UART_LSR, 0x61, read08_test  # 36: OE cleared by the LSR read
WORD UART_RBR, 0x22, read08_test  # 37: the newer byte

# =========== FCR / MCR / MSR writes are ignored ===========

WORD UART_FCR, 0xC7, write08_test
WORD UART_IIR, 0x01, read08_test  # 38: no FIFO bits in IIR
WORD UART_MCR, 0x1F, write08_test
WORD UART_MCR, 0x00, read08_test  # 39
WORD UART_MSR, 0xFF, write08_test
WORD UART_MSR, 0x00, read08_test  # 40

WORD 0x0, 0x0, terminate_test

// ---------------------------------------------------------------------------------------------
// Expected signature
//
//   One entry per signature write, in order (XLEN bits each; SEXT32 marks values that are sign extended on RV64).  SIG_NEXT in 1tops_soc_test_lib.h checks each
//   entry as soon as it is written; a mismatch halts the test and reports the entry index below.
// ---------------------------------------------------------------------------------------------

.align REGSHIFT
expected_signature:
WORD 0x00000000 // 0: Reset values: IER
WORD 0x00000001 // 1: IIR
WORD 0x00000003 // 2: LCR (8N1)
WORD 0x00000000 // 3: MCR
WORD 0x00000060 // 4: LSR
WORD 0x00000000 // 5: MSR
WORD 0x00000000 // 6: SCR
WORD SEXT32(0xFFFFFFA5) // 7: SCR = 0xA5
WORD 0x00000020 // 8: THR empty, shift register busy
WORD 0x00000101 // 9: data ready
WORD 0x00000000 // 10
WORD 0x00000060 // 11
WORD 0x00000101 // 12: 0x55
WORD 0x00000055 // 13
WORD 0x00000101 // 14: 0xAA
WORD SEXT32(0xFFFFFFAA) // 15
WORD 0x00000101 // 16: 0x80
WORD SEXT32(0xFFFFFF80) // 17
WORD 0x00000101 // 18: 0x7F
WORD 0x0000007F // 19
WORD 0x00000101 // 20: 0xFF
WORD SEXT32(0xFFFFFFFF) // 21
WORD 0x00000003 // 22: LCR keeps only DLAB
WORD 0x00000002 // 23: DLL
WORD 0x00000000 // 24: DLM
WORD SEXT32(0xFFFFFF83) // 25: LCR with DLAB
WORD 0x00000101 // 26: byte at divisor 2
WORD 0x0000003C // 27
WORD 0x00000003 // 28: IER bits 1:0
WORD 0x00000002 // 29: IIR THR empty
WORD 0x00000401 // 30: IIR RX data available
WORD 0x0000005A // 31
WORD 0x00000002 // 32
WORD 0x00000001 // 33
WORD 0x00000101 // 34: overrun test, first byte
WORD 0x00000063 // 35: DR + OE
WORD 0x00000061 // 36: OE cleared
WORD 0x00000022 // 37
WORD 0x00000001 // 38: FCR ignored
WORD 0x00000000 // 39: MCR
WORD 0x00000000 // 40: MSR
WORD 0x0000000B // 41: ecall from test termination
expected_signature_end:
