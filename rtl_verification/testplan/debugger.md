# Debugger subsystem testplan (cross-phase: Phase 4 block level, Phase 5 full SoC)

**Scope:** the hardware debugger (`source/debugger/`: `riscv_debugger_top.sv`, the ADP command controller, UART and FT1248 links, `core_step_controller`, `core_debug_ahb` read window at `0x0B00_0000`) and the core features it relies on (`ExternalStall`, `InstrRetired`, debugger core reset, auto-halt on trap).
**Specification:** `source/debugger/COMMANDS.md` (corrected to the RTL in round 3, C11).
**Benches:** `rtl_verification/final_tests/06_debugger_subsystem/` (suite 06) and `rtl_verification/final_tests/08_debugger_verification/` (suite 08: `block/` and `soc/`).
**Regression steps:** `suite06_debugger`, `suite08_debugger_ver`.

No G4–G6 checklist item names the debugger. Its tests support 4.12 (reset PC), 5.10 (N8/N10/N11 found through debugger stalls), 6.6 (2-master AHB mux), 6.7 (unmapped read value), 6.14 (contention, wait states) and the G1 feature list.

## 1. Environment

| Bench | DUT | Reference and checks |
|---|---|---|
| suite 08 block (`tb_dbg_block.sv`, `tb_models.sv`, `sva_dbg.sv`) | `riscv_debugger_top` + `ahb_mux` + `core_step_controller` | host UART BFM and host FT1248 BFM (the repo's `f232h_ft1248_stream` device model); an **ADP reference model** written from `COMMANDS.md`; an AHB slave memory with random wait states, an ERROR region and a poll counter; a TB core master generating random traffic; bus monitors comparing master-side and slave-side transfers in order (no loss, duplication or mixing). SVA (Verilator run): AHB master hold/stability, no BUSY/SEQ, alignment, no X, single bursts, two-cycle ERROR response, step-controller state rules, AXI-stream hold on the byte channel. |
| suite 08 SoC (`tb_soc_dbg_full.sv`, programs `progA/B/D.S`) | full `riscv_soc_ahb` driven only through the debugger pins | black-box ADP host; register/PC/CSR values compared with the RTL state; protocol monitors on the shared bus |
| suite 06 `tb_debugger_features.sv` | full SoC | signal-level checks of `ExternalStall`, `InstrRetired`, core-only reset, `0x0B00_0000` readback, auto-halt on trap |
| suite 06 `tb_debugger.sv` | full SoC + FTDI FT1248 model | ADP over UART and FT1248, protocol isolation, step FSM, clock dividers |

**Verdicts (suite 08):** PASS, FAIL (new bug), XFAIL{id} (known bug reproduced), XPASS{id} (known bug gone: remove the tag). Every check goes to `results_block.txt` / `results_soc.txt`. Pass = `0 FAIL` in the summary line.

## 2. Test items

### 2.1 Block level (suite 08 `block/`, 529 checks in 19 groups)

| ID | Group | Feature |
|---|---|---|
| D-BLK-0 | G0 reset | outputs 0 and `HTRANS` IDLE during reset; UART TX idles high; banner after reset; default dividers on the ports; reset in the middle of a reply gives a clean banner; address register cleared |
| D-BLK-1 | G1 parser | lowercase commands; leading spaces; no space before the value; `0x`/`0X` prefixes; 9 digits keep the last 8; non-hex characters ignored; a second value replaces the first; CR and CRLF endings; empty and blank lines; unknown command → `?` |
| D-BLK-2 | G2 address | `A` with 1–8 digits (echo width), query, all-ones and zero addresses |
| D-BLK-3 | G3 read | `R` single and counted reads of bytes, halfwords and words; address auto-increment; byte-lane rotation at offsets 1–3; halfword at an odd address aligned down on the bus |
| D-BLK-4 | G4 write | `W` word, byte (lanes 0/1) and halfword writes; memory holds exactly the written lanes; ERROR response → `W!0x...`; `W` without value writes 0; write at the top of the address space |
| D-BLK-5 | G5 control/status | `C` status word {GPI8, GPO8}; set/clear of single bits (core reset port), full GPO8 overwrite; unknown sub-command changes nothing; GPI8 fault flags reported; 4-digit forms (`C 0202` halt, resume) |
| D-BLK-6 | G6 dividers | `D` FT1248 divider; `B` UART divider (reply at the old baud, next command at the new one), `B 01/02/03` forms; divider < 4 not applied; recovery after a wrong baud change |
| D-BLK-7 | G7 value/mask/fill | `V`/`M` set, query and echo widths; `F` with counts 0, 1, 2, 8; address advance; read-back of the fill |
| D-BLK-8 | G8 upload | `U` binary-safe upload (bytes 00, 0A, 0D, 04, 1B, FF), little-endian placement, 0/1/2/8/64 bytes, with core traffic; ERROR region → `U!`, also when only the last byte errors |
| D-BLK-9 | G9 poll | `P` against a counter register: match on the n-th read reports n; mask; `P` does not move the address |
| D-BLK-10 | G10 stdin | `S` console injection with and without a value |
| D-BLK-11 | G11 exit/passthrough | `X` leaves command mode; commands ignored in pass-through (no output, no bus); return to command mode |
| D-BLK-12 | G12 interfaces | every command class over FT1248; FT1248 clock at divider 1 (25 MHz) and 7; UART TX idle while FT1248 is selected; every FT1248 byte fully defined (no Z) |
| D-BLK-13 | G13 halt/step | halt (`ExternalStall`, no core progress for 300 cycles); edge-triggered instruction step; step-done status; cycle-step mode; step watchdog ends a step after 64 cycles if the core never retires; resume |
| D-BLK-14 | G14 step controller unit | `core_step_controller` transitions RUN/HALTED/STEPPING/DONE, done pulse, cycle step, auto-halt, release during a step, async reset in STEPPING |
| D-BLK-15 | G15 contention + wait states | for each slave wait setting: `F` 32 words, `R` 32 words, `U` 16 bytes and 16 byte reads against 100 % core traffic; master/slave transfer comparison |
| D-BLK-16 | G16 robustness | 3-clock RX glitch rejected; framing-error byte dropped; back-to-back commands without waiting for the prompt; RX byte never overwritten before the ADP takes it; resync after an interrupted upload |
| D-BLK-17 | G17 random fuzz (200 random commands) | random `A`/`R`/`F`/`V`/... commands with random CR/LF endings vs the reference model |
| D-BLK-18 | G18 global checks | mux keeps the core's waited request stable; slave bus obeys AHB-Lite (stable in waits, SINGLE, aligned, no X); debugger drives `HBURST = SINGLE`; every UART byte had a valid stop bit |

### 2.2 Full SoC (suite 08 `soc/`, 85 checks S0.1–S13.3)

| ID | Section | Feature | Example checks |
|---|---|---|---|
| D-SOC-0 | S0 | power-on: banner, default dividers, `halt_on_trap_en = 0`, debug registers readable | S0.1–S0.6 |
| D-SOC-1 | S1 | debugger memory traffic while the core runs: 16 write/read pairs, 8-word burst, `F` fill; the core's own self-check stays intact (no lost or corrupted core access) | S1.1–S1.7 |
| D-SOC-2 | S2 | halt: PC, memory and `INSTRET` frozen; status bits | S2.1–S2.3 |
| D-SOC-3 | S3 | readback through `0x0B00_0000`: 32 GPRs, PCF..PCW, decode/memory instruction, pipeline status, 8 CSRs, 64-bit `INSTRET`/`CYCLE`, unused register reads 0, GPR window read-only | S3.1–S3.13 |
| D-SOC-4 | S4 | 14 instruction steps over loads, stores, load-use, branches, `jal`/`ret`, `lui`, `auipc`: exactly one instruction each; step-done sticky bit | S4.1–S4.3 |
| D-SOC-5 | S5 | 8 cycle steps: one clock each | S5.1–S5.2 |
| D-SOC-6 | S6 | trace buffer: saturation at 16, AHB readback, content = PCs of the last 16 retired instructions, status layout | S6.1–S6.4 |
| D-SOC-7 | S7 | auto-halt on trap: illegal (cause 2, `mtval`, trap PC), `ebreak`, **misaligned jump (N9)**, `ecall` not armed, latch clear (W1C) resumes, core reset clears the latch, **0xFFFF_FFFF traps as illegal (N2)** | S7.1–S7.15 |
| D-SOC-8 | S8 | external interrupt with auto-halt armed does not freeze the core; after `mret` the program continues; **`mepc` never 0 (N8)** | S8.1–S8.4 |
| D-SOC-9 | S9 | debugger core reset: `INSTRET` 0 in reset, trace cleared, reset released while halted waits at 0x8000_0000, runs after resume | S9.1–S9.5 |
| D-SOC-10 | S10 | `U` upload of a program into IRAM, run after core reset; `P` polls a live counter | S10.1–S10.5 |
| D-SOC-11 | S11 | **unmapped read returns an AHB ERROR: reply `R!0xdeadc0de`** (6.7, R11); debugger responsive afterwards; baud divider changed by the debugger and by firmware, link follows | S11.1–S11.7 |
| D-SOC-12 | S12 | FT1248 link: status, IRAM burst, register readback, resume, every byte fully defined (no Z on bit 7), back to UART | S12.1–S12.7 |
| D-SOC-13 | S13 | global: every command got its prompt; **core never changed a waited AHB request (N3)**; shared bus stable in wait states | S13.1–S13.3 |

### 2.3 Suite 06

| ID | Test | Feature |
|---|---|---|
| D-FEA-1..7 | `test_features` tests 1–7 | power-on run; `ExternalStall` freezes all 5 stages (PC frozen 10 cycles); `InstrRetired` 1-cycle pulse and single-step; multiple steps; core-only reset (`core_HRESETn` low while `HRESETn` high, DRAM preserved, restart at 0x8000_0000); register/PC/trace readback over AHB; auto-halt on trap and crash diagnosis |
| D-ADP-1 | `test_adp_protocol` part 1 | UART mode (`dbg_sel = 0`): halt and status, IRAM load and readback, DRAM sub-word accesses, illegal-address bus error, resume |
| D-ADP-2 | part 2 | FT1248 mode (`dbg_sel = 1`): halt, write/readback, `P` polling, resume |
| D-ADP-3 | part 3 | protocol isolation: the inactive interface is ignored |
| D-ADP-4 | part 4 | step FSM: `C 0202` halt, `C 0204` instruction step, `C 020c` cycle step, `C 0102` resume |
| D-ADP-5 | part 5 (5.1–5.7) | dividers: `B`/`D` query, reconfigure, live UART at 40 cycles/bit, restore, reconfigure over FT1248 |
| D-ADP-6 | part 5 (5.8–5.10) | dividers written by the core through the AHB slave (`0x0B00_00E0` UART, `0x0B00_00E4` FT1248): output ports and `B`/`D` queries follow; `B 03001402` restores both (restored 2026-12-09, `changes_s3.md` §9.7) |

## 3. How to run

```bash
make -C rtl_verification/final_tests/08_debugger_verification test_all     # block + SoC, Questa
make -C rtl_verification/final_tests/08_debugger_verification test_icarus
rtl_verification/final_tests/08_debugger_verification/block/run_verilator.sh   # with SVA
rtl_verification/final_tests/08_debugger_verification/soc/run_verilator.sh "" 2  # RAM latency 2
make -C rtl_verification/final_tests/06_debugger_subsystem test_all
```

## 4. Status (2026-12-08)

- Suite 08: block **529 PASS / 0 FAIL / 0 XFAIL**, SoC **85 PASS / 0 FAIL / 0 XFAIL** (`regression_logs/20261207_211356/suite08_debugger_ver.log`). No known-bug tag is left.
- Suite 06: `test_features` 7/7, `test_adp_protocol` PASS (29 checks with 5.8–5.10 restored, Icarus 2026-12-09; Questa re-run pending).

## 5. Gaps found while writing this plan

| # | Gap | Proposed action |
|---|---|---|
| GD-1 | `08_debugger_verification/README.md` still says "Expected today: block 524 / 0 / 3 XFAIL, soc 75 / 0 / 9 XFAIL" and "84 checks". | Update to 529/0/0 and 85/0/0. |
| GD-2 | Suite 06 compiles `assertions/*.sv` (AHB/APB/core invariants, watchdog, X detector) but **no testbench instantiates or binds them**, so they never run. | Bind them in `tb_debugger_features.sv` (as suite 02 does), or drop them from the Makefile. |
| GD-3 | `06_debugger_subsystem/tb/tb_hwstrb_regression.sv` (core store interrupted by a halt; debugger writes while running / halted by pin / halted by `C`) is **not run by any target**. | Add a `test_hwstrb` target and put it in `test_all`, or delete it. |
| GD-4 | The block-level SVA (`sva_dbg.sv`) runs only in the Verilator flow, not in the Questa regression. | Bind it in the Questa block run as well (Questa supports SVA). |
| GD-5 | The debugger has no functional coverage model (command × size × interface × core state). | Optional: a covergroup in the block bench's reference model. |
