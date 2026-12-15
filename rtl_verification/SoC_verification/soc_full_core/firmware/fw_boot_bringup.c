#include "soc_regs.h"

// Dummy trap dispatcher for tests that don't expect interrupts
void trap_dispatcher(uint32_t cause, uint32_t epc) {
    fail_test(0xEE); // Unexpected trap
}

int main(void) {
    // 1. Basic CPU Arithmetic Sanity Check
    volatile uint32_t a = 1234;
    volatile uint32_t b = 5678;
    volatile uint32_t sum = a + b;
    if (sum != 6912) {
        fail_test(1);
    }

    // 2. SysCtrl register R/W through the APB bridge (R12: the scratchpad was removed;
    //    RESET_VEC is a plain RW register that only matters at the next soft core reset,
    //    so it is restored afterwards). SYS_ID is read-only.
    uint32_t rv = SYSCTRL_RESET_VEC;
    SYSCTRL_RESET_VEC = 0xA55A1234;
    if (SYSCTRL_RESET_VEC != 0xA55A1234) {
        fail_test(2);
    }
    SYSCTRL_RESET_VEC = 0x5AA54321;
    if (SYSCTRL_RESET_VEC != 0x5AA54321) {
        fail_test(3);
    }
    SYSCTRL_RESET_VEC = rv;
    if (SYSCTRL_SYS_ID != 0x170950C1) {
        fail_test(6);
    }

    // 3. Empty accelerator socket (0x3000_0000): decoded, writes ignored, reads 0
    ACCEL_REG(0x0) = 123;
    if (ACCEL_REG(0x0) != 0) {
        fail_test(4);
    }
    if (ACCEL_REG(0x00FFFFFC) != 0) {
        fail_test(5);
    }

    // 4. Memory Walking Ones & March Test on Data RAM
    volatile uint32_t *dram_test_ptr = (volatile uint32_t *)(DRAM_BASE + 0x1000);
    for (int bit = 0; bit < 32; bit++) {
        uint32_t pattern = (1U << bit);
        dram_test_ptr[bit] = pattern;
    }
    for (int bit = 0; bit < 32; bit++) {
        uint32_t expected = (1U << bit);
        if (dram_test_ptr[bit] != expected) {
            fail_test(0x10 + bit);
        }
    }

    // 5. Memory March Test (Incremental pattern write and verify)
    for (int i = 0; i < 128; i++) {
        dram_test_ptr[i] = 0x55AA0000 + i;
    }
    for (int i = 0; i < 128; i++) {
        if (dram_test_ptr[i] != (0x55AA0000 + i)) {
            fail_test(0x30 + (i & 0xF));
        }
    }

    // All tests passed
    pass_test();
    return 0;
}

