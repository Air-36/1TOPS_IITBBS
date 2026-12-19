/* soak.c - full-SoC soak test for gate-level simulation (tb_gls_soak.sv)
 *
 * Runs everything at the same time, ITER times:
 *   - accelerator inference, interrupt driven (PLIC source 4 -> MExtInt)
 *   - CLINT timer interrupts in the background
 *   - CPU work while the accelerator computes: LFSR fill and check of a DRAM buffer,
 *     byte and halfword accesses, an 8x8 matrix multiply (software multiply), recursion
 *   - UART transmit to receive loopback (UARTSout is tied to UARTSin by the testbench)
 *   - GPIO output to input loopback through the pads
 * The testbench uses the debugger at the same time (reads, halt and resume).
 *
 * Mailbox in DRAM, written by the testbench before the CPU starts:
 *   0x80010000 number of model words   0x04 number of images   0x08 iterations
 *   0x0C reserved                      0x60.. label of each image
 *   0x80010100 model words, then 28 rows per image
 * Results written by this program:
 *   0x20 0x600D pass / 0xBAD0 fail     0x24 error count         0x28 iterations done
 *   0x2C timer interrupts              0x30 accelerator results  0x34 UART bytes OK
 *   0x38 checksum                      0x3C GPIO checks OK       0x40 code of the first error
 *   0x44 accelerator interrupts        0x48 STATUS after the model load
 */
#include <stdint.h>
#define R32(a) (*(volatile uint32_t *)(a))
#define R8(a)  (*(volatile uint8_t  *)(a))

#define MBOX     0x80010000u
#define MODEL    0x80010100u
#define BUF      0x80014000u          /* 1 KB test buffer */
#define ACC      0x30000000u
#define ACC_CTRL (ACC + 0x80)
#define ACC_RES  (ACC + 0x84)
#define ACC_ID   (ACC + 0x88)
#define CLINT_MTIMECMP  0x02004000u
#define CLINT_MTIMECMPH 0x02004004u
#define CLINT_MTIME     0x0200BFF8u
#define PLIC_PRIO4  0x0C000010u
#define PLIC_ENABLE 0x0C002000u
#define PLIC_THRESH 0x0C200000u
#define PLIC_CLAIM  0x0C200004u
#define UART 0x10000000u
#define GPIO_IN  0x10060000u
#define GPIO_IEN 0x10060004u
#define GPIO_OEN 0x10060008u
#define GPIO_OUT 0x1006000Cu
#define TICK 3000u                    /* clocks between timer interrupts */

static volatile uint32_t ticks, acc_irqs, acc_done, acc_res, acc_stat;
static uint32_t errors, first_err;

static void fail(uint32_t code) { if (!errors) first_err = code; errors++; }

/* interrupt handler: timer and external (accelerator through the PLIC) */
void __attribute__((interrupt("machine"))) trap(void) {
    uint32_t cause;
    asm volatile("csrr %0, mcause" : "=r"(cause));
    if (cause == 0x80000007u) {                     /* machine timer */
        uint32_t t = R32(CLINT_MTIME);
        R32(CLINT_MTIMECMPH) = 0xFFFFFFFFu;         /* avoid a false compare while updating */
        R32(CLINT_MTIMECMP)  = t + TICK;
        R32(CLINT_MTIMECMPH) = 0;
        ticks++;
    } else if (cause == 0x8000000Bu) {              /* machine external */
        uint32_t id = R32(PLIC_CLAIM);
        if (id == 4) {
            acc_stat = R32(ACC_CTRL);
            acc_res  = R32(ACC_RES);                /* reading RESULT clears the request */
            acc_irqs++;
            acc_done = 1;
        } else fail(0x100 + id);
    } else {
        fail(0x200 + (cause & 0xFF));
        uint32_t epc; asm volatile("csrr %0, mepc" : "=r"(epc)); asm volatile("csrw mepc, %0" :: "r"(epc + 4));
    }
}

static uint32_t lfsr(uint32_t x) { return (x >> 1) ^ (-(x & 1u) & 0xEDB88320u); }

static uint32_t fib(uint32_t n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }

static uint32_t cpu_work(uint32_t seed) {
    volatile uint32_t *b = (volatile uint32_t *)BUF;
    uint32_t x = seed | 1, sum = 0, i, j, k;
    for (i = 0; i < 256; i++) { x = lfsr(x); b[i] = x; }
    x = seed | 1;
    for (i = 0; i < 256; i++) { x = lfsr(x); if (b[i] != x) { fail(0x300); break; } sum += b[i]; }
    /* byte and halfword stores and loads */
    volatile uint8_t  *bb = (volatile uint8_t  *)(BUF + 0x400);
    volatile uint16_t *bh = (volatile uint16_t *)(BUF + 0x500);
    for (i = 0; i < 64; i++) { bb[i] = (uint8_t)(i * 37 + seed); bh[i] = (uint16_t)(i * 1009 + seed); }
    for (i = 0; i < 64; i++) {
        if (bb[i] != (uint8_t)(i * 37 + seed))    fail(0x310);
        if (bh[i] != (uint16_t)(i * 1009 + seed)) fail(0x311);
    }
    /* 8x8 matrix multiply */
    static int32_t A[8][8], B[8][8], Cm[8][8];
    for (i = 0; i < 8; i++) for (j = 0; j < 8; j++) { A[i][j] = (int32_t)(i * 8 + j) - 20; B[i][j] = (int32_t)(j * 3) - (int32_t)i; }
    for (i = 0; i < 8; i++) for (j = 0; j < 8; j++) { int32_t s = 0; for (k = 0; k < 8; k++) s += A[i][k] * B[k][j]; Cm[i][j] = s; }
    for (i = 0; i < 8; i++) for (j = 0; j < 8; j++) sum ^= (uint32_t)Cm[i][j] + (i << 8) + j;
    sum += fib(12);                                  /* recursion: 144 */
    return sum;
}

