#ifndef SOC_REGS_H
#define SOC_REGS_H

#include <stdint.h>

// =============================================================================
// 1TOPS RISC-V SoC Memory-Mapped Register Definitions
// =============================================================================

#define REG32(addr) (*(volatile uint32_t *)(addr))
#define REG16(addr) (*(volatile uint16_t *)(addr))
#define REG8(addr)  (*(volatile uint8_t  *)(addr))

// -----------------------------------------------------------------------------
// Base Addresses
// -----------------------------------------------------------------------------
#define IRAM_BASE           0x80000000
#define DRAM_BASE           0x80010000
#define CLINT_BASE          0x02000000
#define PLIC_BASE           0x0C000000
#define UART_BASE           0x10000000
#define SPI_BASE            0x10040000
#define GPIO_BASE           0x10060000
#define SYSCTRL_BASE        0x10080000
#define ACCEL_SOCKET_BASE   0x30000000   // 16 MB accelerator socket (empty today: reads 0)

// Verification Mailbox / Status Signatures
#define MAILBOX_STATUS_ADDR (DRAM_BASE + 0x7FFC)
#define TOHOST_ADDR         (IRAM_BASE + 0x1000)

#define STATUS_RUNNING      0x00000000
#define STATUS_PASS         0xCAFEBABE
#define STATUS_FAIL         0xDEADBEEF
#define STATUS_READY_PLIC   0x12345678

// -----------------------------------------------------------------------------
// CLINT Registers (Core Local Interruptor)
// -----------------------------------------------------------------------------
#define CLINT_MSIP          REG32(CLINT_BASE + 0x0000)
#define CLINT_MTIMECMP      REG32(CLINT_BASE + 0x4000)
#define CLINT_MTIMECMPH     REG32(CLINT_BASE + 0x4004)
#define CLINT_MTIME         REG32(CLINT_BASE + 0xBFF8)
#define CLINT_MTIMEH        REG32(CLINT_BASE + 0xBFFC)

// -----------------------------------------------------------------------------
// PLIC Registers (Platform-Level Interrupt Controller)
// -----------------------------------------------------------------------------
#define PLIC_PRIO_UART      REG32(PLIC_BASE + 0x000004)
#define PLIC_PRIO_GPIO      REG32(PLIC_BASE + 0x000008)
#define PLIC_PRIO_SPI       REG32(PLIC_BASE + 0x00000C)
#define PLIC_PRIO_SDC       REG32(PLIC_BASE + 0x000010)
#define PLIC_SRC_UART       1U
#define PLIC_SRC_GPIO       2U
#define PLIC_SRC_SPI        3U
#define PLIC_SRC_ACCEL      4U

#define PLIC_ENABLE         REG32(PLIC_BASE + 0x002000)
#define PLIC_THRESHOLD      REG32(PLIC_BASE + 0x200000)
#define PLIC_CLAIM          REG32(PLIC_BASE + 0x200004)

// -----------------------------------------------------------------------------
// GPIO Registers
// -----------------------------------------------------------------------------
#define GPIO_INPUT_VAL      REG32(GPIO_BASE + 0x0000)
#define GPIO_INPUT_EN       REG32(GPIO_BASE + 0x0004)
#define GPIO_OUTPUT_EN      REG32(GPIO_BASE + 0x0008)
#define GPIO_OUTPUT_VAL     REG32(GPIO_BASE + 0x000C)
#define GPIO_RISE_IE        REG32(GPIO_BASE + 0x0018)
#define GPIO_RISE_IP        REG32(GPIO_BASE + 0x001C)
#define GPIO_FALL_IE        REG32(GPIO_BASE + 0x0020)
#define GPIO_FALL_IP        REG32(GPIO_BASE + 0x0024)

// -----------------------------------------------------------------------------
// UART registers, 16550 layout (byte addressing: PADDR[2:0]). R17: basic 8N1 TX / RX UART:
// no FIFOs (FCR writes ignored), no modem registers (MCR / MSR read 0), LCR keeps only DLAB,
// IER bits 1:0 only, LSR bits DR / OE / FE / THRE / TEMT
// -----------------------------------------------------------------------------
#define UART_RBR            REG8(UART_BASE + 0x0000) // Receiver Buffer (R)
#define UART_THR            REG8(UART_BASE + 0x0000) // Transmitter Holding (W)
#define UART_DLL            REG8(UART_BASE + 0x0000) // Divisor Latch LSB (DLAB=1)
#define UART_IER            REG8(UART_BASE + 0x0001) // Interrupt Enable
#define UART_DLM            REG8(UART_BASE + 0x0001) // Divisor Latch MSB (DLAB=1)
#define UART_IIR            REG8(UART_BASE + 0x0002) // Interrupt Ident (R)
#define UART_FCR            REG8(UART_BASE + 0x0002) // FIFO Control (W; ignored since R17)
#define UART_LCR            REG8(UART_BASE + 0x0003) // Line Control
#define UART_MCR            REG8(UART_BASE + 0x0004) // Modem Control (reads 0 since R17)
#define UART_LSR            REG8(UART_BASE + 0x0005) // Line Status
#define UART_MSR            REG8(UART_BASE + 0x0006) // Modem Status (reads 0 since R17)
#define UART_SCR            REG8(UART_BASE + 0x0007) // Scratch

#define UART_LSR_DR         0x01
#define UART_LSR_THRE       0x20
#define UART_LSR_TEMT       0x40

