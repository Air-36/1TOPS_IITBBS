# Phase 3: Core with software and random streams (G5, items 5.1–5.10)

**Scope:** the core (`riscv_cpu`) running compliance tests, software benchmarks and random instruction streams, compared with the Spike ISS where possible, with and without random memory wait states.
**Benches:** `rtl_verification/standard_core_tests/01..06` (core + testbench RAM `source/main/ahb_ram.v`), `rtl_verification/final_tests/03_cpu_core_arch` (suite 03, a named subset of the arch tests), and the suite 02 sweep (5.6, described in [Phase 2](phase2_core_sanity.md) §3).
**Regression steps:** `std01`–`std06`, `suite03_arch`, `arch_waitrand_s1..3`, `berkeley_waitrand_s1..3`, `torture_waitrand_s1..3`, `suite02_latency_sweep`.

## 1. Environment

Each `tb_core_<suite>.sv` connects `riscv_cpu` directly to an AHB-Lite RAM model (`ahb_ram.v`) and loads a hex image with `+HEX=`. `--wait-random --seed <n>` (plusargs `+AHB_WAIT_RANDOM +AHB_WAIT_SEED=<n>`) gives every RAM access a random number of wait states.

| Suite | Runner | Reference / check |
|---|---|---|
| 01 riscv-arch-test | `run_core_arch_test.py` | **Spike ISS signature comparison** (5.1): the test is compiled once, run on Spike (`--isa=rv32i_zicsr`) and on the RTL; the testbench dumps the signature region (`+SIG=`), the runner compares word by word and prints `Signature MISMATCH!` with the first mismatching word (Spike vs DUT). Spike is found automatically (`/tools/spike/bin`); if it is missing the step is "not run" (exit 3), never a false PASS. |
| 02 Berkeley | `run_berkeley_tests.py` | self-checking (`tohost = 1`), `riscv-tests` macro style |
| 03 CoreMark | `run_coremark.py` | CoreMark's own CRC self-check |
| 04 Dhrystone | `run_dhrystone.py` | the program's own result checks (status word 1 = PASS), score printed |
| 05 Embench-IoT | `run_embench.py` | each kernel's `verify_benchmark()` |
| 06 torture | `run_torture.py` | self-checking programs (`[PASS] Torture Test PASSED!`) |

## 2. Test items

| ID | Feature | Tests | Check | Checklist |
|---|---|---|---|---|
| S-ARCH-1 | RV32I arithmetic/logic/immediate/upper-immediate | 21 arch tests: add, addi, and, andi, or, ori, xor, xori, sll, slli, srl, srli, sra, srai, slt, slti, sltu, sltiu, sub, lui, auipc | Spike signature | 5.1, 5.2 |
| S-ARCH-2 | Branches and jumps | 8: beq, bne, blt, bge, bltu, bgeu, jal, jalr | Spike signature | 5.1, 5.2 |
| S-ARCH-3 | Loads and stores, every size, aligned offsets | 8: lw, lh, lhu, lb, lbu, sw, sh, sb (`*-align-01`) | Spike signature | 5.1, 5.2 |
| S-ARCH-4 | `ecall`, `ebreak` traps | 2: ecall, ebreak | Spike signature | 5.3 |
| S-ARCH-5 | Zicsr: csrrw/s/c and the immediate forms | 6: `Zicsr-csrr{w,s,c}{,i}-00` (ACT4 format, run in signature mode; provenance `zicsr_env/SOURCE.txt`) | Spike signature (15,148–15,236 words) | 5.1, 5.3 |
| S-ARCH-6 | `fence` | `fence-01` (suite 03 only) | Spike signature | 5.2 |
| S-ARCH-7 | Same 45 tests with random memory wait states | `arch_waitrand_s1..3` | Spike signature | 5.6 |
| S-BRK-1 | rv32ui instruction tests | 22: add, addi, sub, and, or, xor, sll, srl, sra, slt, sltu, lui, auipc, beq, bne, blt, bge, jal, jalr, lw, sw, plus `hazard` | `tohost = 1` | 5.2 |
| S-BRK-2 | Same with random wait states | `berkeley_waitrand_s1..3` | `tohost = 1` | 5.6 |
| S-BM-1 | CoreMark 1.0 | `std03_coremark` (1 iteration, size 666) | CRC self-check; 1,341,745 ticks for 1 iteration (≈ 0.75 CoreMark/MHz), CPI 1.79 | 5.7 |
| S-BM-2 | Dhrystone 2.1 | `std04_dhrystone` | result checks; **0.71 DMIPS/MHz**, CPI 2.09 | 5.7 |
| S-BM-3 | Embench-IoT kernels | crc32, edn, matmult-int, nettle-sha256 | `verify_benchmark()`; CPI 1.77 | 5.7 |
| S-RND-1 | Generated hazard/stress streams | 5 programs: `torture_raw_hazards`, `torture_load_use_hazard`, `torture_branch_storm`, `torture_memory_stress`, `torture_complex_random` (150 random instructions, seed 12345) | self-check | 5.4, 5.5 |
| S-RND-2 | Same with random wait states | `torture_waitrand_s1..3` | self-check | 5.6 |
| S-LAT-1 | Memory latency and core back-pressure randomisation | suite 02 sweep: 9 programs × 5 configs × 3 seeds = 135 runs (see Phase 2 §3) | all suite 02 checkers | 5.6 |

## 3. How to run

