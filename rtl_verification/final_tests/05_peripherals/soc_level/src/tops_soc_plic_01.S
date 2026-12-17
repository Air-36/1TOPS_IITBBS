///////////////////////////////////////////
//
// 1TOPS_SOC-plic-01 (M-mode 4-source PLIC)
//
// Tailored for 1TOPS SoC plic_apb.sv:
//   - Machine-mode context 0 only
//   - 4 interrupt sources:
//       Source 1 (0x0C00_0004, bit 1): UART
//       Source 2 (0x0C00_0008, bit 2): GPIO
//       Source 3 (0x0C00_000C, bit 3): SPI
//       Source 4 (0x0C00_0010, bit 4): SDC
//
///////////////////////////////////////////

#include "1tops_soc_test_lib.h"

INIT_TESTS

TRAP_HANDLER m

j run_test_loop

INIT_TEST_TABLE

END_TESTS

TEST_STACK_AND_DATA

.align REGSHIFT
test_cases:

# =========== Define PLIC registers (M-mode context 0) ===========
.equ PLIC,          0x0C000000
.equ PLIC_PRI_UART, (PLIC + 0x000004)
.equ PLIC_PRI_GPIO, (PLIC + 0x000008)
.equ PLIC_PRI_SPI,  (PLIC + 0x00000C)
.equ PLIC_PRI_SDC,  (PLIC + 0x000010)
.equ PLIC_PENDING,  (PLIC + 0x001000)
.equ PLIC_ENABLE,   (PLIC + 0x002000)
.equ PLIC_THRESH,   (PLIC + 0x200000)
.equ PLIC_CLAIM,    (PLIC + 0x200004)

# =========== Define GPIO registers ===========
.equ GPIO,          0x10060000
.equ GPIO_INPUT_EN, (GPIO + 0x04)
.equ GPIO_HIGH_IE,  (GPIO + 0x28)

# =========== 1. Verify reset defaults ===========
WORD PLIC_PRI_UART, 0x00000001, read32_test   # 0: UART priority resets to 1
WORD PLIC_PRI_GPIO, 0x00000001, read32_test   # 1: GPIO priority resets to 1
WORD PLIC_PRI_SPI,  0x00000001, read32_test   # 2: SPI priority resets to 1
WORD PLIC_PRI_SDC,  0x00000001, read32_test   # 3: SDC priority resets to 1
WORD PLIC_THRESH,   0x00000000, read32_test   # 4: threshold resets to 0
WORD PLIC_ENABLE,   0x00000000, read32_test   # 5: enables reset to 0
WORD PLIC_CLAIM,    0x00000000, read32_test   # 6: claim_id resets to 0

# =========== 2. Trigger GPIOIntr (GPIOIN[1] == 1 in tb.sv) while disabled ===========
WORD GPIO_INPUT_EN, 0x00000002, write32_test  # enable input bit 1
WORD GPIO_HIGH_IE,  0x00000002, write32_test  # assert GPIOIntr via high_ip[1]
WORD PLIC_PENDING,  0x00000004, read32_test   # 7: pending bit 2 (GPIO) set
WORD PLIC_CLAIM,    0x00000000, read32_test   # 8: masked while enables[2] == 0
WORD 0x0,           0x00000000, readmip_test  # 9: MEIP == 0

# =========== 3. Priority vs Threshold masking ===========
WORD PLIC_ENABLE,   0x00000004, write32_test  # enable source 2 (GPIO)
WORD PLIC_PRI_GPIO, 0x00000000, write32_test  # priority = 0
WORD PLIC_THRESH,   0x00000000, write32_test  # threshold = 0 (0 > 0 is false)
WORD PLIC_CLAIM,    0x00000000, read32_test   # 10: blocked by priority == threshold
WORD 0x0,           0x00000000, readmip_test  # 11: MEIP == 0

WORD PLIC_PRI_GPIO, 0x00000001, write32_test  # priority = 1 (> 0)
WORD PLIC_CLAIM,    0x00000002, read32_test   # 12: claim_id == 2 (GPIO)
WORD 0x0,           0x00000800, readmip_test  # 13: MEIP == 1

WORD PLIC_THRESH,   0x00000001, write32_test  # threshold = 1 (1 > 1 is false)
WORD PLIC_CLAIM,    0x00000000, read32_test   # 14: blocked by threshold
WORD 0x0,           0x00000000, readmip_test  # 15: MEIP == 0

WORD PLIC_PRI_GPIO, 0x00000003, write32_test  # priority = 3
WORD PLIC_THRESH,   0x00000002, write32_test  # threshold = 2 (3 > 2 is true)
WORD PLIC_CLAIM,    0x00000002, read32_test   # 16: claim_id == 2 (GPIO)
WORD 0x0,           0x00000800, readmip_test  # 17: MEIP == 1

WORD PLIC_THRESH,   0x00000007, write32_test  # threshold = 7 (max, 3 > 7 is false)
WORD PLIC_CLAIM,    0x00000000, read32_test   # 18: masked by max threshold
WORD 0x0,           0x00000000, readmip_test  # 19: MEIP == 0

# =========== 4. Clear GPIO interrupt & complete ===========
WORD GPIO_HIGH_IE,  0x00000000, write32_test  # deassert GPIOIntr
WORD PLIC_THRESH,   0x00000000, write32_test  # restore threshold = 0
WORD PLIC_CLAIM,    0x00000002, write32_test  # write claim/complete
WORD PLIC_PENDING,  0x00000000, read32_test   # 20: no pending interrupts
WORD PLIC_CLAIM,    0x00000000, read32_test   # 21: claim_id == 0
WORD 0x0,           0x00000000, readmip_test  # 22: MEIP == 0

WORD 0x0,           0x0,        terminate_test

.align REGSHIFT
expected_signature:
WORD 0x00000001 // 0: UART priority reset
WORD 0x00000001 // 1: GPIO priority reset
WORD 0x00000001 // 2: SPI priority reset
WORD 0x00000001 // 3: SDC priority reset
WORD 0x00000000 // 4: threshold reset
WORD 0x00000000 // 5: enables reset
WORD 0x00000000 // 6: claim reset
WORD 0x00000004 // 7: GPIO pending bit 2
WORD 0x00000000 // 8: claim masked when disabled
WORD 0x00000000 // 9: MEIP 0 when disabled
WORD 0x00000000 // 10: claim blocked (pri 0 == thresh 0)
WORD 0x00000000 // 11: MEIP 0 (pri 0 == thresh 0)
WORD 0x00000002 // 12: claim ID 2 (pri 1 > thresh 0)
WORD 0x00000800 // 13: MEIP 1 (pri 1 > thresh 0)
WORD 0x00000000 // 14: claim blocked (pri 1 == thresh 1)
WORD 0x00000000 // 15: MEIP 0 (pri 1 == thresh 1)
WORD 0x00000002 // 16: claim ID 2 (pri 3 > thresh 2)
WORD 0x00000800 // 17: MEIP 1 (pri 3 > thresh 2)
WORD 0x00000000 // 18: claim masked (pri 3 <= thresh 7)
WORD 0x00000000 // 19: MEIP 0 (pri 3 <= thresh 7)
WORD 0x00000000 // 20: pending cleared
WORD 0x00000000 // 21: claim 0 after clear
WORD 0x00000000 // 22: MEIP 0 after clear
WORD 0x0000000B // 23: terminate_test ecall from M-mode
expected_signature_end:
