// =============================================================================
// fw_rconvcotm.c
// Full-SoC integration, PLIC source-4 interrupt, and corner-case firmware test
// for the rconvcotm AHB slave accelerator at 0x3000_0000.
// =============================================================================
#include "soc_regs.h"
#include "tm_model_data.h"
#include "tm_test_data.h"

// Deterministic hardware predictions of the trained 140-clause TM model on the
// 15 MNIST images (image index 8 / 1-based Image 9 has label_mem[8]==5 while
// the trained model itself outputs class 4, 14/15 = 93.3% dataset accuracy).
static const uint8_t expected_hw_pred[NUM_TEST_IMGS] = {
    7, 2, 1, 0, 4, 1, 4, 9, 4, 9, 0, 6, 9, 0, 1
};

static volatile uint32_t expect_err_irq = 0;
static volatile uint32_t irq_err_count  = 0;
static volatile uint32_t irq_res_count  = 0;
static volatile uint32_t res_irq_ready  = 0;
static volatile uint32_t last_result    = 0;

void trap_dispatcher(uint32_t cause, uint32_t epc) {
    (void)epc;
    if (cause != CAUSE_MEXT_INT) {
        fail_test(0xE0 | (cause & 0xF));
    }

    uint32_t id = PLIC_CLAIM;
    if (id != PLIC_SRC_ACCEL) {
        PLIC_CLAIM = id;
        fail_test(0xD0 | (id & 0xF));
    }

    uint32_t st = ACCEL_STATUS;
    if (expect_err_irq && (st & ACCEL_STAT_ERR)) {
        // Error interrupt test: keep sw_rst=1, clear error_flag, mask error IRQ
        ACCEL_CONTROL = ACCEL_CTRL_SW_RST | ACCEL_CTRL_ERR_CLR;
        if (ACCEL_STATUS & ACCEL_STAT_ERR) {
            fail_test(0x21);
        }
        expect_err_irq = 0;
        irq_err_count++;
    } else if ((st & ACCEL_STAT_RES_PEND) && !(st & ACCEL_STAT_ERR)) {
        if (!(st & ACCEL_STAT_IMG_DONE)) {
            fail_test(0x22);
        }
        // Reading RESULT returns predicted class and clears irq_result / triggers img_rst
        last_result = ACCEL_RESULT & 0xFUL;
        if (ACCEL_STATUS & ACCEL_STAT_RES_PEND) {
            fail_test(0x23);
        }
        irq_res_count++;
        res_irq_ready = 1;
    } else {
        fail_test(0x24);
    }

    PLIC_CLAIM = id;
}

static void delay_nops(uint32_t count) {
    for (uint32_t i = 0; i < count; i++) {
        __asm__ volatile ("nop");
    }
}

static void stream_image(uint32_t img_idx, uint32_t use_wrapping_addr) {
    uint32_t base = img_idx * IMG_FILE_ROWS;
    for (uint32_t r = 0; r < IMG_FILE_ROWS; r++) {
        uint32_t off = use_wrapping_addr ? ((r & 0x1FUL) << 2) : 0U;
        ACCEL_DATA(off) = image_mem_r[base + r];
    }
}

int main(void) {
    // -------------------------------------------------------------------------
    // 1. Peripheral ID and register map read sanity check
    // -------------------------------------------------------------------------
    if (ACCEL_ID != ACCEL_MAGIC_ID) {
        fail_test(0x01);
    }
    if (ACCEL_DATA(0x0) != 0) {
        fail_test(0x02);
    }
    if (ACCEL_UNUSED != 0) {
        fail_test(0x03);
    }

    // -------------------------------------------------------------------------
    // 2. Corner: sw_rst mid-load wipe & SYSCTRL PERIPH_RST reset recovery
    // -------------------------------------------------------------------------
    ACCEL_CONTROL = ACCEL_CTRL_SW_RST;
    delay_nops(4);
    ACCEL_CONTROL = 0;
    delay_nops(2);
    if (ACCEL_STATUS != 0) {
        fail_test(0x10);
    }

    // Load parameter word, verify params_done=1, clauses_done=0
    ACCEL_DATA(0x0) = PARAM_WORD;
    delay_nops(2);
    if ((ACCEL_STATUS & (ACCEL_STAT_PARAMS_DONE | ACCEL_STAT_CLAUSE_DONE)) != ACCEL_STAT_PARAMS_DONE) {
        fail_test(0x11);
    }

    // Soft reset must discard partial configuration
    ACCEL_CONTROL = ACCEL_CTRL_SW_RST;
    delay_nops(4);
    ACCEL_CONTROL = 0;
    delay_nops(2);
    if (ACCEL_STATUS != 0) {
        fail_test(0x12);
    }

    // Pulse hardware PERIPH_RESETn via SYSCTRL RESET_CTRL[1] and recover
    SYSCTRL_RESET_CTRL = (1U << 1);
    delay_nops(6);
    SYSCTRL_RESET_CTRL = 0;
    delay_nops(4);
    if (ACCEL_ID != ACCEL_MAGIC_ID || ACCEL_STATUS != 0) {
        fail_test(0x13);
    }

    // -------------------------------------------------------------------------
    // 3. Corner: STALL_LIMIT (8-cycle AHB timeout) & irq_error via PLIC Source 4
    // -------------------------------------------------------------------------
    PLIC_PRIO_SDC  = 3;
    PLIC_ENABLE    = (1U << PLIC_SRC_ACCEL);
    PLIC_THRESHOLD = 0;

    expect_err_irq = 1;
    irq_err_count  = 0;
    irq_res_count  = 0;

    // Hold accelerator in sw_rst so core_ready == 0 and enable error IRQ
    ACCEL_CONTROL = ACCEL_CTRL_SW_RST | ACCEL_CTRL_IRQ_ERR_EN;
    set_csr_mie(MIE_MEIE);
    set_csr_mstatus(MSTATUS_MIE);

    // Must stall STALL_LIMIT cycles on AHB, drop the word, set error_flag, fire PLIC src 4
    ACCEL_DATA(0x0) = 0xDEADBEEFUL;

    uint32_t timeout = 10000;
    while (irq_err_count == 0) {
        if (--timeout == 0) {
            fail_test(0x20);
        }
    }
    if ((ACCEL_STATUS & ACCEL_STAT_ERR) != 0) {
        fail_test(0x25);
    }

    // Release sw_rst; keep accelerator IRQs disabled for polling phase first
    ACCEL_CONTROL = 0;
    delay_nops(2);

    // -------------------------------------------------------------------------
    // 4. Load model (Params + 1120 Clause words + 560 Weight words) via DATA window
    // -------------------------------------------------------------------------
    ACCEL_DATA(0x0) = PARAM_WORD;
    for (uint32_t w = 0; w < CLAUSE_MEM_WORDS; w++) {
        ACCEL_DATA((w & 0x1FUL) << 2) = clause_mem[w];
    }
    for (uint32_t w = 0; w < WEIGHT_MEM_WORDS; w++) {
        ACCEL_DATA((w & 0x1FUL) << 2) = weight_mem[w];
    }
    delay_nops(4);

    uint32_t expected_loaded = ACCEL_STAT_PARAMS_DONE | ACCEL_STAT_CLAUSE_DONE | ACCEL_STAT_WEIGHT_DONE;
    if ((ACCEL_STATUS & 0x1EU) != expected_loaded || (ACCEL_STATUS & ACCEL_STAT_RES_PEND) != 0) {
        fail_test(0x30);
    }

    // -------------------------------------------------------------------------
    // 5. Image 0: Polling mode + early ACCEL_RESULT read corner (must not wipe compute)
    // -------------------------------------------------------------------------
    stream_image(0, 1);

    // Immediately read RESULT before compute completes; wrapper must ignore result_read
    if ((ACCEL_STATUS & ACCEL_STAT_RES_PEND) != 0) {
        fail_test(0x3F);
    }
    volatile uint32_t early_res = ACCEL_RESULT;
    (void)early_res;

    timeout = 200000;
    while ((ACCEL_STATUS & ACCEL_STAT_RES_PEND) == 0) {
        if (--timeout == 0) {
            fail_test(0x40);
        }
    }
    if ((ACCEL_STATUS & (ACCEL_STAT_RES_PEND | ACCEL_STAT_IMG_DONE | ACCEL_STAT_ERR)) !=
        (ACCEL_STAT_RES_PEND | ACCEL_STAT_IMG_DONE)) {
        fail_test(0x41);
    }

    uint32_t pred0 = ACCEL_RESULT & 0xFUL;
    if (ACCEL_STATUS & ACCEL_STAT_RES_PEND) {
        fail_test(0x42);
    }
    if (irq_res_count != 0) {
        fail_test(0x43);
    }
    if (pred0 != expected_hw_pred[0] || pred0 != label_mem[0]) {
        fail_test(0x50 | pred0);
    }

    // -------------------------------------------------------------------------
    // 6. Image 1: PLIC threshold masking corner (thr = 4 >= prio = 3 -> unmask to 0)
    // -------------------------------------------------------------------------
    PLIC_THRESHOLD = 4;
    res_irq_ready  = 0;
    ACCEL_CONTROL  = ACCEL_CTRL_IRQ_RES_EN | ACCEL_CTRL_IRQ_ERR_EN;

    stream_image(1, 0);

    timeout = 200000;
    while ((ACCEL_STATUS & ACCEL_STAT_RES_PEND) == 0) {
        if (--timeout == 0) {
            fail_test(0x60);
        }
    }
    delay_nops(10);
    // Interrupt must remain masked by PLIC_THRESHOLD == 4
    if (res_irq_ready != 0 || irq_res_count != 0) {
        fail_test(0x61);
    }

    // Lower threshold to 0: pending Source 4 interrupt must fire immediately
    PLIC_THRESHOLD = 0;
    timeout = 10000;
    while (res_irq_ready == 0) {
        if (--timeout == 0) {
            fail_test(0x62);
        }
    }
    if (last_result != expected_hw_pred[1] || last_result != label_mem[1]) {
        fail_test(0x63);
    }

    uint32_t dataset_matches = (pred0 == label_mem[0]) + (last_result == label_mem[1]);

    // -------------------------------------------------------------------------
    // 7. Images 2..14: Back-to-back PLIC interrupt-driven MNIST inference
    // -------------------------------------------------------------------------
    for (uint32_t img = 2; img < NUM_TEST_IMGS; img++) {
        res_irq_ready = 0;
        stream_image(img, (img & 1U) == 0U);

        timeout = 200000;
        while (res_irq_ready == 0) {
            if (--timeout == 0) {
                fail_test(0x70 + img);
            }
        }
        if (last_result != expected_hw_pred[img]) {
            fail_test(0x90 + img);
        }
        if (last_result == label_mem[img]) {
            dataset_matches++;
        }
    }

    // -------------------------------------------------------------------------
    // 8. Final interrupt & dataset accuracy accounting
    // -------------------------------------------------------------------------
    clear_csr_mstatus(MSTATUS_MIE);
    clear_csr_mie(MIE_MEIE);
    ACCEL_CONTROL = 0;

    if (irq_err_count != 1 || irq_res_count != (NUM_TEST_IMGS - 1)) {
        fail_test(0x80);
    }
    if (dataset_matches < 14U) {
        fail_test(0x81);
    }

    pass_test();
    return 0;
}
