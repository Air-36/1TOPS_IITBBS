#include "soc_regs.h"

static volatile uint32_t timer_irq_ticks = 0;
static volatile uint32_t sw_irq_ticks = 0;
static volatile uint32_t ext_irq_ticks = 0;

void trap_dispatcher(uint32_t cause, uint32_t epc) {
    if (cause == CAUSE_MTIMER_INT) {
        // Reschedule: 150 cycles from now plus 3x the time this handler has taken since
        // the interrupt fired. A fixed 150 was shorter than the handler with RAM wait
        // states, so the next interrupt was already pending at mret and main() never
        // advanced (interrupt storm).
        uint32_t fired = CLINT_MTIMECMP;
        timer_irq_ticks++;
        uint32_t cur = CLINT_MTIME;
        uint32_t cost = cur - fired;
        CLINT_MTIMECMPH = 0;
        CLINT_MTIMECMP  = cur + 3u * cost + 150u;
    } else if (cause == CAUSE_MSW_INT) {
        sw_irq_ticks++;
        CLINT_MSIP = 0; // Clear software IRQ
    } else if (cause == CAUSE_MEXT_INT) {
        uint32_t id = PLIC_CLAIM;
        ext_irq_ticks++;
        UART_IER = 0x00; // Deassert UART THRE interrupt
        PLIC_CLAIM = id;
    } else {
        fail_test(0xE0 | (cause & 0xF));
    }
}

int main(void) {
    timer_irq_ticks = 0;
    sw_irq_ticks = 0;

    // Schedule initial timer interrupt in 100 cycles
    uint32_t cur = CLINT_MTIME;
    CLINT_MTIMECMPH = 0;              // MTIMECMP resets to all ones: clear the upper half or the timer never fires
    CLINT_MTIMECMP = cur + 100;

    // Enable both Timer and Software interrupts
    set_csr_mie(MIE_MTIE | MIE_MSIE);
    set_csr_mstatus(MSTATUS_MIE);

    // Stress Workload 1: Dense memory load/store operations
    volatile uint32_t *scratch_buf = (volatile uint32_t *)(DRAM_BASE + 0x2000);
    for (int i = 0; i < 64; i++) {
        scratch_buf[i] = i * 17 + 3;
    }

    // Trigger a software interrupt mid-workload
    CLINT_MSIP = 1;

    // Stress Workload 2: Intensive branch and ALU loop under periodic timer interrupts
    uint32_t accumulator = 0;
    for (int i = 0; i < 200; i++) {
        accumulator += scratch_buf[i % 64];
        if (accumulator & 1) {
            accumulator = (accumulator * 3) + 1;
        } else {
            accumulator = accumulator >> 1;
        }
    }

    // Disable interrupts to verify state
    clear_csr_mstatus(MSTATUS_MIE);
    clear_csr_mie(MIE_MTIE | MIE_MSIE);

    // -------------------------------------------------------------------------
    // Stress Workload 3: Simultaneous MEI + MSI, MEI + MTI, and MEI + MSI + MTI
    // (using UART THRE -> PLIC source 1) plus MEI landing during store-dense loop
    // -------------------------------------------------------------------------
    PLIC_PRIO_UART = 2;
    PLIC_ENABLE    = (1U << 1);
    PLIC_THRESHOLD = 0;
    UART_LCR       = 0x03;
    UART_FCR       = 0x07;
    set_csr_mie(MIE_MEIE | MIE_MSIE | MIE_MTIE);

    // 3a: MEI + MSI pending together while MIE=0
    CLINT_MTIMECMPH = 0xFFFFFFFF;
    CLINT_MTIMECMP  = 0xFFFFFFFF;
    UART_IER   = 0x02;
    CLINT_MSIP = 1;
    for (volatile int d = 0; d < 4; d++) {}
    set_csr_mstatus(MSTATUS_MIE);
    for (volatile int d = 0; d < 16; d++) {}
    clear_csr_mstatus(MSTATUS_MIE);

    // 3b: MEI + MTI pending together while MIE=0
    UART_IER        = 0x02;
    CLINT_MTIMECMPH = 0;
    CLINT_MTIMECMP  = 0;
    for (volatile int d = 0; d < 4; d++) {}
    set_csr_mstatus(MSTATUS_MIE);
    for (volatile int d = 0; d < 16; d++) {}
    clear_csr_mstatus(MSTATUS_MIE);

    // 3c: All 3 (MEI + MSI + MTI) pending together while MIE=0
    UART_IER        = 0x02;
    CLINT_MSIP      = 1;
    CLINT_MTIMECMPH = 0;
    CLINT_MTIMECMP  = 0;
    for (volatile int d = 0; d < 4; d++) {}
    set_csr_mstatus(MSTATUS_MIE);
    for (volatile int d = 0; d < 16; d++) {}
    clear_csr_mstatus(MSTATUS_MIE);

    // 3d: MEI landing on store instructions (write to scratch_dummy, not scratch_buf[0..63])
    CLINT_MTIMECMPH = 0xFFFFFFFF;
    CLINT_MTIMECMP  = 0xFFFFFFFF;
    volatile uint32_t scratch_dummy = 0;
    for (int k = 0; k < 6; k++) {
        set_csr_mstatus(MSTATUS_MIE);
        UART_IER = 0x02;
        __asm__ volatile (
            "sw zero, 0(%0)\n\t"
            "sw zero, 0(%0)\n\t"
            "sw zero, 0(%0)\n\t"
            "sw zero, 0(%0)\n\t"
            "sw zero, 0(%0)\n\t"
            "sw zero, 0(%0)\n\t"
            : : "r"(&scratch_dummy) : "memory"
        );
        clear_csr_mstatus(MSTATUS_MIE);
        UART_IER = 0x00;
    }

    clear_csr_mie(MIE_MEIE | MIE_MSIE | MIE_MTIE);
    if (ext_irq_ticks == 0) {
        fail_test(3);
    }

    // Verify interrupts occurred during execution
    if (timer_irq_ticks == 0) {
        fail_test(1); // No timer IRQ fired during workload
    }
    if (sw_irq_ticks == 0) {
        fail_test(2); // No SW IRQ handled
    }

    // Verify buffer data integrity after multiple interrupts
    for (int i = 0; i < 64; i++) {
        if (scratch_buf[i] != (uint32_t)(i * 17 + 3)) {
            fail_test(0x30 + (i & 0xF));
        }
    }

    pass_test();
    return 0;
}