static void uart_init(void) {
    R8(UART + 3) = 0x80; R8(UART + 0) = 2; R8(UART + 1) = 0; R8(UART + 3) = 0x03;   /* 8N1, divisor 2 */
    (void)R8(UART + 0);
}
static void uart_check(uint8_t c) {
    uint32_t n = 0;
    while (!(R8(UART + 5) & 0x20)) if (++n > 20000) { fail(0x400); return; }       /* THR empty */
    R8(UART + 0) = c;
    n = 0;
    while (!(R8(UART + 5) & 0x01)) if (++n > 20000) { fail(0x401); return; }       /* data ready */
    if (R8(UART + 0) != c) fail(0x402); else R32(MBOX + 0x34)++;
}

static void gpio_check(uint32_t v) {
    uint32_t mask = 0x00FFFF00u;                    /* GPIO[23:8]; GPIO[7:0] are scan pins in test mode */
    R32(GPIO_OUT) = v & mask;
    for (volatile int d = 0; d < 4; d++) ;
    if ((R32(GPIO_IN) & mask) != (v & mask)) fail(0x500); else R32(MBOX + 0x3C)++;
}

int main(void) {
    uint32_t nmodel = R32(MBOX), nimg = R32(MBOX + 4), iter = R32(MBOX + 8), i, ref = 0;
    for (i = 0x20; i < 0x50; i += 4) R32(MBOX + i) = 0;
    if (R32(ACC_ID) != 0x52436F6Eu) fail(0x600);

    /* accelerator: reset, load model, enable the result interrupt */
    R32(ACC_CTRL) = 1; R32(ACC_CTRL) = 0;
    for (i = 0; i < nmodel; i++) R32(ACC) = R32(MODEL + 4 * i);
    R32(MBOX + 0x48) = R32(ACC_CTRL);
    if ((R32(MBOX + 0x48) & 0x1E) != 0x1C) fail(0x601);
    R32(ACC_CTRL) = 0x4;

    uart_init();
    R32(GPIO_OEN) = 0x00FFFF00u; R32(GPIO_IEN) = 0x00FFFF00u;

    R32(PLIC_PRIO4) = 1; R32(PLIC_THRESH) = 0; R32(PLIC_ENABLE) = 1u << 4;
    R32(CLINT_MTIMECMPH) = 0; R32(CLINT_MTIMECMP) = R32(CLINT_MTIME) + TICK;
    asm volatile("csrw mtvec, %0" :: "r"(trap));
    asm volatile("csrw mie, %0" :: "r"((1u << 7) | (1u << 11)));
    asm volatile("csrsi mstatus, 8");

    for (uint32_t it = 0; it < iter; it++) {
        uint32_t img = it % nimg, sum;
        acc_done = 0;
        for (i = 0; i < 28; i++) R32(ACC) = R32(MODEL + 4 * (nmodel + 28 * img + i));   /* starts inference */
        sum = cpu_work(0x1234u + it * 0);           /* same seed: same result every time */
        if (it == 0) ref = sum; else if (sum != ref) fail(0x700);
        uart_check((uint8_t)(0x55 ^ it)); uart_check((uint8_t)(it * 29 + 3));
        gpio_check(0xA5A5A5A5u ^ (it * 0x01010100u)); gpio_check(~(0xA5A5A5A5u ^ (it * 0x01010100u)));
        for (i = 0; !acc_done; i++) if (i > 200000) { fail(0x602); break; }
        if (acc_done && ((acc_stat & 3) != 1 || (acc_res & 0xF) != (R32(MBOX + 0x60 + 4 * img) & 0xF))) fail(0x603);
        R32(MBOX + 0x38) = sum;
        R32(MBOX + 0x30) = acc_irqs;
        R32(MBOX + 0x2C) = ticks;
        R32(MBOX + 0x28) = it + 1;
    }
    asm volatile("csrci mstatus, 8");
    if (ticks < iter) fail(0x800);                  /* the timer must have fired during the run */
    if (acc_irqs != iter) fail(0x801);
    R32(MBOX + 0x2C) = ticks;
    R32(MBOX + 0x30) = acc_irqs;
    R32(MBOX + 0x44) = acc_irqs;
    R32(MBOX + 0x24) = errors;
    R32(MBOX + 0x40) = first_err;
    R32(MBOX + 0x20) = errors ? 0xBAD0u : 0x600Du;
    for (;;) ;
}
