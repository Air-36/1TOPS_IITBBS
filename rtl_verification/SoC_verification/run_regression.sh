#!/bin/bash
# =============================================================================
# Script: run_regression.sh
# Purpose: Master Regression Runner for 1TOPS SoC UVM Verification
# Environment: QuestaSim (mentor/questasim/2023.4_5)
# =============================================================================

# no "set -e": every test runs even if an earlier one fails

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Color formatting
RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

echo -e "${CYAN}=============================================================================${NC}"
echo -e "${CYAN}             1TOPS RISC-V Full SoC UVM Verification Regression               ${NC}"
echo -e "${CYAN}=============================================================================${NC}"

# Check for QuestaSim
if ! command -v vsim &> /dev/null; then
    echo -e "${YELLOW}[NOTE] Loading QuestaSim module mentor/questasim/2023.4_5...${NC}"
    module load mentor/questasim/2023.4_5 2>/dev/null || true
fi

# Ensure RISC-V GCC is available and build soc_full_core firmware (.mem) if needed
if ! command -v riscv64-unknown-elf-gcc >/dev/null 2>&1 && \
   ! command -v riscv32-unknown-elf-gcc >/dev/null 2>&1 && \
   ! command -v riscv-none-elf-gcc >/dev/null 2>&1; then
    module load riscv32/riscv32 2>/dev/null || true
fi
make -C soc_full_core firmware >/dev/null

TOTAL_TESTS=0
PASSED_TESTS=0
FAILED_TESTS=0
START_TIME=$(date +%s)

declare -a TEST_NAMES=(
    "Level 1 Unit: GPIO APB + GPIO VIP"
    "Level 1 Unit: CLINT APB + IRQ VIP (Timer & SW IRQ)"
    "Level 1 Unit: PLIC APB + IRQ VIP (Routing & Claim)"
    "Level 1 Unit: SysCtrl APB (Reset & Remap)"
    "Level 1 Unit: 16550 UART APB"
    "Level 1 Unit: SPI Controller APB"
    "Level 2 SoC Coreless: Reset & Telemetry Test"
    "Level 2 SoC Coreless: Single AHB Read/Write Test"
    "Level 2 SoC Coreless: Exhaustive Address Decoding"
    "Level 2 SoC Coreless: GPIO VIP Loopback & Edge IRQ"
    "Level 2 SoC Coreless: CLINT Timer & SW IRQs"
    "Level 2 SoC Coreless: PLIC Routing & Claim via AHB"
    "Level 2 SoC Coreless: SysCtrl ROM-to-RAM Remap"
    "Level 2 SoC Coreless: Concurrency & Stress Traffic"
    "Level 2 SoC Coreless: Master Integration Suite"
    "Level 3 Full SoC: Boot & Bringup Memory March"
    "Level 3 Full SoC: Core GPIO + VIP 2-Way Handshake"
    "Level 3 Full SoC: 16550 UART Stream to UART VIP"
    "Level 3 Full SoC: SPI Controller & Flash Behavioral"
    "Level 3 Full SoC: CLINT Timer IRQ to Core & ISR"
    "Level 3 Full SoC: CLINT Software IRQ to Core & ISR"
    "Level 3 Full SoC: GPIO -> PLIC -> Core MExtInt"
    "Level 3 Full SoC: Nested IRQs & Memory/Branch Stress"
    "Level 3 Full SoC: SPI boot, stream [test]"
    "Level 3 Full SoC: SPI boot, stream [ext ROM][test]"
    "Level 3 Full SoC: Master All-Peripheral Suite"
    "Level 2 SoC Coreless: AHB Subword (byte/halfword) Accesses"
    "Level 2 SoC Coreless: All Registers, Field Coverage (6.2/6.3)"
    "Level 2 SoC Coreless: Resets During Traffic (6.14)"
    "Level 2 SoC Coreless: Resets During Traffic, RAM Wait States (6.14)"
    "Level 2 SoC Coreless: Concurrency Stress, RAM Wait States (6.14)"
    "Level 2 SoC Coreless: Long Random Run, Liveness (6.18)"
    "Level 3 Full SoC: Resets While the CPU Runs (6.14)"
    "Level 3 Full SoC: Resets While the CPU Runs, RAM Wait States (6.14)"
    "Level 3 Full SoC: IRQ + Memory Stress, RAM Wait States (6.14) "
    "Level 3 Full SoC: 10 M-Cycle Long Run, Liveness (6.18)"
    "Level 3 Full SoC: rconvcotm Accelerator Integration, PLIC IRQ & Corners"
    "Level 3 Full SoC: Long Run, Liveness, RAM Wait States (6.18)"
)

