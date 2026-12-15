// =============================================================================
// fw_longrun_stress.c - long-run no-deadlock workload (checklist 6.18)
//
// Runs ITERS outer iterations (default 1000, roughly 10 M cycles at 100 MHz) of:
//   - a 256-word memory march in DRAM with an LFSR pattern, read back and checked
//   - byte stores/loads (subword path)
//   - GPIO output and UART scratch register write/read-back (APB path)
//   - a branch-heavy LFSR computation
// under continuous interrupt load:
//   - CLINT timer interrupt every ~300..550 cycles (rescheduled in the handler)
//   - CLINT software interrupt every 16 iterations
// The testbench can set the iteration count by writing a word at DRAM + 0x6000
// (+LONGRUN_ITERS=<n>); 0 selects the default. Progress (iteration number) is written
// to DRAM + 0x6004 so a hang is visible in the waveform / log.
// Pass/fail through the usual mailbox (pass_test / fail_test in soc_regs.h).
// =============================================================================
#include "soc_regs.h"

#define ITERS_ADDR      (DRAM_BASE + 0x6000)
#define HEARTBEAT_ADDR  (DRAM_BASE + 0x6004)
#define DEFAULT_ITERS   1000u
#define WORDS           256u

static volatile uint32_t timer_ticks;
static volatile uint32_t sw_ticks;
static volatile uint32_t buf[WORDS];

static uint32_t lfsr(uint32_t x) {
    return (x >> 1) ^ ((0u - (x & 1u)) & 0xD0000001u);
}

void trap_dispatcher(uint32_t cause, uint32_t epc) {
    (void)epc;
    if (cause == CAUSE_MTIMER_INT) {
        // Next interrupt: 300..555 cycles from now, plus 3x the time this handler has taken
        // since the interrupt fired (covers the register save/restore too). With RAM wait
        // states the handler gets slower; a fixed period shorter than the handler would
        // be an interrupt storm in which the program never advances.
        uint32_t fired = CLINT_MTIMECMP;
        timer_ticks++;
        uint32_t cur = CLINT_MTIME;
        uint32_t cost = cur - fired;
        CLINT_MTIMECMPH = 0;
        CLINT_MTIMECMP  = cur + 3u * cost + 300u + (timer_ticks & 255u);
    } else if (cause == CAUSE_MSW_INT) {
        sw_ticks++;
        CLINT_MSIP = 0;
    } else {
        fail_test(0xE0 | (cause & 0xF));
    }
}

int main(void) {
    uint32_t iters = REG32(ITERS_ADDR);
    uint32_t seed  = 0x1234567u;
    uint32_t it, i, s;
    volatile uint8_t *bytes = (volatile uint8_t *)buf;

    if (iters == 0u || iters > 1000000u) iters = DEFAULT_ITERS;
    timer_ticks = 0;
    sw_ticks    = 0;

    uint32_t cur = CLINT_MTIME;
    CLINT_MTIMECMPH = 0;
    CLINT_MTIMECMP  = cur + 100u;
    set_csr_mie(MIE_MTIE | MIE_MSIE);
    set_csr_mstatus(MSTATUS_MIE);

    GPIO_OUTPUT_EN = 0x0000FFFFu;

    for (it = 0; it < iters; it++) {
        // 1. memory march
        s = seed;
        for (i = 0; i < WORDS; i++) { buf[i] = s; s = lfsr(s); }
        s = seed;
        for (i = 0; i < WORDS; i++) {
            if (buf[i] != s) fail_test(0x10);
            s = lfsr(s);
        }
        // 2. subword store / load
        bytes[it & (WORDS * 4u - 1u)] = (uint8_t)it;
        if (bytes[it & (WORDS * 4u - 1u)] != (uint8_t)it) fail_test(0x11);
        // 3. APB peripherals
        GPIO_OUTPUT_VAL = it;
        if (GPIO_OUTPUT_VAL != it) fail_test(0x20);
        UART_SCR = (uint8_t)(it ^ 0x5Au);
        if (UART_SCR != (uint8_t)(it ^ 0x5Au)) fail_test(0x21);
        // 4. software interrupt every 16 iterations
        if ((it & 15u) == 0u) CLINT_MSIP = 1;
        // 5. next pattern
        seed = lfsr(seed) ^ it;
        REG32(HEARTBEAT_ADDR) = it;
    }

    clear_csr_mstatus(MSTATUS_MIE);
    clear_csr_mie(MIE_MTIE | MIE_MSIE);
    CLINT_MTIMECMPH = 0xFFFFFFFFu;

    if (timer_ticks == 0u)              fail_test(1);
    if (sw_ticks < (iters + 15u) / 16u) fail_test(2);

    pass_test();
    return 0;
}
