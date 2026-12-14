# Advanced Peripheral Verification Guide via Hardware Debugger

This guide outlines advanced, systematic methods to verify every memory-mapped peripheral on the **1TOPS SoC** using the integrated **Dual-Protocol Hardware Debugger (ADP)** over **HTerm** (or the Python CLI `sw/dbg_cli.py`).

Because the on-chip debugger is an independent **AHB-Lite Bus Master**, you have two powerful testing paradigms:
1. **Zero-Instruction Direct MMIO Probing (Peeking & Poking)**: Driving peripheral state machines, FIFOs, and internal loopbacks directly from the serial terminal while the CPU core is halted—*without compiling or running any RISC-V code*.
2. **Debugger-Coordinated Stimulus Injection & Profiling**: Running small, targeted RV32I micro-programs while using the debugger as an asynchronous event injector (e.g. triggering interrupts, polling hardware status, measuring clock latency).

---

## Table of Contents
1. [Physical Memory & Peripheral Register Map](#1-physical-memory--peripheral-register-map)
2. [ADP Debugger Command Cheat Sheet](#2-adp-debugger-command-cheat-sheet)
3. [Method 1: 16550 UART Internal Hardware Loopback & Scratchpad (Zero-CPU)](#method-1-16550-uart-internal-hardware-loopback--scratchpad-zero-cpu)
4. [Method 2: CLINT Real-Time Clock & 64-Bit Carry Propagation (Zero-CPU)](#method-2-clint-real-time-clock--64-bit-carry-propagation-zero-cpu)
5. [Method 3: Live Software Interrupt Injection & Trap Handling (`MSIP`)](#method-3-live-software-interrupt-injection--trap-handling-msip)
6. [Method 4: GPIO Output Polarity Inversion & Edge Flag Verification](#method-4-gpio-output-polarity-inversion--edge-flag-verification)
7. [Method 5: SPI FIFO Backpressure & Watermark Threshold Verification](#method-5-spi-fifo-backpressure--watermark-threshold-verification)
9. [Quick-Reference Summary Table](#9-quick-reference-summary-table)

---

## 1. Physical Memory & Peripheral Register Map

| Peripheral / Space | Base Address | Range / Size | Purpose | Source Reference |
| :--- | :--- | :--- | :--- | :--- |
| **Boot ROM** | `0x0000_1000` | 4 KB | Reset execution / bootloader | [`../source/uncore/rom_ahb.sv`](file:///home/23EC01043/Desktop/cores/Ganesh_CVW/1tops_soc/1tops_soc/source/uncore/rom_ahb.sv) |
| **CLINT** | `0x0200_0000` | 64 KB | Software interrupts (`msip`), Timer (`mtime`, `mtimecmp`) | [`../source/uncore/clint_apb.sv`](file:///home/23EC01043/Desktop/cores/Ganesh_CVW/1tops_soc/1tops_soc/source/uncore/clint_apb.sv) |
| **Post-Mortem Debug** | `0x0B00_0000` | 4 KB | Post-Mortem GPRs, CSRs, Micro-Trace & Crash Latches | [`../source/debugger/core_debug_ahb.v`](file:///home/23EC01043/Desktop/cores/Ganesh_CVW/1tops_soc/1tops_soc/source/debugger/core_debug_ahb.v) |
| **PLIC** | `0x0C00_0000` | 64 MB | Platform-Level Interrupt Controller | [`../source/uncore/plic_apb.sv`](file:///home/23EC01043/Desktop/cores/Ganesh_CVW/1tops_soc/1tops_soc/source/uncore/plic_apb.sv) |
| **16550 UART** | `0x1000_0000` | 8 Bytes | TI PC16550D UART with FIFOs & Loopback | [`../source/uncore/uart_apb.sv`](file:///home/23EC01043/Desktop/cores/Ganesh_CVW/1tops_soc/1tops_soc/source/uncore/uart_apb.sv) |
| **SPI Controller** | `0x1004_0000` | 4 KB | SiFive FU540-compatible SPI master | [`../source/uncore/spi_apb.sv`](file:///home/23EC01043/Desktop/cores/Ganesh_CVW/1tops_soc/1tops_soc/source/uncore/spi_apb.sv) |
| **GPIO** | `0x1006_0000` | 4 KB window | 32-bit GPIO with edge and level interrupts (no XOR register) | [`../source/uncore/gpio_apb.sv`](file:///home/23EC01043/Desktop/cores/Ganesh_CVW/1tops_soc/1tops_soc/source/uncore/gpio_apb.sv) |
| **Accelerator socket** | `0x3000_0000` | 16 MB | Reserved for a future accelerator; empty today (OKAY, reads 0) | `source/main/soc/riscv_soc_ahb.v` |
| **Instruction RAM (IRAM)** | `0x8000_0000` | 32 KB | CPU code execution space (Reset Vector) | [`../source/uncore/ram_ahb.sv`](file:///home/23EC01043/Desktop/cores/Ganesh_CVW/1tops_soc/1tops_soc/source/uncore/ram_ahb.sv) |
| **Data RAM (DRAM)** | `0x8001_0000` | 32 KB | Scratchpad variables, stack, I/O mailboxes | [`../source/uncore/ram_ahb.sv`](file:///home/23EC01043/Desktop/cores/Ganesh_CVW/1tops_soc/1tops_soc/source/uncore/ram_ahb.sv) |

---

## 2. ADP Debugger Command Cheat Sheet

In HTerm (115200 Baud, 8-N-1, Send on Enter = `CR`):

| Command | Syntax | Description | Example |
| :--- | :--- | :--- | :--- |
| **Halt CPU** | `C 0202` | Freezes CPU pipeline stages in place without modifying registers | `C 0202` (LED 0 turns ON) |
| **Resume CPU** | `C 0201` | Resumes core execution from current PC | `C 0201` (LED 0 turns OFF) |
| **Reset CPU** | `C 0101` $\rightarrow$ `C 0102` | Asserts then deasserts core CPU reset | `C 0101` then `C 0102` |
| **Set Address** | `A <hex_addr>` | Sets internal 32-bit AHB bus address pointer | `A 10000000` |
| **Write Word** | `W <hex_val>` | Writes 32-bit word to current address, auto-increments address | `W 000000A5` |
| **Read Word** | `R` | Reads 32-bit word from current address | `R` $\rightarrow$ replies `R 0x...` |
| **Fill Memory**| `V <val>` then `F <cnt>`| Fills `<cnt>` words with value `<val>` | `V 00000000` then `F 200` |
| **Upload Binary**| `U <byte_count>` | Streams `<byte_count>` raw bytes into memory | `U 4c` |

---

## Method 1: 16550 UART Internal Hardware Loopback & Scratchpad (Zero-CPU)

> [!WARNING]
> **R17 (2026-12-14): the UART is now a basic 8N1 TX / RX UART** with the 16550 register layout. It has no internal loopback (`MCR` reads 0 and ignores writes), no FIFOs (`FCR` writes are ignored), no modem pins and no parity / word-length / stop-bit options (`LCR` keeps only `DLAB`). In this method only the scratchpad steps, the divisor latches, `THR` / `RBR` and `LSR` (`DR`, `OE`, `FE`, `THRE`, `TEMT`) still apply; to receive, wire `UARTSout` (JA2) to `UARTSin` (JA1) instead of using `MCR[4]`. Part C (modem pins) no longer exists.

### Principle
The integrated 16550 UART (`uartPC16550D.sv`) provides an internal **Loopback Diagnostic Mode** triggered by Bit 4 of the Modem Control Register (`MCR[4] = 1`). When active:
- Transmit output is internally connected directly to the receive input.
- External UART pins are disconnected.
- Output control signals (`RTS`, `DTR`, `OUT1`, `OUT2`) are internally looped to input control signals (`CTS`, `DSR`, `RI`, `DCD`).
- You can write a byte into the transmitter, watch the status register flag change, and read the byte out of the receiver—**all directly from HTerm without external wiring**.

### Register Offsets (Base: `0x1000_0000`)
- `0x1000_0000` (`+0`): Receiver Buffer (`RBR`, read) / Transmitter Holding Register (`THR`, write)
- `0x1000_0001` (`+1`): Interrupt Enable Register (`IER`)
- `0x1000_0002` (`+2`): FIFO Control Register (`FCR`, write)
- `0x1000_0003` (`+3`): Line Control Register (`LCR`, bit 7 = `DLAB`)
- `0x1000_0004` (`+4`): Modem Control Register (`MCR`, bit 4 = `LOOPBACK`)
- `0x1000_0005` (`+5`): Line Status Register (`LSR`, bit 0 = `DR` Data Ready, bit 5 = `THRE` Transmitter Empty)
- `0x1000_0007` (`+7`): Scratchpad Register (`SCR`)

---

### Step-by-Step HTerm Procedure

#### Part A: Bus Verification via Scratchpad Register (`SCR`)
The scratchpad register retains any 8-bit value written to it and has no effect on UART operations.

> [!IMPORTANT]
> **UART Size Requirement**: The on-chip address decoder (`adrdecs.sv`) strictly limits UART access to **8-bit bytes** (`SizeMask = 4'b0001`). 
> - Always use **2-digit hex values** for writes (`W 55`, not `W 00000055`), which generates `HSIZE = 3'b000` (8-bit byte).
> - Always specify count **`1`** for reads (`R 1`, not bare `R`), which commands the debugger to execute an 8-bit byte read instead of defaulting to a 32-bit word read.

1. **Halt CPU**:
   ```text
   C 0202
   ```
2. **Write alternating bit pattern `0x55`**:
   ```text
   A 10000007
   W 55
   ```
   *Expected Response*: `W 0x55` (and address auto-increments to `0x10000008`).
3. **Read back**:
   ```text
   A 10000007
   R 1
   ```
   *Expected Response*: `R 0x55`.
4. **Write complementary bit pattern `0xAA`**:
   ```text
   A 10000007
   W aa
   ```
   *Expected Response*: `W 0xAA`.
5. **Read back**:
   ```text
   A 10000007
   R 1
   ```
   *Expected Response*: `R 0xAA`.

> [!NOTE]
> If Part A succeeds, you have verified the APB bridge, peripheral clocking, and subword write strobes (`HWSTRB`) to the UART block.

#### Part B: Loopback Data Transmission & Reception
1. **Enable Internal Loopback Mode** (`MCR[4] = 1`):
   ```text
   A 10000004
   W 10
   ```
2. **Verify Line Status Register (`LSR`) Initial State**:
   ```text
   A 10000005
   R 1
   ```
   *Expected*: Bit 0 (`DR` - Data Ready) is `0`. Bit 5 (`THRE` - Transmitter Holding Register Empty) is `1` (e.g. `0x60`).
3. **Transmit Test Character `0xA5` via `THR`**:
   ```text
   A 10000000
   W a5
   ```
4. **Check Line Status Register (`LSR`)**:
   ```text
   A 10000005
   R 1
   ```
   *Expected*: Bit 0 is now `1` (`0x61` or `0x01`), confirming character received and sitting in FIFO.
5. **Read Received Character from `RBR`**:
   ```text
   A 10000000
   R 1
   ```
   *Expected Response*: `R 0xA5`.
6. **Confirm `LSR` Cleared**:
   ```text
   A 10000005
   R 1
   ```
   *Expected*: Bit 0 returned to `0` because reading `RBR` pops the FIFO.

---

#### Part C: External Modem Pins (R13, Basys 3 PMOD JA / LEDs) — REMOVED in R17 (kept for reference)
Since R13 the 16550 modem pins are real SoC pins. Basys 3 mapping (all active low):

| Signal | Direction | Basys 3 | 16550 register bit |
|---|---|---|---|
| `UARTRTSb` (RTS#) | out | PMOD JA pin 3 (J2) | `MCR[1]` = 1 drives it low |
| `UARTCTSb` (CTS#) | in, pull-down | PMOD JA pin 4 (G2) | `MSR[4]` = 1 when low |
| `UARTDTRb` (DTR#) | out | PMOD JA pin 7 (H1) | `MCR[0]` = 1 drives it low |
| `UARTDSRb` (DSR#) | in, pull-up | PMOD JA pin 8 (K2) | `MSR[5]` = 1 when low |
| `UARTDCDb` (DCD#) | in, pull-up | PMOD JA pin 9 (H2) | `MSR[7]` = 1 when low |
| `UARTRIb` (RI#) | in, pull-up | PMOD JA pin 10 (G3) | `MSR[6]` = 1 when low |
| `UARTOUT1b` (OUT1#) | out | LED2 (U19), lit when asserted | `MCR[2]` |
| `UARTOUT2b` (OUT2#) | out | LED3 (V19), lit when asserted | `MCR[3]` |

Clear loopback first (Part B leaves `MCR[4] = 1`, which disconnects the pins):
1. **Assert DTR#, RTS#, OUT1#, OUT2#** (loopback off):
   ```text
   A 10000004
   W 0f
   ```
   *Expected*: LED2 and LED3 on; JA pin 3 and pin 7 at 0 V (measure, or wire to a USB-UART dongle's CTS/DSR).
2. **Release them**:
   ```text
   A 10000004
   W 00
   ```
   *Expected*: LED2 and LED3 off; JA pins 3 and 7 at 3.3 V.
3. **Read the Modem Status Register (`MSR`, `+6`)** with nothing wired to JA4/7–10:
   ```text
   A 10000006
   R 1
   ```
   *Expected*: bits 7:4 = `0001` (CTS# pulled low = asserted, DSR#/RI#/DCD# pulled high = inactive), e.g. `R 0x10` or `R 0x11` (bit 0 is the "CTS changed" flag, cleared by this read).
4. **Drive DCD# low** (jumper JA pin 9 to GND) and read `MSR` again: bit 7 = 1 and bit 3 (delta DCD) = 1. With `IER[3] = 1` this also raises the UART interrupt (modem status, `IIR = 0x00`).

> [!NOTE]
> The 16550 has no automatic flow control: CTS# does not stop the transmitter. Software that needs hardware handshaking reads `MSR` (or enables the modem status interrupt) and drives RTS# through `MCR[1]`.

---

## Method 2: CLINT Real-Time Clock & 64-Bit Carry Propagation (Zero-CPU)

### Principle
The Core Local Interruptor (`clint_apb.sv`) implements the RISC-V privileged specification `mtime` and `mtimecmp` registers:
- `mtime` ticks autonomously from the internal timebase/system clock.
- When `mtime >= mtimecmp`, the hardware timer interrupt line `MTimerInt` asserts to the CPU core.
- You can verify timebase rate, 64-bit carry propagation, and timer interrupt assertion directly from HTerm without code execution.

### Register Offsets (Base: `0x0200_0000`)
- `0x0200_0000`: `MSIP` (Machine Software Interrupt Pending, bit 0)
- `0x0200_4000`: `MTIMECMP` Lower 32 bits
- `0x0200_4004`: `MTIMECMP` Upper 32 bits
- `0x0200_BFF8`: `MTIME` Lower 32 bits
- `0x0200_BFFC`: `MTIME` Upper 32 bits

---

### Step-by-Step HTerm Procedure

#### Part A: Differential Rate Check (Proving the Clock is Running)
1. **Halt CPU**:
   ```text
   C 0202
   ```
2. **Read initial `mtime`**:
   ```text
   A 0200bff8
   R
   ```
   *(Record value $T_1$, e.g. `0x0024A100`).*
3. **Wait ~2 to 3 seconds**, then issue `R` again:
   ```text
   R
   ```
   *(Record value $T_2$, e.g. `0x061D8A40`).*
4. **Calculate rate**:
   $$\Delta T = T_2 - T_1$$
   Dividing $\Delta T$ by elapsed real time will match your MMCM clock frequency ($50\text{ MHz}$ or configured prescaler rate).

#### Part B: 64-Bit Rollover & Carry Propagation Test
Peripherals often suffer bugs when counter lower words roll over from `0xFFFF_FFFF` to `0x0000_0000`. Test this directly:
1. **Set `mtime` upper word to zero**:
   ```text
   A 0200bffc
   W 00000000
   ```
2. **Set `mtime` lower word 32 ticks before rollover**:
   ```text
   A 0200bff8
   W ffffffe0
   ```
3. **Wait 1 second**, then read upper word:
   ```text
   A 0200bffc
   R
   ```
   *Expected Response*: `R 0x00000001` (confirming that the carry bit propagated smoothly into the high register).

---

## Method 3: Live Software Interrupt Injection & Trap Handling (`MSIP`)

### Principle
Testing interrupt logic normally requires waiting for external pins. However, writing `1` to `CLINT_MSIP` (`0x0200_0000`) directly asserts the core's **Machine Software Interrupt line (`MSwInt`)**.

By placing the core in an idle `wfi` loop, you can inject an interrupt on-demand from HTerm and verify that:
1. The CPU branches to `mtvec`.
2. The trap handler executes and writes a token to DMem (`0x8001_0010`).
3. The core cleans up and returns via `mret`.

---

### Assembly Test Program: `trap_test.S`

Save the following assembly program as `../software/trap_test.S`:

```assembly
# trap_test.S - Live Software Interrupt Trap Verification
.section .text
.globl _start

_start:
    # 1. Write Boot Signature to Data RAM (0x80010000 = 0xAA)
    lui   s0, 0x80010
    li    t0, 0xaa
    sw    t0, 0x000(s0)

    # 2. Clear Mailbox in Data RAM (0x80010010 = 0, 0x80010014 = 0)
    sw    zero, 0x010(s0)
    sw    zero, 0x014(s0)

    # 3. Initialize trap vector to handle_trap (Direct Mode)
    la    t0, handle_trap
    csrw  mtvec, t0

    # 4. Enable Machine Software Interrupts (mie.MSIE = bit 3)
    li    t1, 0x08
    csrs  mie, t1

    # 5. Enable Global Interrupts (mstatus.MIE = bit 3)
    csrsi mstatus, 0x08

    # 6. Write Ready Signature to Data RAM (0x80010000 = 0xBB)
    #    Confirms interrupts are armed and CPU is entering wait loop!
    li    t0, 0xbb
    sw    t0, 0x000(s0)

wait_loop:
    # 7. Wait For Interrupt
    wfi
    j     wait_loop

# -------------------------------------------------------------
# Trap Handler
# -------------------------------------------------------------
.align 4
handle_trap:
    # In RISC-V, Interrupt mcause has bit 31 set!
    # For Machine Software Interrupt, mcause = 0x80000003 (not 3)
    csrr  t2, mcause

    # Record raw mcause in Data RAM at 0x80010014 for diagnostics
    lui   t0, 0x80010
    sw    t2, 0x014(t0)

    # Verify cause is Machine Software Interrupt (0x80000003)
    li    t3, 0x80000003
    bne   t2, t3, trap_exit

    # Increment Mailbox at 0x80010010 (indicates handler executed)
    lw    t4, 0x010(t0)
    addi  t4, t4, 1
    sw    t4, 0x010(t0)

    # Clear MSIP in CLINT (Address 0x02000000 = 0) to acknowledge interrupt
    lui   t5, 0x02000
    sw    zero, 0x000(t5)

trap_exit:
    mret
```

### Build & Deploy Walkthrough

1. **Compile & Extract Binary**:
   ```bash
   cd ../software
   riscv-none-elf-gcc -march=rv32i_zicsr -mabi=ilp32 -nostartfiles -nostdlib -T link.ld trap_test.S -o trap_test.elf
   riscv-none-elf-objcopy -O binary --only-section=.text trap_test.elf trap_test.bin
   cp trap_test.bin ../fpga/
   ```

2. **Check Binary Size**:
   ```bash
   python3 -c "import os; s = os.path.getsize('trap_test.bin'); print(f'Size: {s} bytes (hex: 0x{s:x})')"
   ```
   *(Output is 120 bytes, which is `0x78` bytes).*

3. **In HTerm**:
   ```text
   C 0202              # Halt CPU
   A 80000000          # Point to IRAM
   V 00000000          # Zero out IRAM
   F 200
   A 80000000
   U 78                # Send File -> trap_test.bin (0x78 = 120 bytes)
   C 0201              # Resume CPU
   C 0101              # Reset CPU
   C 0102
   ```
   *(Core boots and sets `0x80010000 = 0xBB`, then idles in `wait_loop`).*

4. **Sanity Check Core Running**:
   ```text
   C 0202              # Halt CPU
   A 80010000          # Check CPU Boot Signature
   R
   C 0201              # Resume CPU
   ```
   *Expected Response*: `R 0x000000BB` (proves the core successfully booted and armed interrupts!).

5. **Inject Software Interrupt**:
   ```text
   A 02000000
   W 00000001
   ```
   *(Asserts `MSIP` $\rightarrow$ Core immediately enters `handle_trap`, records `mcause` to `0x80010014`, increments mailbox at `0x80010010`, clears `MSIP`, and returns).*

6. **Verify Execution**:
   ```text
   C 0202              # Halt CPU
   A 80010010          # Check DMem mailbox
   R
   ```
   *Expected Response*: `R 0x00000001`!
   ```text
   A 80010014          # Check trapped mcause
   R
   ```
   *Expected Response*: `R 0x80000003` (confirms Machine Software Interrupt).
   
7. **Repeat Test**:
   Write `W 00000001` to `0x02000000` again, resume core, halt, and read `0x80010010`. The value will increment to `R 0x00000002`.

---

## Method 4: GPIO Output Polarity Inversion & Edge Flag Verification

> [!WARNING]
> **`GPIO_OUT_XOR` is not implemented** in the current `source/uncore/gpio_apb.sv`. Offset `+0x40` reads 0 and ignores writes, so the polarity-inversion steps below will not behave as described. Only the edge/level interrupt checks apply. Rise/fall pending bits are sticky (write 1 to clear); high/low pending bits follow the pin level live.

### Principle
The GPIO controller (`gpio_apb.sv`) implements SiFive FE310-style features including:
- ~~Dynamic output polarity inversion (`GPIO_OUT_XOR`)~~ (not implemented).
- Edge and level interrupt status registers (`GPIO_RISE_IP`, `GPIO_FALL_IP`, `GPIO_HIGH_IP`, `GPIO_LOW_IP`).

You can verify the GPIO internal inversion and edge capture logic entirely over HTerm.

### Register Offsets (Base: `0x1006_0000`)
- `0x1006_0000` (`+0x00`): `GPIO_INPUT_VAL` (Read pin state)
- `0x1006_0004` (`+0x04`): `GPIO_INPUT_EN`
- `0x1006_0008` (`+0x08`): `GPIO_OUTPUT_EN`
- `0x1006_000C` (`+0x0C`): `GPIO_OUTPUT_VAL`
- `0x1006_0018` (`+0x18`): `GPIO_RISE_IE` (Rise Interrupt Enable)
- `0x1006_001C` (`+0x1C`): `GPIO_RISE_IP` (Rise Interrupt Pending - write 1 to clear)
- ~~`0x1006_0040` (`+0x40`): `GPIO_OUT_XOR` (Output Polarity Inversion)~~ (not implemented)

---

### Step-by-Step HTerm Procedure

1. **Halt CPU**:
   ```text
   C 0202
   ```
2. **Enable Outputs on lower 8 pins**:
   ```text
   A 10060008
   W 000000ff
   ```
3. **Write test pattern `0xAA` to `GPIO_OUTPUT_VAL`**:
   ```text
   A 1006000c
   W 000000aa
   ```
4. **Read back `GPIO_OUTPUT_VAL`**:
   ```text
   A 1006000c
   R
   ```
   *Expected*: `R 0x000000AA`.
5. **Invert Polarity with `GPIO_OUT_XOR`**:
   ```text
   A 10060040
   W 000000ff
   ```
   *(Internally XORs the output value with `0xFF`: `0xAA ^ 0xFF = 0x55`).*
6. **Verify Input Loopback (if `P.GPIO_LOOPBACK_TEST` is configured)**:
   ```text
   A 10060004        # Enable inputs
   W 000000ff
   A 10060000        # Read GPIO_INPUT_VAL
   R
   ```
   *Expected*: Returns the inverted output value (`0x00000055`).

---

## Method 5: SPI FIFO Backpressure & Watermark Threshold Verification

### Principle
The SPI controller (`spi_apb.sv`) features synchronous 8-byte transmit and receive FIFOs with watermark threshold interrupt logic:
- When writing to `SPI_TXDATA` (`0x1004_0048`), Bit 31 is the `TX FIFO FULL` status flag.
- When the FIFO fills completely, Bit 31 asserts (`1`).
- `SPI_TXMARK` (`0x1004_0050`) sets the watermark count that triggers a pending interrupt flag in `SPI_IP` (`0x1004_0074`) when the FIFO falls below the threshold.

### Register Offsets (Base: `0x1004_0000`)
- `0x1004_0000` (`+0x00`): `SPI_SCKDIV` (Clock divider)
- `0x1004_0048` (`+0x48`): `SPI_TXDATA` (Bits 7:0 = Data; Bit 31 = `FIFO FULL`)
- `0x1004_004C` (`+0x4C`): `SPI_RXDATA` (Bits 7:0 = Data; Bit 31 = `FIFO EMPTY`)
- `0x1004_0050` (`+0x50`): `SPI_TXMARK` (Transmit Watermark Level: 0 to 7)
- `0x1004_0070` (`+0x70`): `SPI_IE` (Interrupt Enable)
- `0x1004_0074` (`+0x74`): `SPI_IP` (Interrupt Pending: Bit 0 = TX Watermark, Bit 1 = RX Watermark)

---

---

### Step-by-Step HTerm Procedure

#### Part A: Zero-CPU Internal Loopback Verification via `SPI_RXDATA`
Because `P.SPI_LOOPBACK_TEST = 1` is configured in hardware, the SPI transmitter's output pin (`SPIOut`) is internally connected to the receive shift register (`ShiftIn`). 

> [!NOTE]
> **Why `SPI_TXDATA` reads `0x00000000` over HTerm**:
> Even with the slowest divider (`SckDiv = 0x0FFF`), the SPI controller transmits each byte in $1.31\text{ ms}$ ($8 \times 2 \times 4096 / 50\text{ MHz}$). Because typing or sending commands over UART at 115200 baud takes $>5\text{ ms}$ per command, the TX FIFO transmits each byte and empties before the next write arrives! The transmitted bytes are not lost—they are sitting in the synchronous **RX FIFO**!

1. **Halt CPU**:
   ```text
   C 0202
   ```
2. **Configure slow clock divider**:
   ```text
   A 10040000
   W 00000fff
   ```
3. **Transmit Test Bytes to `SPI_TXDATA`**:
   ```text
   A 10040048
   W 00000011
   A 10040048
   W 00000022
   A 10040048
   W 00000033
   A 10040048
   W 00000044
   ```
   *(Each byte is serialized, looped back, and pushed into `rxFIFO`).*

4. **Verify Received Loopback Data in `SPI_RXDATA` (`0x1004_004C`)**:
   Bit 31 is `ReceiveFIFOEmpty` (`0` = valid byte available, `1` = empty). Reading this address pops the FIFO:
   ```text
   A 1004004c
   R
   ```
   *Expected Response*: `R 0x00000011` (Bit 31 = 0, Byte 1 = 0x11).
   ```text
   A 1004004c
   R
   ```
   *Expected Response*: `R 0x00000022` (Byte 2).
   ```text
   A 1004004c
   R
   ```
   *Expected Response*: `R 0x00000033` (Byte 3).
   ```text
   A 1004004c
   R
   ```
   *Expected Response*: `R 0x00000044` (Byte 4).
   ```text
   A 1004004c
   R
   ```
   *Expected Response*: `R 0x80000000` (Bit 31 = 1 confirms FIFO has been completely popped and is now empty!).

---

#### Part B: True Hardware Saturation & TX FIFO Full Verification (`spi_test.bin`)
To catch Bit 31 of `SPI_TXDATA` (`TransmitFIFOFull = 1`), writes must occur faster than the $1.31\text{ ms}$ transmission rate. The dedicated micro-program `spi_test.bin` executes 8 consecutive stores in **320 nanoseconds**, samples `SPI_TXDATA`, and writes the result to Data RAM (`0x8001_0000`).

1. **Upload `spi_test.bin` (124 bytes = `0x7c`)**:
   ```text
   C 0202              # Halt CPU
   A 80000000
   V 00000000
   F 200
   A 80000000
   U 7c                # Send File -> spi_test.bin (0x7c = 124 bytes)
   C 0201              # Resume CPU
   C 0101              # Reset CPU
   C 0102
   ```

2. **Wait ~1 second**, then halt and inspect results:
   ```text
   C 0202              # Halt CPU
   A 80010000          # Check Sampled SPI_TXDATA
   R
   ```
   *Expected Response*: `R 0x80000000` (Bit 31 = 1 proves TX FIFO hit full saturation!).

   ```text
   A 80010004          # Check First Received Loopback Byte
   R
   ```
   *Expected Response*: `R 0x00000011` (proves data serialized and looped back successfully).

---

## 9. Quick-Reference Summary Table

| Test Target | Address | Method | Diagnostic Objective |
| :--- | :--- | :--- | :--- |
| **UART Scratchpad** | `0x1000_0007` | Zero-CPU Write/Read (`W 55`, `W AA`) | APB bus bridge integrity & `HWSTRB` subword decoding |
| **UART Loopback** | `0x1000_0004` | `MCR[4]=1`, write `THR`, poll `LSR` | Baud generator, serializer, RX/TX FIFOs |
| **CLINT Rate** | `0x0200_BFF8` | Differential read over 2 seconds | 50 MHz clock tree liveness while CPU halted |
| **CLINT Rollover** | `0x0200_BFFC` | Pre-load `0xFFFF_FFE0`, read high word | 64-bit counter ripple / carry propagation |
| **CLINT Trap** | `0x0200_0000` | Write `1` to `MSIP` while CPU in `wfi` | Live interrupt injection, `mtvec`, CSR trap entry |
| **GPIO Polarity** *(not implemented)* | `0x1006_0040` | Write `OUT_XOR`, read loopback/output | Output inversion XOR logic without wiring |
| **SPI Backpressure** | `0x1004_0048` | Burst 8 writes to `TXDATA`, check bit 31 | Hardware FIFO saturation & flow-control |
| **Latency Profiler**| `0x3000_0000` | Differential `mtime` wrap around MMIO | Cycle-accurate hardware profiling |