declare -a TEST_COMMANDS=(
    "make -C unit_tests/gpio run"
    "make -C unit_tests/clint run"
    "make -C unit_tests/plic run"
    "make -C unit_tests/sysctrl run"
    "make -C unit_tests/uart run"
    "make -C unit_tests/spi run"
    "make -C soc_coreless test_reset"
    "make -C soc_coreless test_single_rw"
    "make -C soc_coreless test_addr_decode"
    "make -C soc_coreless test_gpio_vip"
    "make -C soc_coreless test_clint_irq"
    "make -C soc_coreless test_plic_irq"
    "make -C soc_coreless test_remap"
    "make -C soc_coreless test_stress"
    "make -C soc_coreless test_all_suite"
    "make -C soc_full_core test_bringup"
    "make -C soc_full_core test_gpio"
    "make -C soc_full_core test_uart"
    "make -C soc_full_core test_spi"
    "make -C soc_full_core test_clint_timer"
    "make -C soc_full_core test_clint_sw"
    "make -C soc_full_core test_plic"
    "make -C soc_full_core test_stress"
    "make -C soc_full_core test_boot_mode0"
    "make -C soc_full_core test_boot_mode1"
    "make -C soc_full_core test_suite"
    "make -C soc_coreless test_subword"
    "make -C soc_coreless test_reg_all"
    "make -C soc_coreless test_reset_traffic"
    "make -C soc_coreless test_reset_traffic_ws"
    "make -C soc_coreless test_stress_ws"
    "make -C soc_coreless test_longrun"
    "make -C soc_full_core test_reset_stress"
    "make -C soc_full_core test_reset_stress_ws"
    "make -C soc_full_core test_stress_ws"
    "make -C soc_full_core test_longrun"
    "make -C soc_full_core test_rconvcotm"
    "make -C soc_full_core test_longrun_ws"
)

mkdir -p regression_logs

# Optional: ONLY="29 30" runs only those test numbers; SKIP_LONG=1 skips the 10 M-cycle runs
for i in "${!TEST_NAMES[@]}"; do
    if [ -n "${ONLY:-}" ] && ! [[ " $ONLY " == *" $((i+1)) "* ]]; then continue; fi
    if [ "${SKIP_LONG:-0}" = "1" ] && [[ "${TEST_COMMANDS[$i]}" == *"test_longrun"* ]]; then continue; fi
    NAME="${TEST_NAMES[$i]}"
    CMD="${TEST_COMMANDS[$i]}"
    LOG="regression_logs/test_$((i+1)).log"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))

    printf "[%2d/%2d] Running: %-72s " "$((i+1))" "${#TEST_NAMES[@]}" "$NAME"
    
    if bash -c "$CMD" > "$LOG" 2>&1; then
        # Judge from the log: UVM_ERROR/UVM_FATAL counts, SVA errors (** Error), simulator
        # errors, and the UVM report summary must be present (scripts/check_sim_log.sh)
        if "$SCRIPT_DIR/../scripts/check_sim_log.sh" "$LOG" 'UVM_FATAL :[[:space:]]*0' quiet > "$LOG.check" 2>&1; then
            echo -e "${GREEN}[PASSED]${NC}"
            PASSED_TESTS=$((PASSED_TESTS + 1))
        else
            echo -e "${RED}[FAILED - errors in log]${NC} (Log: $LOG)"
            sed 's/^/        /' "$LOG.check" | head -n 6
            FAILED_TESTS=$((FAILED_TESTS + 1))
        fi
    else
        echo -e "${RED}[FAILED - Exit Code Non-Zero]${NC} (Log: $LOG)"
        FAILED_TESTS=$((FAILED_TESTS + 1))
    fi
done

END_TIME=$(date +%s)
ELAPSED=$((END_TIME - START_TIME))

echo ""
echo -e "${CYAN}=============================================================================${NC}"
echo -e "${CYAN}                            REGRESSION SUMMARY                               ${NC}"
echo -e "${CYAN}=============================================================================${NC}"
echo -e "Total Tests Run : ${TOTAL_TESTS}"
echo -e "Passed Tests    : ${GREEN}${PASSED_TESTS}${NC}"
echo -e "Failed Tests    : $( [ $FAILED_TESTS -eq 0 ] && echo -e "${GREEN}0${NC}" || echo -e "${RED}${FAILED_TESTS}${NC}" )"
echo -e "Elapsed Time    : ${ELAPSED} seconds"
echo -e "${CYAN}=============================================================================${NC}"

if [ "$FAILED_TESTS" -eq 0 ]; then
    echo -e "${GREEN}>>> 100% SUCCESS: ALL 1TOPS SoC UVM TESTBENCHES PASSED! <<<${NC}"
    exit 0
else
    echo -e "${RED}>>> REGRESSION FAILED with ${FAILED_TESTS} failures. Inspect logs in regression_logs/ <<<${NC}"
    exit 1
fi

