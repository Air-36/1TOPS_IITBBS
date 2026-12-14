# Coverage summary (questa)  2026-12-14 21:47

Databases merged: 627. Exclusions: applied from coverage/exclusions/.

## Code coverage (statement / branch / toggle; goal per checklist)

| Item | Scope | Statement | Branch | Toggle | Condition | FSM | Goal | Status |
|---|---|---|---|---|---|---|---|---|
| 5.9 | core | 98.08 % | 97.14 % | 83.76 % | 86.67 % | - | 95 % | OPEN |
| 6.16 | soc | 63.22 % | 50.03 % | 48.81 % | 19.28 % | 35.90 % | 95 % | OPEN |
|  |  | not in the databases: riscv_soc_asic |  |  |  |  |  |  |
| 4.9 | unit | 98.33 % | 97.62 % | 99.91 % | 100.00 % | - | reviewed | REVIEW |

## Functional coverage (union over all benches; goal 100 % or a written waiver)

Coverage per covergroup = mean of its coverpoints and crosses; bins = covered / total bins.
Missing bins: `functional_holes.txt` (Questa) or the urg report.

**4.14** base-ISA opcodes, load/store sizes: mean 98.80 % over 2 covergroups (OPEN)

| Covergroup | Coverage | Bins | Status |
|---|---|---|---|
| `core_cov/cg_ldst` | 97.60 % | 105 / 109 | OPEN |
| `core_cov/cg_retire` | 100.00 % | 118 / 118 | PASS |

**5.8** instruction, hazard, trap, CSR, bus delay buckets: mean 96.18 % over 32 covergroups (OPEN)

| Covergroup | Coverage | Bins | Status |
|---|---|---|---|
| `core_cov/cg_alu_i` | 100.00 % | 314 / 314 | PASS |
| `core_cov/cg_alu_r` | 100.00 % | 514 / 514 | PASS |
| `core_cov/cg_boot` | 41.67 % | 2 / 5 | OPEN |
| `core_cov/cg_branch` | 100.00 % | 46 / 46 | PASS |
| `core_cov/cg_bus` | 100.00 % | 51 / 51 | PASS |
| `core_cov/cg_cntr` | 100.00 % | 13 / 13 | PASS |
| `core_cov/cg_csr` | 100.00 % | 109 / 109 | PASS |
| `core_cov/cg_csr_field` | 100.00 % | 17 / 17 | PASS |
| `core_cov/cg_csr_order` | 100.00 % | 6 / 6 | PASS |
| `core_cov/cg_csr_ro_ill` | 100.00 % | 14 / 14 | PASS |
| `core_cov/cg_csr_val` | 100.00 % | 55 / 55 | PASS |
| `core_cov/cg_csr_warl` | 100.00 % | 2 / 2 | PASS |
| `core_cov/cg_ebu` | 60.00 % | 3 / 5 | OPEN |
| `core_cov/cg_exc` | 100.00 % | 48 / 48 | PASS |
| `core_cov/cg_extstall` | 95.24 % | 8 / 9 | OPEN |
| `core_cov/cg_fwd` | 95.83 % | 57 / 58 | OPEN |
| `core_cov/cg_int` | 88.76 % | 47 / 58 | OPEN |
| `core_cov/cg_int_defer` | 100.00 % | 5 / 5 | PASS |
| `core_cov/cg_int_exc` | 100.00 % | 7 / 7 | PASS |
| `core_cov/cg_ldst` | 97.60 % | 105 / 109 | OPEN |
| `core_cov/cg_ldst_imm` | 100.00 % | 23 / 23 | PASS |
| `core_cov/cg_lwstall` | 100.00 % | 32 / 32 | PASS |
| `core_cov/cg_mret` | 100.00 % | 3 / 3 | PASS |
| `core_cov/cg_pipe` | 100.00 % | 29 / 29 | PASS |
| `core_cov/cg_regs` | 100.00 % | 93 / 93 | PASS |
| `core_cov/cg_retire` | 100.00 % | 118 / 118 | PASS |
| `core_cov/cg_rf_bypass` | 100.00 % | 2 / 2 | PASS |
| `core_cov/cg_shift` | 100.00 % | 63 / 63 | PASS |
| `core_cov/cg_smc` | 100.00 % | 2 / 2 | PASS |
| `core_cov/cg_trap_prio` | 100.00 % | 1 / 1 | PASS |
| `core_cov/cg_upper` | 100.00 % | 14 / 14 | PASS |
| `core_cov/cg_xfer_off` | 98.57 % | 28 / 29 | OPEN |

**6.3** register fields and peripheral modes: mean 31.43 % over 27 covergroups (OPEN)