```bash
cd rtl_verification/standard_core_tests/01_riscv_arch_test && python3 run_core_arch_test.py                 # 45 tests
python3 run_core_arch_test.py --test Zicsr-csrrw-00
python3 run_core_arch_test.py --wait-random --seed 2
cd ../02_berkeley_riscv_tests && python3 run_berkeley_tests.py [--wait-random --seed 1]
cd ../03_eembc_coremark && python3 run_coremark.py
cd ../04_dhrystone && python3 run_dhrystone.py
cd ../05_embench_iot && python3 run_embench.py
cd ../06_google_riscv_dv_torture && python3 run_torture.py [--wait-random --seed 1]
make -C rtl_verification/final_tests/03_cpu_core_arch test_all
```

## 4. Status (2026-12-08)

- `std01` 45/45, `arch_waitrand_s1..3` 45/45 each, `suite03_arch` 18/18 (`regression_logs/20261208_082224/`).
- `std02` 22/22, `std03`–`std06` PASS, `berkeley_waitrand_s1..3` 22/22, `torture_waitrand_s1..3` 5/5 (`regression_logs/20261207_211356/`).
- `suite02_latency_sweep` 135/135.
- Core bug list (5.10): N2, N3, N8, N9, N10, N11 fixed and re-verified; awaiting team approval (`changes_s3.md` §10).

## 5. Gaps found while writing this plan

These matter for G5 because several G5 items are marked Done.

| # | Gap | Effect on the checklist | Proposed action |
|---|---|---|---|
| G3-1 | **"riscv-dv" is not riscv-dv.** Suite 06 is 4 hand-written programs plus one program from `src/generate_torture_tests.py` with a **fixed seed** (12345, 150 instructions). There is no riscv-dv generator in the repo and no seed sweep. | 5.4 ("riscv-dv integrated") and 5.5 ("N seeds, typically 1k–10k, agreed with the coach") are marked Done but are not met as written. | Either integrate riscv-dv (it is on the EDA tool list's supporting tools) with a seed sweep and Spike trace comparison, or at least give the generator a `--seed` and run N seeds with a Spike comparison; agree N with the coach. |
| G3-2 | **The torture Spike step does not compare anything.** `run_torture.py` runs Spike only to see that the program does not crash Spike (exit code); results are never compared. It is also skipped silently when Spike is missing (`changes_s3.md` §10.5.1). | Torture passes rest on the programs' self-checks only. | Compare Spike's final register/memory state (or a signature region) with the RTL, like the arch runner. |
| G3-3 | **The Berkeley tests are re-implementations.** `generate_berkeley_tests.py` writes the 22 `rv32ui-p-*.S` files itself (`hazard` is not an official rv32ui test). They are not the official `riscv-tests` sources. 17 official rv32ui tests are missing: andi, ori, xori, slli, srli, srai, slti, sltiu, bltu, bgeu, lb, lbu, lh, lhu, sb, sh, simple (plus fence_i, ld_st, st_ld, ma_data in newer versions). | 5.2 asks for "100 % pass on rv32ui" (official tests). The instructions themselves are covered by the arch tests (S-ARCH-1..3). | Build the official `riscv-tests` rv32ui-p suite (same `tohost` convention) and run all of it; keep the local tests as extras. |
| G3-4 | Arch tests available but not run: `misalign1-jalr-01` (I), `fence-01` in std01, `Zifencei/Fencei`, and the privilege tests `misalign-{beq,bne,blt,bge,bltu,bgeu,jal}-01`, `misalign2-jalr-01`. | The N9 fix (R6) makes the branch/jump misalign tests applicable now. | Add them to `run_core_arch_test.py` groups and re-run. |
| G3-5 | **New finding (from code reading, not yet simulated): misaligned loads and stores are neither supported nor trapped.** `trap_unit.v` has no load/store address-misaligned exception (causes 4 and 6); `subword_unit.v` uses only the low address bits for lane selection, so e.g. `lw` from `addr % 4 = 2` puts an unaligned word transfer on AHB and returns rotated data, and `lh` at offset 1 returns the wrong halfword. The RISC-V spec allows either hardware support or a trap, not a silent wrong result. The privilege tests `misalign-{lh,lhu,lw,sh,sw}-01` would show it. | P1 for 5.10. | **Fixed by R14 (2026-12-10):** loads trap with cause 4 and stores with cause 6, `mtval` = address; the access is never put on the bus (`changes_s3.md` §16). Verify with suite 02 `test_misaligned_ldst` (phase 2 C-EXC-4) and, optionally, the 5 privilege arch tests. |
| G3-6 | CoreMark runs **1 iteration**; an official CoreMark score needs ≥ 10 s of run time and reported settings. | 5.7 needs "score recorded": the number is fine as an estimate, not as a reportable CoreMark score. | Record it as "CoreMark/MHz estimate, 1 iteration" in 5.7, or run more iterations once on a long simulation. |
| G3-7 | **No functional coverage** in any Phase 3 bench (no covergroups). *(2026-12-11: `core_cov` is bound into the core of every bench, incl. the `tb_core_*` benches; numbers pending the first `COV=1` run, see [coverage plan](coverage_plan.md) 5.8.)* 5.8 asks for instruction, hazard and protocol delay-bucket coverage. | 5.8 cannot be closed. | Shared retire monitor + covergroup (see [coverage plan](coverage_plan.md) §2), bound into `tb_core_*` and suite 02; delay buckets from the random wait-state runs. |
| G3-8 | All results are from Questa; the EDA tool list accepts VCS only (`changes_s3.md` §10.5.5). | Every G5 item needs a VCS re-run for sign-off. | VCS port. |
