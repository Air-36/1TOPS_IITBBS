#!/usr/bin/env bash
# =============================================================================
# regress.sh - one-command regression of the 1TOPS SoC (checklist 0.7), QuestaSim
#
#   make regress                       (from the repository root) or  scripts/regress.sh
#
# Every step is ONE test case (one test, one directed program, one boot scenario, one
# benchmark suite) with a name that says what it checks: <level>_<area>_<what it does>.
# Groups (the first word of every name):
#   core_unit    blocks of the RISC-V core alone (UVM unit benches, suite-01 directed benches)
#   core         the whole core: ISS-checked random programs (core_verification), directed
#                assembly programs (suite 02), arch-test subsets (suite 03)
#   core_std     standard suites on the core alone: riscv-arch-test, riscv-tests, CoreMark,
#                Dhrystone, Embench, torture
#   core_random  the same programs again with random memory wait states / pipeline freezes (5.6)
#   soc_unit     SoC blocks alone: peripheral IPs (UVM), AHB mux, AHB-APB bridge, debugger,
#                accelerator
#   soc          the SoC: coreless UVM (AHB VIP as master), full SoC with CPU firmware (UVM),
#                peripheral programs, debugger, C programs, SPI boot scenarios
#   soc_board    FPGA board tops (Basys 3, ZCU102) and the Raspberry Pi 4 SPI partner
#
# Options (environment variables):
#   SETS="core soc"                       groups to run; a word selects every group that starts
#                                         with it (core = core_unit core core_std core_random).
#                                         Default: all groups
#   SEEDS="1 2 3"                         seeds of the unit / core benches and the 5.6 sweeps
#   LONG=1                                also run the long runs (coreless long random run, full
#                                         SoC 10 M-cycle run and its wait-state variant, 6.18)
#   BOARD=1                               also run the Basys 3 and ZCU102 board-top simulations
#                                         (iverilog, about 1-1.5 h each)
#   ONLY="spi_boot csr"                   run only the steps whose name contains one of the words
#   LIST=1                                print the steps (group, name, command) and exit
#   SIM=questa|vcs                        simulator (default questa; vcs needs vcs/urg on PATH)
#   COV=1                                 code + functional coverage of every step; databases in
#                                         regression_logs/<date_time>/coverage_db, report by
#                                         scripts/cov_report.py at the end (coverage_summary.md)
#
# Every step is judged by its exit code; every suite/UVM Makefile judges its simulations
# from the logs (scripts/check_sim_log.sh), so a failing simulation can never print PASS.
# Logs:     regression_logs/<date_time>/<step>.log
# Summary:  regression_logs/<date_time>/regress_summary.txt  (+ regression_logs/latest_summary.txt)
# Exit code 0 only if every step passed; 1 on any failure; 3 if nothing failed but a step
# could not run (arch-test sources not readable, Spike or iverilog not found). Known open
# bugs show up as XFAIL counts.
# =============================================================================