// -----------------------------------------------------------------------------
// SPI Controller Registers
// -----------------------------------------------------------------------------
#define SPI_SCKDIV          REG32(SPI_BASE + 0x0000)
#define SPI_SCKMODE         REG32(SPI_BASE + 0x0004)
#define SPI_CSID            REG32(SPI_BASE + 0x0010)
#define SPI_CSDEF           REG32(SPI_BASE + 0x0014)
#define SPI_CSMODE          REG32(SPI_BASE + 0x0018)
#define SPI_TXDATA          REG32(SPI_BASE + 0x0048)
#define SPI_RXDATA          REG32(SPI_BASE + 0x004C)

#define SPI_CSMODE_AUTO     0
#define SPI_CSMODE_HOLD     2
#define SPI_CSMODE_OFF      3

// -----------------------------------------------------------------------------
// System Controller Registers
// -----------------------------------------------------------------------------
// Offsets as in source/uncore/sysctrl_apb.sv (REG_*)
// R12: SYSCTRL is the reset controller only. BOOT_STATUS (0x08), CLK_CTRL (0x10) and
// SCRATCHPAD (0x14) were removed; those offsets read 0xDEAD_BEEF.
#define SYSCTRL_RESET_CTRL  REG32(SYSCTRL_BASE + 0x0000) // [0] W1: 16-cycle soft core reset pulse, [1] RW: 1 = peripherals in reset, [4] POR W1C, [5] DBG W1C
#define SYSCTRL_SOFT_RESET  SYSCTRL_RESET_CTRL           // old name
#define SYSCTRL_RESET_VEC   REG32(SYSCTRL_BASE + 0x0004) // first fetch after a system / soft core reset (default 0x0000_1000)
#define SYSCTRL_REMAP       REG32(SYSCTRL_BASE + 0x000C) // [0] ROM/RAM remap enable
#define SYSCTRL_SYS_ID      REG32(SYSCTRL_BASE + 0x0018) // read-only 0x170950C1

// -----------------------------------------------------------------------------
// Accelerator socket (0x3000_0000 - 0x30FF_FFFF): rconvcotm AHB slave wrapper
// -----------------------------------------------------------------------------
#define ACCEL_REG(off)           REG32(ACCEL_SOCKET_BASE + (off))
#define ACCEL_DATA(off)          REG32(ACCEL_SOCKET_BASE + ((off) & 0x7CUL))
#define ACCEL_CONTROL            REG32(ACCEL_SOCKET_BASE + 0x0080UL)
#define ACCEL_STATUS             REG32(ACCEL_SOCKET_BASE + 0x0080UL)
#define ACCEL_RESULT             REG32(ACCEL_SOCKET_BASE + 0x0084UL)
#define ACCEL_ID                 REG32(ACCEL_SOCKET_BASE + 0x0088UL)
#define ACCEL_UNUSED             REG32(ACCEL_SOCKET_BASE + 0x008CUL)

#define ACCEL_MAGIC_ID           0x52436F6EUL  // "RCon"

#define ACCEL_CTRL_SW_RST        (1U << 0)
#define ACCEL_CTRL_ERR_CLR       (1U << 1)
#define ACCEL_CTRL_IRQ_RES_EN    (1U << 2)
#define ACCEL_CTRL_IRQ_ERR_EN    (1U << 3)

#define ACCEL_STAT_RES_PEND      (1U << 0)
#define ACCEL_STAT_ERR           (1U << 1)
#define ACCEL_STAT_PARAMS_DONE   (1U << 2)
#define ACCEL_STAT_CLAUSE_DONE   (1U << 3)
#define ACCEL_STAT_WEIGHT_DONE   (1U << 4)
#define ACCEL_STAT_IMG_DONE      (1U << 5)

// -----------------------------------------------------------------------------
// RISC-V CSR Helper Functions
// -----------------------------------------------------------------------------
static inline void set_csr_mstatus(uint32_t bit) {
    __asm__ volatile ("csrs mstatus, %0" : : "r"(bit));
}

static inline void clear_csr_mstatus(uint32_t bit) {
    __asm__ volatile ("csrc mstatus, %0" : : "r"(bit));
}

static inline void set_csr_mie(uint32_t bit) {
    __asm__ volatile ("csrs mie, %0" : : "r"(bit));
}

static inline void clear_csr_mie(uint32_t bit) {
    __asm__ volatile ("csrc mie, %0" : : "r"(bit));
}

static inline void write_csr_mtvec(uint32_t addr) {
    __asm__ volatile ("csrw mtvec, %0" : : "r"(addr));
}

static inline uint32_t read_csr_mcause(void) {
    uint32_t val;
    __asm__ volatile ("csrr %0, mcause" : "=r"(val));
    return val;
}

static inline uint32_t read_csr_mepc(void) {
    uint32_t val;
    __asm__ volatile ("csrr %0, mepc" : "=r"(val));
    return val;
}

// Global Interrupt Enables
#define MSTATUS_MIE         (1 << 3)
#define MIE_MSIE            (1 << 3)
#define MIE_MTIE            (1 << 7)
#define MIE_MEIE            (1 << 11)

// Interrupt Causes
#define MCAUSE_INT_BIT      (1U << 31)
#define CAUSE_MSW_INT       (MCAUSE_INT_BIT | 3)
#define CAUSE_MTIMER_INT    (MCAUSE_INT_BIT | 7)
#define CAUSE_MEXT_INT      (MCAUSE_INT_BIT | 11)

// Test result helper
static inline void pass_test(void) {
    REG32(MAILBOX_STATUS_ADDR) = STATUS_PASS;
    REG32(TOHOST_ADDR)         = 0x1;
    while (1) {
        __asm__ volatile ("wfi");
    }
}

static inline void fail_test(uint32_t err_code) {
    REG32(MAILBOX_STATUS_ADDR) = STATUS_FAIL;
    REG32(TOHOST_ADDR)         = (err_code << 1) | 1;
    while (1) {
        __asm__ volatile ("wfi");
    }
}

#endif // SOC_REGS_H

