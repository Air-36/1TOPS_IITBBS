# Subsystem 05: Peripherals & Accelerator IP Socket Verification

This subsystem contains dedicated self-checking verification tests for all SoC uncore peripherals and accelerator IP socket integrated via the AMBA AHB/APB interconnect.

---

## 1. Subsystem Architecture Overview

The peripheral subsystem connects to the CPU core via the Uncore subsystem and contains:
1. **GPIO Peripheral ([gpio_apb.sv](file:///home/23EC01043/Desktop/1TOPS/1TOPS_IITBBS/source/uncore/gpio_apb.sv))**:
   - Base Address: `0x1006_0000`.
   - 32 general-purpose I/O pins with direction control (`GPIOEN`), output driver (`GPIOOUT`), input sampling (`GPIOIN`), and interrupt generation.
2. **16550 UART Peripheral ([uart_apb.sv](file:///home/23EC01043/Desktop/1TOPS/1TOPS_IITBBS/source/uncore/uart_apb.sv))**:
   - Base Address: `0x1000_0000`.
   - Full 16550-compatible UART with Transmit/Receive Holding Registers (`RBR`/`THR`), Interrupt Enable Register (`IER`), FIFO Control (`FCR`), Line Control (`LCR`), and Line Status (`LSR`).
3. **CLINT (Core Local Interruptor) ([clint_apb.sv](file:///home/23EC01043/Desktop/1TOPS/1TOPS_IITBBS/source/uncore/clint_apb.sv))**:
   - Base Address: `0x0200_0000`.
   - Implements RISC-V Privileged Architecture `mtime` (64-bit real-time counter) and `mtimecmp` (timer comparator for `MTIP` timer interrupt generation).
4. **PLIC (Platform-Level Interrupt Controller) ([plic_apb.sv](file:///home/23EC01043/Desktop/1TOPS/1TOPS_IITBBS/source/uncore/plic_apb.sv))**:
   - Base Address: `0x0C00_0000`.
   - Routes, prioritizes, and arbitrates external peripheral interrupts (UART, GPIO, SPI) to the CPU core's `MEIP` external interrupt input with priority thresholds and claim/complete handshaking.
5. **System Control Block ([sysctrl_apb.sv](file:///home/23EC01043/Desktop/1TOPS/1TOPS_IITBBS/source/uncore/sysctrl_apb.sv)) & Boot ROM ([rom_ahb.sv](file:///home/23EC01043/Desktop/1TOPS/1TOPS_IITBBS/source/uncore/rom_ahb.sv))**:
   - Base Address: `0x1008_0000` (APB Slot 5).
   - Instantiated at the SoC top (R12): it is the SoC reset controller. It synchronises the pad reset (asynchronous assert, release 2 + 16 clocks later) and drives the system, core and peripheral resets from flops. Registers: `RESET_CTRL` (`0x1008_0000`: [0] soft core reset pulse, [1] peripheral reset, [4] POR / [5] DBG cause flags), programmable reset vector `RESET_VEC` (`0x1008_0004`, wired to the core), address remapping `REMAP_CTRL` (`0x1008_000C`) and `SYS_ID` (`0x1008_0018`). There is no boot pin, no clock gating and no scratchpad.
   - The Boot ROM is the unified SPI stream loader (`software/bootrom_int/bootrom_int.S` + `software/common/loader.S`): it reads a "BOOT" stream from an SPI mode-3 partner, copies it into RAM and jumps to the entry; on error it writes 0xE1 (bad magic) or 0xE2 (bad chunk address) to `0x8001_7FFC`.

---

## 2. Test Suite Details

| Test Target | Target Peripheral | Test Source | Verification Scope |
|-------------|-------------------|-------------|--------------------|
| `test_gpio` | APB GPIO Subsystem | `src/1TOPS_SOC-gpio-01.S` | Full SoC execution: Direction register toggling, pin mask generation, and readback against input stimulus `0xA5A55A5A`. |
| `test_uart` | APB 16550 UART | `src/1TOPS_SOC-uart-01.S` | Full SoC execution: Divisor latch programming, loopback character transmit, FIFO status check, and receive buffer drain. |
| `test_clint` | APB CLINT Timer | `src/1TOPS_SOC-clint-01.S` | Full SoC execution: `mtime` increments, timer interrupt arming via `mtimecmp`, and trap handler dispatch. |
| `test_plic` | APB PLIC Interrupts | `src/1TOPS_SOC-plic-01.S` | Full SoC execution: Priority configuration, interrupt enablement, priority threshold masking, and atomic claim/complete cycle. |
| `test_boot_sysctrl` | System Control & SPI Boot ROM | `tb/tb_sysctrl_boot.sv` | Full SoC execution: synchronised reset release and Boot ROM entry, loader error 0xE1 with no SPI partner, SYSCTRL registers, soft core reset to `RESET_VEC`, peripheral reset and ROM remap, SPI boot of a program into IMEM that then runs (uses the suite 09 `spi_partner_model.sv`). |

---

## 3. How to Run

From this directory:

```bash
# Run all peripheral tests
make test_all

# Run individual peripheral tests
make test_gpio
make test_uart
make test_clint
make test_plic
make test_boot_sysctrl

# Clean build and memory artifacts
make clean
```

All test runs compile libraries and assembly vectors fresh before simulation.
