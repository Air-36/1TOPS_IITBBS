# GLS of the 1TOPS SoC with Synopsys VCS

Gate-level simulation of the synthesized netlist (top module `riscv_soc_chip`).
Every testbench talks to the chip **only through its pins**: debugger UART / FT1248,
SPI, GPIO, scan pins and JTAG. No internal signal names are used, so the same
testbenches work on any netlist of this chip.

Every run ends with one line: `[GLS RESULT] PASSED` or `[GLS RESULT] FAILED`.

> TSMC 28 nm data is under NDA. Share only file names, `[GLS ...]` lines, error lines
> and violation counts. Never share netlist, SDF, TSMC model contents or timing numbers.

---

## 1. What is in this folder

| File | What it is |
|---|---|
| `Makefile` | builds and runs every test, zero-delay and with SDF |
| `tb_gls_soc.sv` | 4 tests in one file: `mem`, `dbg`, `accel`, `periph` |
| `tb_gls.sv` | SPI boot from the boot ROM (`boot`) |
| `tb_gls_dft.sv` | 4 scan chains and JTAG bypass (`dft`) |
| `tb_gls_soak.sv` | **new:** whole SoC running everything at once for a long time (`soak`) |
| `tb_gls_jtag.sv` | **new:** full JTAG / boundary-scan test (`jtag`) |
| `tb_gls_dbg.sv` | short debugger test, covered by `make dbg`; kept for reference |
| `helpers/` | SPI flash and FT1248 host models used by the testbenches |
| `fw/` | CPU programs loaded at run time (`soak.bin`, `accel.bin`, `progD.bin`, ...) |
| `fw/src/` | source of `soak.bin` (`soak.c`, `crt0.S`, `link.ld`) |
| `model/` | accelerator model: params, clauses, weights, images, labels |
| `TS3N28HPCPA1024X32M16FBS.rom.v` | boot ROM contents file read by the ROM model; must stay in this folder |

---

## 2. Setup (once per terminal)

Load the tools:
```
module load synopsys/common
module load synopsys/vcs/W-2024.09-SP2-8
module load synopsys/verdi/W-2024.09-SP2-8
```

Go into the folder (the quotes are needed because of the brackets in the name):
```
cd ~/Desktop/"GLS_VCS_WITH_TB_SOC"
```

The paths at the top of `Makefile` are already set for **Worst_case_2**:
`NETLIST`, `SDF`, `STD_V` (standard cells, the model without `_pwr`), `IO_V` (pads),
`SRAM_V` and `ROM_V` (the `ssg0p81v125c` models for the slow corner).

Check that every file is found. Every line must say `OK`:
```
make check
```

---

## 3. Zero-delay runs (no timing) - do these first

Zero-delay checks the logic of the netlist. Run one test at a time:

| Command | Test | Rough time |
|---|---|---|
| `make mem` | IRAM, DRAM, boot ROM, SYSCTRL, unmapped addresses (36 checks) | short |
| `make dbg` | debugger: halt, reset, step, resume, register reads, program run (22 checks) | short |
| `make boot` | SPI boot from the boot ROM; checks `0x600DB007` at `0x80014000` | short |
| `make periph` | CPU programs for GPIO, UART, CLINT timer | medium |
| `make accel` | accelerator with 8 of 140 clauses, 1 image | medium |
| `make dft ARGS="+FULL_SCAN=1"` | all 4 scan chains, measured lengths, JTAG bypass | long |
| `make jtag` | JTAG / boundary scan (section 5) | medium |
| `make soak ARGS="+CLAUSES=8 +ITER=3"` | quick soak run (section 6) | medium |
| `make soak` | full soak: 140 clauses, 10 rounds, 3 images | long |

Full 140-clause accelerator run:
```
make accel RUN_accel="+TEST=accel +FW=fw +MODEL=model +IMAGES=1"
```

Show only the result lines (the full output is still saved in the log):
```
make mem 2>&1 | grep "GLS RESULT\|GLS FAIL"
```

All the short tests one after another:
```
for t in mem dbg boot periph accel jtag; do make $t 2>&1 | grep "GLS RESULT\|GLS FAIL"; done
```