# The whole script is one { ... } block: bash parses all of it before running anything, so
# editing this file while a regression runs cannot break the run in progress.
{
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO" || exit 2

SETS="${SETS:-core soc}"   # not GROUPS: that name is a bash built-in array
SEEDS="${SEEDS:-1 2 3}"
LONG="${LONG:-0}"
BOARD="${BOARD:-0}"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$REPO/rtl_verification/regression_logs/$STAMP"
SIM="${SIM:-questa}"
COV="${COV:-0}"
export SIM COV

# step table: group | name | command
STEPS=()
add() { STEPS+=("$1|$2|$3"); }
V=rtl_verification
FT=$V/final_tests
SC=$V/standard_core_tests

# --- helpers used by the step commands (they run in a subshell of this script) -----------
# one UVM unit test of the core: unit_test <unit> <uvm test>, all SEEDS
unit_test() { make -C "$REPO/$V/unit_verification" "$1" T="$2" SEEDS="$SEEDS"; }
# one core-level test (riscv_cpu + ISS reference model): core_test <uvm test>, all SEEDS
core_test() { make -C "$REPO/$V/core_verification" run TEST="$1" SEEDS="$SEEDS"; }
# one SoC UVM test: soc_uvm <soc_coreless | soc_full_core | unit_tests/<ip>> <make target>
# judged like SoC_verification/run_regression.sh: exit code, then the log (no UVM_ERROR /
# UVM_FATAL, no simulator error, UVM report present)
soc_uvm() {
    local d="$REPO/$V/SoC_verification"
    if [ "$1" = soc_full_core ]; then make -C "$d/soc_full_core" firmware >/dev/null || return 1; fi
    make -C "$d/$1" "$2" || return 1
    "$REPO/$V/scripts/check_sim_log.sh" "$STEP_LOG" 'UVM_FATAL :[[:space:]]*0' quiet
}
# iverilog checks outside rtl_verification (FPGA tops, Pi partner); SKIP if no iverilog here
need_iverilog() {
    command -v iverilog >/dev/null 2>&1 || export PATH="/tools/iverilog/bin:$PATH"
    command -v iverilog >/dev/null 2>&1 || { echo "[REGRESS SKIP] iverilog not found (PATH, /tools/iverilog/bin)"; return 1; }
}
board_sim() {   # board_sim <run_sim.sh> : the board testbench prints "=== RESULT: ALL PASS"
    need_iverilog || return 1
    bash "$REPO/$1" || return 1
    grep -aq "=== RESULT: ALL PASS" "$STEP_LOG" && ! grep -aq "\[FAIL\]" "$STEP_LOG"
}
pi_partner_sim() {   # 2 runs must pass and 2 must fail as expected (too-fast SCLK, old RX poll)
    need_iverilog || return 1
    bash "$REPO/software/rpi4_spi_slave/sim/run_sim.sh" || return 1
    [ "$(grep -ac 'RESULT: PASS' "$STEP_LOG")" -eq 2 ] && \
    [ "$(grep -ac 'RESULT: FAILS AS EXPECTED' "$STEP_LOG")" -eq 2 ] && \
    ! grep -aqE 'RESULT: (FAIL$|UNEXPECTED)' "$STEP_LOG"
}

# =========================================================================================
# CORE
# =========================================================================================
# --- core_unit: UVM unit benches of the core blocks (unit_verification, 4.9) --------------
add core_unit core_unit_alu_every_op_and_flags_vs_rv32i_model                "unit_test alu alu_test"
add core_unit core_unit_branch_beq_to_bgeu_alone_and_fed_by_alu_sub          "unit_test branch branch_test"
add core_unit core_unit_immgen_i_s_b_j_formats_value_classes_walking_one     "unit_test imm imm_test"
add core_unit core_unit_subword_store_lanes_strobes_load_sign_zero_extend    "unit_test subword subword_test"
add core_unit core_unit_regfile_x0_zero_write_through_write_enable           "unit_test regfile regfile_test"
add core_unit core_unit_decoder_vs_spec_decode_illegal_has_no_side_effect    "unit_test controller controller_test"
add core_unit core_unit_hazard_forwarding_load_csr_use_stall_redirect_freeze "unit_test hazard hazard_test"
add core_unit core_unit_csr_file_rw_masks_trap_mret_priority_counters_mip    "unit_test csr csr_test"
add core_unit core_unit_trap_unit_priority_cause_mtval_vectoring_gating      "unit_test trap trap_test"
add core_unit core_unit_pipeline_regs_reset_clear_stall_priority_fault_nop   "unit_test plregs plregs_test"
add core_unit core_unit_ahb_master_ifu_lsu_on_zero_wait_slave                "unit_test ahbif ahbif_zero_wait_test"
add core_unit core_unit_ahb_master_ifu_lsu_random_waits_and_error_responses  "unit_test ahbif ahbif_random_test"
add core_unit core_unit_ifu_lsu_ebu_shared_port_zero_wait                    "unit_test memcluster memcluster_zero_wait_test"
add core_unit core_unit_ifu_lsu_ebu_core_like_clients_hold_rule_waits        "unit_test memcluster memcluster_coupled_test"
add core_unit core_unit_ifu_lsu_ebu_independent_clients_ebu_ifu_replay       "unit_test memcluster memcluster_decoupled_test"
# --- core_unit: directed benches (final_tests/01_core_modules) ---------------------------
add core_unit core_unit_alu_directed_arith_logic_compare_shift_vectors       "make -C $FT/01_core_modules test_alu"
add core_unit core_unit_branch_directed_beq_bne_blt_bge_bltu_bgeu            "make -C $FT/01_core_modules test_branch"
add core_unit core_unit_immgen_directed_i_s_b_j_sign_extension               "make -C $FT/01_core_modules test_imm"
add core_unit core_unit_subword_directed_strobes_store_replicate_load_extend "make -C $FT/01_core_modules test_subword"
add core_unit core_unit_decoder_exhaustive_opcode_funct3_funct7_legality     "make -C $FT/01_core_modules test_decoder"

# --- core: riscv_cpu on an AHB slave, random programs checked by the ISS (core_verification) -
add core core_iss_random_programs_single_cycle_memory_no_irq_no_reset    "core_test core_ideal_test"
add core core_iss_random_programs_ahb_wait_states_error_responses_freeze "core_test core_bus_test"
add core core_iss_random_programs_random_nested_vectored_interrupts      "core_test core_irq_test"
add core core_iss_random_programs_core_and_full_resets_in_busy_states    "core_test core_reset_test"
add core core_iss_random_programs_waits_errors_irqs_resets_freezes_mixed "core_test core_stress_test"
# --- core: riscv_cpu alone with an ERROR-window memory (suite 02, R10) --------------------
add core core_ahb_error_gives_fetch_load_store_access_faults_waits_stall "make -C $FT/02_pipeline_hazard_stress test_access_fault"
# --- core: directed assembly programs, self-checking, with bus / trap checkers (suite 02) -
P2=$FT/02_pipeline_hazard_stress
add core core_asm_raw_war_waw_forwarding_load_use_csr_use_stalls       "make -C $P2 test_hazards"
add core core_asm_taken_branch_flushes_wrong_path_jal_jalr_link        "make -C $P2 test_branch_collision"
add core core_asm_clint_timer_irq_mcause_mepc_and_mret_resume          "make -C $P2 test_interrupts"
add core core_asm_irq_on_bubbles_and_stalls_mepc_correct_resume        "make -C $P2 test_irq_bubble"
add core core_asm_ecall_ebreak_illegal_trap_flush_and_mret             "make -C $P2 test_exceptions"
add core core_asm_byte_halfword_store_strobes_load_sign_zero_extend    "make -C $P2 test_subwords"
add core core_asm_44_illegal_encodings_trap_with_no_side_effect        "make -C $P2 test_illegal"
add core core_asm_misaligned_branch_jump_target_trap_jalr_clears_bit0  "make -C $P2 test_misaligned"
add core core_asm_misaligned_load_store_trap_and_never_reach_bus       "make -C $P2 test_misaligned_ldst"
add core core_asm_all_25_csrs_rw_set_clear_warl_and_counter_inhibit    "make -C $P2 test_csr_exhaustive"
add core core_asm_alu_operand_value_class_cross_all_r_and_i_ops        "make -C $P2 test_alu_corners"
add core core_asm_vectored_mtvec_simultaneous_and_nested_traps         "make -C $P2 test_trap_vectored_nested"
add core core_asm_x1_to_x31_as_rd_rs1_rs2_offsets_to_4kib              "make -C $P2 test_isa_operands"
add core core_asm_zicntr_cycle_time_instret_inhibit_carry_deltas       "make -C $P2 test_zicntr"
add core core_asm_csr_fields_values_ro_write_traps_csr_trap_ordering   "make -C $P2 test_csr_fields"
add core core_asm_fence_i_self_modifying_irq_vs_exception_wfi_wakeup   "make -C $P2 test_trap_corners"
# --- core: riscv-arch-test subsets against Spike (suite 03) ------------------------------
add core core_arch_subset_addi_add_lui_sll_slt_xor_vs_spike            "make -C $FT/03_cpu_core_arch test_alu_arch"
add core core_arch_subset_beq_bne_jal_jalr_vs_spike                    "make -C $FT/03_cpu_core_arch test_branch_arch"
add core core_arch_subset_lw_sw_lh_lb_alignment_vs_spike               "make -C $FT/03_cpu_core_arch test_memory_arch"
add core core_arch_subset_ecall_ebreak_fence_vs_spike                  "make -C $FT/03_cpu_core_arch test_priv_arch"
add core core_arch_subset_csrrw_csrrs_vs_spike                         "make -C $FT/03_cpu_core_arch test_zicsr_arch"

# --- core_std: standard suites on riscv_cpu alone (standard_core_tests) -------------------
add core_std core_std_riscv_arch_test_rv32i_zicsr_priv_signatures_vs_spike "cd $SC/01_riscv_arch_test && python3 run_core_arch_test.py"
add core_std core_std_berkeley_rv32ui_self_checking_programs_tohost       "cd $SC/02_berkeley_riscv_tests && python3 run_berkeley_tests.py"
add core_std core_std_coremark_list_matrix_state_crc_with_crc_check       "cd $SC/03_eembc_coremark && python3 run_coremark.py"
add core_std core_std_dhrystone_2_1_benchmark_with_result_check           "cd $SC/04_dhrystone && python3 run_dhrystone.py"
add core_std core_std_embench_crc32_edn_matmult_sha256_self_check         "cd $SC/05_embench_iot && python3 run_embench.py"
add core_std core_std_torture_raw_loaduse_branch_memory_random_programs   "cd $SC/06_google_riscv_dv_torture && python3 run_torture.py"

# --- core_random: memory latency / pipeline-freeze randomisation (5.6) --------------------
# the 18 suite-02 programs, every seed, per RAM-latency : ExternalStall-% configuration
add core_random core_random_asm_programs_0_ram_wait_states_0pct_freeze  "make -C $P2 test_random CONFIGS=0:0 SEEDS='$SEEDS'"
add core_random core_random_asm_programs_1_ram_wait_state_0pct_freeze   "make -C $P2 test_random CONFIGS=1:0 SEEDS='$SEEDS'"
add core_random core_random_asm_programs_3_ram_wait_states_0pct_freeze  "make -C $P2 test_random CONFIGS=3:0 SEEDS='$SEEDS'"
add core_random core_random_asm_programs_0_ram_wait_states_25pct_freeze "make -C $P2 test_random CONFIGS=0:25 SEEDS='$SEEDS'"
add core_random core_random_asm_programs_2_ram_wait_states_25pct_freeze "make -C $P2 test_random CONFIGS=2:25 SEEDS='$SEEDS'"
for s in $SEEDS; do
add core_random core_random_riscv_arch_test_0_to_4_ram_wait_states_seed$s "cd $SC/01_riscv_arch_test && python3 run_core_arch_test.py --wait-random --seed $s"
add core_random core_random_berkeley_rv32ui_0_to_4_ram_wait_states_seed$s "cd $SC/02_berkeley_riscv_tests && python3 run_berkeley_tests.py --wait-random --seed $s"
add core_random core_random_torture_programs_0_to_4_ram_wait_states_seed$s "cd $SC/06_google_riscv_dv_torture && python3 run_torture.py --wait-random --seed $s"
done

# =========================================================================================
# SoC
# =========================================================================================
# --- soc_unit: peripheral IPs alone, APB VIP as master (SoC_verification/unit_tests) ------
add soc_unit soc_unit_gpio_reset_values_direction_output_vip_input_readback "soc_uvm unit_tests/gpio run"
add soc_unit soc_unit_clint_mtime_count_mtimecmp_timer_irq_msip_sw_irq      "soc_uvm unit_tests/clint run"
add soc_unit soc_unit_plic_pending_masking_priority_threshold_claim_complete "soc_uvm unit_tests/plic run"
add soc_unit soc_unit_sysctrl_sys_id_reset_cause_vector_remap_soft_resets   "soc_uvm unit_tests/sysctrl run"
add soc_unit soc_unit_uart_8n1_registers_tx_frame_rx_byte_irqs_overrun      "soc_uvm unit_tests/uart run"
add soc_unit soc_unit_spi_divider_cs_modes_watermarks_frames_all_modes      "soc_uvm unit_tests/spi run"
# --- soc_unit: bus fabric, debugger, accelerator alone -----------------------------------
add soc_unit soc_unit_ahb_mux_cpu_vs_debugger_arbitration_and_core_halt     "make -C $FT/04_bus_fabric test_ahb_mux"
add soc_unit soc_unit_ahb_apb_bridge_setup_access_phases_wait_states_reads  "make -C $FT/04_bus_fabric test_apb_bridge"
add soc_unit soc_unit_debugger_adp_commands_over_uart_ft1248_and_bus_mux    "make -C $FT/06_debugger_subsystem test_adp_protocol"
add soc_unit soc_unit_debugger_block_every_adp_command_links_errors_random  "make -C $FT/08_debugger_verification test_block"
add soc_unit soc_unit_rconvcotm_ahb_model_load_and_mnist_inference          "make -C $FT/05_peripherals test_rconvcotm"

# --- soc: coreless SoC, AHB VIP in place of the CPU (SoC_verification/soc_coreless) -------
add soc soc_coreless_reset_values_and_telemetry_outputs                    "soc_uvm soc_coreless test_reset"
add soc soc_coreless_single_ahb_read_write_to_every_slave                  "soc_uvm soc_coreless test_single_rw"
add soc soc_coreless_byte_halfword_ahb_accesses_to_memories_and_regs      "soc_uvm soc_coreless test_subword"
add soc soc_coreless_address_decode_all_slaves_and_unmapped_holes          "soc_uvm soc_coreless test_addr_decode"
add soc soc_coreless_gpio_vip_loopback_and_edge_irq                        "soc_uvm soc_coreless test_gpio_vip"
add soc soc_coreless_clint_timer_and_software_irq_through_ahb             "soc_uvm soc_coreless test_clint_irq"
add soc soc_coreless_peripheral_irq_to_plic_mextint_claim_complete        "soc_uvm soc_coreless test_plic_irq"
add soc soc_coreless_sysctrl_boot_rom_to_iram_remap                        "soc_uvm soc_coreless test_remap"
add soc soc_coreless_concurrent_iram_dram_gpio_traffic_stress              "soc_uvm soc_coreless test_stress"
add soc soc_coreless_all_sequences_back_to_back_suite                      "soc_uvm soc_coreless test_all_suite"
add soc soc_coreless_every_register_reset_value_rw_fields                  "soc_uvm soc_coreless test_reg_all"
add soc soc_coreless_resets_during_bus_traffic                             "soc_uvm soc_coreless test_reset_traffic"
add soc soc_coreless_resets_during_bus_traffic_ram_wait_states             "soc_uvm soc_coreless test_reset_traffic_ws"
add soc soc_coreless_concurrent_traffic_stress_ram_wait_states             "soc_uvm soc_coreless test_stress_ws"
# --- soc: full SoC, CPU firmware + VIPs (SoC_verification/soc_full_core) -----------------
add soc soc_fw_boot_memory_march_walking_ones_scratchpad                   "soc_uvm soc_full_core test_bringup"
add soc soc_fw_gpio_output_drive_and_vip_input_handshake                   "soc_uvm soc_full_core test_gpio"
add soc soc_fw_uart_string_tx_checked_by_uart_vip                          "soc_uvm soc_full_core test_uart"
add soc soc_fw_spi_controller_read_cmd_0x03_from_flash_model               "soc_uvm soc_full_core test_spi"
add soc soc_fw_clint_mtimecmp_timer_irq_to_core_isr                        "soc_uvm soc_full_core test_clint_timer"
add soc soc_fw_clint_msip_software_irq_to_core_isr                         "soc_uvm soc_full_core test_clint_sw"
add soc soc_fw_gpio_edge_to_plic_to_mextint_claim_complete                 "soc_uvm soc_full_core test_plic"
add soc soc_fw_nested_timer_sw_irqs_with_memory_branch_stress              "soc_uvm soc_full_core test_stress"
add soc soc_fw_spi_boot_rom_loads_test_stream_mode0                        "soc_uvm soc_full_core test_boot_mode0"
add soc soc_fw_spi_boot_rom_loads_ext_rom_then_test_mode1                  "soc_uvm soc_full_core test_boot_mode1"
add soc soc_fw_all_peripherals_and_irqs_combined_suite                     "soc_uvm soc_full_core test_suite"
add soc soc_fw_random_resets_while_cpu_runs                                "soc_uvm soc_full_core test_reset_stress"
add soc soc_fw_random_resets_while_cpu_runs_ram_wait_states                "soc_uvm soc_full_core test_reset_stress_ws"
add soc soc_fw_irq_and_memory_stress_ram_wait_states                       "soc_uvm soc_full_core test_stress_ws"
add soc soc_fw_rconvcotm_accelerator_inference_plic_irq_and_corners        "soc_uvm soc_full_core test_rconvcotm"
if [ "$LONG" = "1" ]; then
add soc soc_coreless_long_random_traffic_liveness                          "soc_uvm soc_coreless test_longrun"
add soc soc_fw_10m_cycle_long_run_liveness                                 "soc_uvm soc_full_core test_longrun"
add soc soc_fw_long_run_liveness_ram_wait_states                           "soc_uvm soc_full_core test_longrun_ws"
fi
# --- soc: directed programs on the full SoC (suite 02 / suite 05) ------------------------
add soc soc_asm_back_to_back_apb_writes_reads_gpio_uart_clint              "make -C $P2 test_apb_stress"
add soc soc_asm_unmapped_holes_answer_ahb_error_gives_access_faults        "make -C $P2 test_access_fault_soc"
add soc soc_asm_gpio_registers_output_input_from_cpu                       "make -C $FT/05_peripherals test_gpio"
add soc soc_asm_uart_registers_and_transmit_from_cpu                       "make -C $FT/05_peripherals test_uart"
add soc soc_asm_clint_mtime_mtimecmp_msip_from_cpu                         "make -C $FT/05_peripherals test_clint"
add soc soc_asm_plic_mmode_4_source_priority_enable_claim_from_cpu         "make -C $FT/05_peripherals test_plic"
add soc soc_sysctrl_boot_strap_rom_and_spi_boot_soft_reset                 "make -C $FT/05_peripherals test_boot_sysctrl"
# --- soc: debugger in the full SoC (suites 06, 08) ---------------------------------------
add soc soc_debugger_external_stall_instret_pulse_single_step_core_reset   "make -C $FT/06_debugger_subsystem test_features"
add soc soc_debugger_store_halted_in_data_phase_and_dbg_writes_keep_hwstrb "make -C $FT/06_debugger_subsystem test_hwstrb"
add soc soc_debugger_halt_step_gpr_csr_pc_trace_upload_irq_reset_ft1248    "make -C $FT/08_debugger_verification test_soc"
# --- soc: bare-metal C programs on the full SoC (suite 07) -------------------------------
add soc soc_c_hello_world_over_uart                                        "make -C $FT/07_soc_system_benchmarks test_hello"
add soc soc_c_matrix_multiply_with_result_check                            "make -C $FT/07_soc_system_benchmarks test_matmul"
add soc soc_c_quicksort_with_result_check                                  "make -C $FT/07_soc_system_benchmarks test_qsort"
# --- soc: SPI boot flow end to end, boot ROM + SPI partner model (suite 09) -------------
B9=$FT/09_spi_boot_e2e
add soc soc_spi_boot_mode0_rom_loader_loads_test_into_ram                  "make -C $B9 s1"
add soc soc_spi_boot_mode1_rom_loads_second_stage_rom_then_test            "make -C $B9 s2"
add soc soc_spi_boot_partner_not_armed_error_e1_debugger_readout           "make -C $B9 s3"
add soc soc_spi_boot_rejects_chunk_in_iram_dram_gap_error_e2               "make -C $B9 s4_gap"
add soc soc_spi_boot_rejects_chunk_below_iram_error_e2                     "make -C $B9 s4_below"
add soc soc_spi_boot_rejects_chunk_above_dram_error_e2                     "make -C $B9 s4_above"
add soc soc_spi_boot_rejects_chunk_past_iram_end_error_e2                  "make -C $B9 s4_iram_end"
add soc soc_spi_boot_rejects_chunk_past_dram_end_error_e2                  "make -C $B9 s4_dram_end"
add soc soc_spi_boot_rejects_chunk_larger_than_ram_window_error_e2         "make -C $B9 s4_oversize"
add soc soc_spi_boot_then_debugger_core_reset_restarts_in_ram_no_rom       "make -C $B9 s5"
add soc soc_spi_boot_then_sysctrl_soft_reset_boots_again_through_rom       "make -C $B9 s6"
add soc soc_spi_boot_soc_reset_does_not_rewind_spi_partner                 "make -C $B9 s7"
add soc soc_spi_boot_mode1_with_pi4_timed_partner_poll200_lat300           "make -C $B9 s8a"
add soc soc_spi_boot_mode0_with_5x_slower_pi4_partner_poll1000_lat500      "make -C $B9 s8b"
add soc soc_spi_boot_random_system_resets_during_boot_then_clean_boot      "make -C $B9 s9"
add soc soc_spi_boot_debugger_reset_then_debugger_soft_reset_boots_rom   "make -C $B9 s10a"
add soc soc_spi_boot_debugger_reset_then_program_soft_reset_boots_rom    "make -C $B9 s10b"
add soc soc_spi_boot_soft_reset_inside_held_debugger_reset_stays_in_ram  "make -C $B9 s10c"

# --- soc_board: FPGA board tops and the Raspberry Pi 4 SPI partner (iverilog, host gcc) ---
# the two board-top simulations take 1-1.5 h each in iverilog: only with BOARD=1
if [ "$BOARD" = "1" ]; then
add soc_board soc_board_basys3_top_debugger_uart_spi_boot_pins_leds        "board_sim fpga/sim/run_sim.sh"
add soc_board soc_board_zcu102_top_clocking_debugger_uart_spi_pins_leds    "board_sim fpga/zcu102/sim/run_sim.sh"
fi
add soc_board soc_board_spi_master_rtl_vs_pi4_slave_timing_model           "pi_partner_sim"
add soc_board soc_board_pi4_slave_firmware_core_and_protocol_host_tests    "make -C software/rpi4_spi_slave test"

selected() {   # $1 group, $2 name
    local ok=1 w
    for w in $SETS; do [[ "$1" == "$w" || "$1" == "$w"_* ]] && ok=0; done
    [ $ok -eq 0 ] || return 1
    [ -z "${ONLY:-}" ] && return 0
    for w in $ONLY; do [[ "$2" == *"$w"* ]] && return 0; done
    return 1
}

if [ "${LIST:-0}" = "1" ]; then
    n=0
    for st in "${STEPS[@]}"; do IFS='|' read -r g n_ c <<< "$st"; selected "$g" "$n_" && { n=$((n+1)); printf "%-11s %-68s %s\n" "$g" "$n_" "$c"; }; done
    echo "$n steps"
    exit 0
fi

if [ "$SIM" = "vcs" ]; then
    command -v vcs >/dev/null 2>&1 || { echo "ERROR: vcs not found (load the Synopsys VCS environment first)"; exit 2; }
    [ "$COV" = "1" ] && { command -v urg >/dev/null 2>&1 || { echo "ERROR: urg not found (VCS coverage reports)"; exit 2; }; }
else
if ! command -v vsim >/dev/null 2>&1; then
    # environment modules are a shell function: source the init script if needed
    [ -z "$(type -t module)" ] && [ -f /etc/profile.d/modules.sh ] && . /etc/profile.d/modules.sh
    module load mentor/questasim/2023.4_5 >/dev/null 2>&1 || true
fi
command -v vsim >/dev/null 2>&1 || { echo "ERROR: vsim not found (module load mentor/questasim/2023.4_5)"; exit 2; }
fi
# after the tool check (the shim calls the real tools found above):
if [ "$SIM" = "vcs" ] || [ "$COV" = "1" ]; then
    # every vlib/vlog/vsim of every step goes through scripts/simshim (scripts/sim.mk does the
    # same for the Makefiles; the python runners look at SIM_SHIM_DIR)
    export SIM_SHIM_DIR="$REPO/rtl_verification/scripts/simshim"
    export PATH="$SIM_SHIM_DIR:$PATH"
    [ "$COV" = "1" ] && export COV_DIR="${COV_DIR:-$OUT/coverage_db}"
fi

if ! command -v riscv64-unknown-elf-gcc >/dev/null 2>&1 && \
   ! command -v riscv32-unknown-elf-gcc >/dev/null 2>&1 && \
   ! command -v riscv-none-elf-gcc >/dev/null 2>&1; then
    [ -z "$(type -t module)" ] && [ -f /etc/profile.d/modules.sh ] && . /etc/profile.d/modules.sh
    module load riscv32/riscv32 >/dev/null 2>&1 || true
fi

mkdir -p "$OUT"
SUMMARY="$OUT/regress_summary.txt"
{
  echo "1TOPS SoC regression  $STAMP"
  echo "git: $(git -c safe.directory='*' log --oneline -1 2>/dev/null)  $(git -c safe.directory='*' status --porcelain 2>/dev/null | grep -c . ) uncommitted file(s)"
  if [ "$SIM" = "vcs" ]; then echo "simulator: $(vcs -ID 2>/dev/null | grep -m1 -i 'version')  (SIM=vcs)"
  else echo "simulator: $(vsim -version 2>/dev/null | head -1)"; fi
  [ "$COV" = "1" ] && echo "coverage: on, databases in ${COV_DIR#$REPO/}"
  echo "groups: $SETS   seeds: $SEEDS   long runs: $LONG   board sims: $BOARD"
  echo
  printf "%-11s %-68s %-6s %8s %6s  %s\n" GROUP STEP RESULT SECONDS XFAIL LOG
} > "$SUMMARY"

n_pass=0; n_fail=0; n_skip=0; t_start=$(date +%s)
for st in "${STEPS[@]}"; do
    IFS='|' read -r g n c <<< "$st"
    selected "$g" "$n" || continue
    log="$OUT/$n.log"
    printf "%-11s %-68s ... " "$g" "$n"
    t0=$(date +%s)
    ( STEP_LOG="$log"; eval "$c" ) > "$log" 2>&1
    rc=$?
    dt=$(( $(date +%s) - t0 ))
    xf=$(awk '{
        if (match($0, /[0-9]+[[:space:]]+XFAIL/)) {
            s = substr($0, RSTART, RLENGTH); gsub(/[^0-9].*/, "", s); sum += s + 0
        } else if ($0 ~ /\[XFAIL/) {
            sum += 1
        }
    } END { print sum + 0 }' "$log")
    skip_msg=""                          # a tool or test source missing here: environment, not RTL
    if [ $rc -eq 0 ]; then res=PASS; n_pass=$((n_pass+1))
    elif grep -aq '^\[REGRESS SKIP\]' "$log"; then
        skip_msg="$(grep -a -m1 '^\[REGRESS SKIP\]' "$log" | sed 's/^\[REGRESS SKIP\] *//')"
    elif grep -aq 'Spike (reference model) not found' "$log"; then
        skip_msg="Spike not found ($(grep -a -m1 'searched:' "$log" | sed 's/^ *searched: *//')); set SPIKE_BIN"
    elif grep -aq 'Source file for .* not found' "$log" && grep -aq 'RESULTS: 0 PASSED' "$log"; then
        skip_msg="$(grep -a -m1 'searched:' "$log" | sed 's/^ *searched: *//') is not readable; set ARCH_TEST_DIR"
    else res=FAIL; n_fail=$((n_fail+1)); fi
    if [ -n "$skip_msg" ]; then res=SKIP; n_skip=$((n_skip+1)); fi
    printf "%s  %5ss  xfail %s\n" "$res" "$dt" "$xf"
    printf "%-11s %-68s %-6s %8s %6s  %s\n" "$g" "$n" "$res" "$dt" "$xf" "${log#$REPO/}" >> "$SUMMARY"
    if [ "$res" = FAIL ]; then
        grep -aE '\[CHECK\] FAIL|FAILED|\*\* Error|UVM_(ERROR|FATAL) :[[:space:]]*[1-9]' "$log" | head -n 4 | sed 's/^/           /'
    elif [ "$res" = SKIP ]; then
        echo "           not run: $skip_msg"
    fi
done

{
  echo
  echo "TOTAL: $((n_pass+n_fail+n_skip)) steps, $n_pass passed, $n_fail failed, $n_skip not run (environment), $(( $(date +%s) - t_start )) s"
  if [ $n_fail -ne 0 ]; then echo "REGRESSION FAILED"
  elif [ $n_skip -ne 0 ]; then echo "REGRESSION INCOMPLETE: no failures, $n_skip step(s) not run"
  else echo "REGRESSION PASSED"; fi
} >> "$SUMMARY"
if [ "$COV" = "1" ]; then
    # coverage of everything that ran (failing steps included: their holes are real)
    python3 "$REPO/rtl_verification/scripts/cov_report.py" --sim "$SIM" --cov-dir "$COV_DIR" --out "$OUT/coverage" \
        > "$OUT/coverage_report.log" 2>&1 \
        && echo "coverage: $OUT/coverage/coverage_summary.md" >> "$SUMMARY" \
        || echo "coverage: report FAILED, see ${OUT#$REPO/}/coverage_report.log" >> "$SUMMARY"
fi
cp "$SUMMARY" "$REPO/rtl_verification/regression_logs/latest_summary.txt"
echo; tail -n 2 "$SUMMARY"; echo "summary: ${SUMMARY#$REPO/}"
[ $n_fail -ne 0 ] && exit 1
[ $n_skip -ne 0 ] && exit 3
exit 0
}