| Covergroup | Coverage | Bins | Status |
|---|---|---|---|
| `clint_cov/cg_acc` | 86.11 % | 16 / 20 | OPEN |
| `clint_cov/cg_cmp` | 75.00 % | 2 / 3 | OPEN |
| `clint_cov/cg_timer` | 100.00 % | 7 / 7 | PASS |
| `clint_cov/cg_wr` | 68.52 % | 11 / 16 | OPEN |
| `gpio_cov/cg_acc` | 52.56 % | 13 / 41 | OPEN |
| `gpio_cov/cg_corner` | 50.00 % | 2 / 4 | OPEN |
| `gpio_cov/cg_irq` | 12.50 % | 1 / 8 | OPEN |
| `gpio_cov/cg_out` | 33.33 % | 4 / 12 | OPEN |
| `gpio_cov/cg_pin` | 18.23 % | 3 / 98 | OPEN |
| `gpio_cov/cg_pins` | 42.86 % | 6 / 14 | OPEN |
| `plic_cov/cg_acc` | 44.44 % | 6 / 29 | OPEN |
| `plic_cov/cg_arb` | 8.04 % | 3 / 28 | OPEN |
| `plic_cov/cg_cfg` | 0.00 % | 0 / 22 | OPEN |
| `plic_cov/cg_claim` | 40.00 % | 2 / 5 | OPEN |
| `plic_cov/cg_en` | 29.17 % | 3 / 14 | OPEN |
| `plic_cov/cg_ext` | 100.00 % | 2 / 2 | PASS |
| `spi_cov/cg_acc` | 0.00 % | 0 / 47 | OPEN |
| `spi_cov/cg_ctrl` | 0.00 % | 0 / 15 | OPEN |
| `spi_cov/cg_fifo` | 0.00 % | 0 / 9 | OPEN |
| `spi_cov/cg_frame` | 0.00 % | 0 / 79 | OPEN |
| `spi_cov/cg_ie` | 0.00 % | 0 / 6 | OPEN |
| `sysctrl_cov/cg_acc` | 20.00 % | 3 / 18 | OPEN |
| `sysctrl_cov/cg_corner` | 0.00 % | 0 / 5 | OPEN |
| `sysctrl_cov/cg_ctl` | 33.33 % | 3 / 9 | OPEN |
| `uart_cov/cg_char` | 14.58 % | 3 / 20 | OPEN |
| `uart_cov/cg_intr` | 0.00 % | 0 / 2 | OPEN |
| `uart_cov/cg_reg` | 20.00 % | 4 / 20 | OPEN |

**6.15** address map, interrupt sources, boot paths: mean 52.77 % over 11 covergroups (OPEN)

| Covergroup | Coverage | Bins | Status |
|---|---|---|---|
| `apb_bridge_cov/cg_xfer` | 58.33 % | 17 / 24 | OPEN |
| `soc_cov/cg_boot` | 29.17 % | 3 / 13 | OPEN |
| `soc_cov/cg_dbg_link` | 0.00 % | 0 / 2 | OPEN |
| `soc_cov/cg_irq` | 78.33 % | 18 / 24 | OPEN |
| `soc_cov/cg_master` | 63.38 % | 25 / 46 | OPEN |
| `soc_cov/cg_reset` | 25.00 % | 2 / 12 | OPEN |
| `uncore_cov/cg_b2b` | 83.33 % | 16 / 24 | OPEN |
| `uncore_cov/cg_dphase` | 78.33 % | 17 / 26 | OPEN |
| `uncore_cov/cg_map` | 74.09 % | 30 / 41 | OPEN |
| `uncore_cov/cg_periph_rst` | 0.00 % | 0 / 2 | OPEN |
| `uncore_cov/cg_strb` | 90.48 % | 19 / 23 | OPEN |

**dbg** debugger (ADP, step controller, bus mux, debug registers, UART / FT1248 links): mean 12.55 % over 13 covergroups (OPEN)

| Covergroup | Coverage | Bins | Status |
|---|---|---|---|
| `adp_cov/cg_bus` | 0.00 % | 0 / 12 | OPEN |
| `adp_cov/cg_cmd` | 0.00 % | 0 / 43 | OPEN |
| `ahb_mux_cov/cg_arb` | 20.00 % | 2 / 13 | OPEN |
| `coredbg_cov/cg_latch` | 27.23 % | 7 / 20 | OPEN |
| `coredbg_cov/cg_misc` | 37.50 % | 2 / 5 | OPEN |
| `coredbg_cov/cg_reg` | 0.00 % | 0 / 26 | OPEN |
| `dbg_step_cov/cg_tr` | 0.00 % | 0 / 10 | OPEN |
| `dbg_uart_cov/cg_div` | 0.00 % | 0 / 5 | OPEN |
| `dbg_uart_cov/cg_rx` | 0.00 % | 0 / 7 | OPEN |
| `dbg_uart_cov/cg_tx` | 66.67 % | 3 / 4 | OPEN |
| `ft1248_cov/cg_end` | 0.00 % | 0 / 3 | OPEN |
| `ft1248_cov/cg_tr` | 11.76 % | 2 / 17 | OPEN |
| `ft1248_cov/cg_xfer` | 0.00 % | 0 / 12 | OPEN |

**4.x** unit benches (ALU, branch, controller, hazard, register file): mean 100.00 % over 5 covergroups (PASS)

| Covergroup | Coverage | Bins | Status |
|---|---|---|---|
| `alu_coverage/alu_cg` | 100.00 % | 127 / 127 | PASS |
| `branch_coverage/branch_cg` | 100.00 % | 69 / 69 | PASS |
| `controller_coverage/controller_cg` | 100.00 % | 197 / 197 | PASS |
| `hazard_coverage/hazard_cg` | 100.00 % | 32 / 32 | PASS |
| `regfile_coverage/regfile_cg` | 100.00 % | 132 / 132 | PASS |


Holes: see the detailed reports in this directory; every hole is closed by a test,
fixed in the RTL, or waived in coverage_impl.md section 6 (never by editing the model).