---

## 4. SDF runs (with timing) - do these second

Add `_sdf` to any test name. This compiles the netlist with the SDF delays
(`+maxdelays`). The first SDF compile is slow because VCS annotates the whole netlist.
Later SDF tests that use the same testbench reuse the build, unless you run `make clean`.

**a) Timing checks ON** (finds setup and hold violations):
```
make mem_sdf
```
```
cp mem_sdf.log mem_sdf_checks.log
```
(The `cp` keeps this log, because step b writes `mem_sdf.log` again.)

**b) Delays ON, timing checks OFF** (does the logic work with real delays?):
```
for t in mem dbg boot periph accel; do make ${t}_sdf ARGS="+notimingcheck" 2>&1 | grep "GLS RESULT\|GLS FAIL"; done
```

**c) Scan, JTAG and soak with SDF:**
```
make dft_sdf ARGS="+FULL_SCAN=1" 2>&1 | grep "GLS"
```
```
make jtag_sdf 2>&1 | grep "GLS"
```
```
make soak_sdf ARGS="+notimingcheck +CLAUSES=8 +ITER=3" 2>&1 | grep "GLS"
```

**Did the SDF load?**
```
grep -i "sdf" build/tb_gls_soc_sdf_compile.log | tail -5
```

**Counting violations** (in the log from step a):
```
grep -c "Timing violation" mem_sdf_checks.log
```
```
grep "Timing violation" mem_sdf_checks.log | grep -o "ram_[id]\|rom" | sort | uniq -c
```
```
grep -A1 "Timing violation" mem_sdf_checks.log | grep -o '\$[a-z]*' | sort | uniq -c
```
```
grep -A1 "Timing violation" mem_sdf_checks.log | grep -o "edge [A-Z]*" | sort | uniq -c
```
```
grep "Timing violation" mem_sdf_checks.log | grep -vc "ram_[id]"
```
The commands give: the total, which SRAM, which check (hold / setup / ...), which SRAM pin,
and the number of violations that are not on the SRAMs.

Known issue on the pre-layout netlists: hold violations on the SRAM write enable (WEB) and
address (A) pins, so `mem_sdf` with checks on fails. Hold is not fixed before CTS; it has to be
checked in PrimeTime and fixed in layout. With `+notimingcheck` the tests pass.

---

## 5. `make jtag`: what the JTAG test does

Nothing about the TAP is hard-coded; the test finds it all:

1. Resets the TAP with `trst_n`, and again with 5 x TMS=1. It reads the default register
   (IDCODE, or BYPASS when there is no IDCODE) and checks for no X on `tdo`.
2. Finds the instruction length and checks that Capture-IR gives `01` in its lowest 2 bits.
3. BYPASS: 1-bit register, captures 0, data comes out one TCK late.
4. Tries **every opcode** and prints the length of its data register
   (1 = bypass, 32 = IDCODE, the long one = boundary register).
   It tells EXTEST (drives the pins) from SAMPLE/PRELOAD (does not).
5. SAMPLE: the boundary register captures with no X; every input pin
   (and every GPIO and `ft1248_miosio` used as input) moves exactly one cell.
6. EXTEST: walks a 1 through an all-0 register and a 0 through an all-1 register.
   Every output pin must go to 0 and 1, and every bidirectional pin also to Z.
   Then a full pattern and its inverse go out on all pins at once and are read back
   on the pins and through the GPIO input cells.
7. Resets the TAP, releases the chip reset, and checks that the debugger prompt `]`
   comes out on `uart_tx`, so the chip is back in normal mode.

The core clock is stopped while JTAG runs (the chip is held in reset), so the run is quick.
The log prints the cell number of every pin. Compare it with the BSDL file written by Genus:
```
grep -i "INSTRUCTION_LENGTH\|INSTRUCTION_OPCODE\|BOUNDARY_LENGTH" ~/Desktop/finalised_netlists/Worst_case_2/netlist/soc_synth.bsdl
```
Opcodes from the BSDL can be given so the test checks them:
`make jtag ARGS="+IR_LEN=4 +OP_EXTEST=0000 +OP_SAMPLE=0001"` (use your BSDL values).

| Plusarg | Meaning |
|---|---|
| `+IR_LEN=<n>` | instruction length (default: found by the test) |
| `+OP_EXTEST=<bin>` | EXTEST opcode (default: found) |
| `+OP_SAMPLE=<bin>` | SAMPLE/PRELOAD opcode (default: found) |
| `+MAX_DR=<n>` | longest data register looked for (default 1024) |

---

## 6. `make soak`: what the soak test does

The CPU runs `fw/soak.bin` (source in `fw/src/soak.c`) for `+ITER` rounds. Each round does
all of this together:

- an accelerator inference, finished by a PLIC interrupt (source 4), with the class checked
  against the label
- CLINT timer interrupts every 3000 clocks
- CPU work on SRAM: LFSR fill and check of 1 KB, byte and halfword accesses,
  an 8x8 matrix multiply, recursion (fib)
- 2 UART loopback bytes through the pads (UARTSout -> UARTSin)
- 2 GPIO loopback checks through the pads

While the CPU runs, the testbench uses the **debugger on the same bus**: it reads the
progress counter, halts the CPU in the middle of the run, checks that it stays halted,
and resumes it.

At the end it checks: no error code from the program, all rounds done, timer interrupts
kept firing, one accelerator interrupt per inference, every UART and GPIO transfer passed,
accelerator status OK, CPU checksum equal to the RTL value (`ECE3D971`), and no X bytes.

| Plusarg | Meaning |
|---|---|
| `+ITER=<n>` | rounds (Makefile default 10) |
| `+IMAGES=<n>` | images used in turn, 1 to 3 (default 3) |
| `+CLAUSES=8` | quick run with 8 of 140 clauses (default: all 140) |
| `+CHECKSUM=<hex>` | expected CPU checksum (default ECE3D971) |

If the program finds an error, the log prints `first_error`:
`0x1xx` unexpected interrupt, `0x2xx` unexpected trap, `0x3xx` memory,
`0x4xx` UART, `0x500` GPIO, `0x6xx` accelerator, `0x700` checksum,
`0x80x` too few timer / accelerator interrupts.

To rebuild `soak.bin` after changing the C code (needs a RISC-V GCC):
```
cd fw/src
riscv64-unknown-elf-gcc -march=rv32i_zicsr -mabi=ilp32 -O2 -nostdlib -nostartfiles -ffreestanding -T link.ld crt0.S soak.c -lgcc -o soak.elf
riscv64-unknown-elf-objcopy -O binary soak.elf ../soak.bin
```

---

## 7. Other corners (typical, Worst_case_1, ...)

Use a separate copy of this folder for each netlist, so the logs never mix:
```
cp -r ~/Desktop/"GLS_VCS_WITH_TB_SOC" ~/Desktop/GLS_VCS_TYP
```
```
cd ~/Desktop/GLS_VCS_TYP && rm -rf build csrc simv* ucli.key *.log
```
Point the Makefile at the other netlist (example: typical corner):
```
sed -i 's/Worst_case_2/Normal_case_2/g' Makefile
```
For a different corner also change the SRAM and ROM models
(typical: `_tt0p9v25c.v` instead of `_ssg0p81v125c.v`):
```
sed -i 's/_ssg0p81v125c\.v/_tt0p9v25c.v/g' Makefile
```
Then `make check` and the runs above.

---

## 8. Logs

| File | Written by |
|---|---|
| `<test>_zero.log` | zero-delay run, e.g. `mem_zero.log` |
| `<test>_sdf.log` | SDF run, e.g. `mem_sdf.log` |
| `build/<tb>_zero_compile.log`, `build/<tb>_sdf_compile.log` | VCS compile |

Running the same test again **overwrites** its log. Copy logs to a results folder
with a suffix for the corner (`cp -n` never overwrites a file that is already there):
```
mkdir -p ~/Desktop/GLS_RESULTS_WORST_2
```
```
for f in *.log build/*_compile.log; do cp -n "$f" ~/Desktop/GLS_RESULTS_WORST_2/"$(basename "${f%.log}")_w2.log"; done
```

`make clean` deletes the builds and all logs in this folder.
