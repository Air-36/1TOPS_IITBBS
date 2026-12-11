# ==============================================================================
# Makefile: 1TOPS SoC Peripheral Test Suite (RV32)
# ==============================================================================

RV_GCC  := $(firstword $(shell command -v riscv64-unknown-elf-gcc riscv32-unknown-elf-gcc riscv-none-elf-gcc 2>/dev/null))
CC      := $(if $(RV_GCC),$(RV_GCC),riscv32-unknown-elf-gcc)
OBJCOPY := $(patsubst %gcc,%objcopy,$(CC))
OBJDUMP := $(patsubst %gcc,%objdump,$(CC))
PYTHON  := python3

CFLAGS  := -march=rv32i_zicsr -mabi=ilp32 -static -mcmodel=medany -nostdlib -nostartfiles -g -T link.ld -I .

SRCS    := $(wildcard src/*.S)
TESTS   := $(notdir $(basename $(SRCS)))
ELFS    := $(addprefix build/,$(addsuffix .elf,$(TESTS)))
BINS    := $(addprefix build/,$(addsuffix .bin,$(TESTS)))
DUMPS   := $(addprefix build/,$(addsuffix .objdump,$(TESTS)))

.PHONY: all clean $(TESTS)

all: $(ELFS) $(BINS) $(DUMPS)

build:
	mkdir -p build

build/%.elf: src/%.S link.ld 1tops_soc_env.h 1tops_soc_test_lib.h | build
	$(CC) $(CFLAGS) -o $@ $<

build/%.bin: build/%.elf
	$(OBJCOPY) -O binary $< $@

build/%.objdump: build/%.elf
	$(OBJDUMP) -d -S $< > $@

# Target to prepare a specific test for memory preload into tb.sv
prep_%: build/%.bin
	$(PYTHON) elf2mem.py $< test_instr.mem test_data.mem

clean:
	rm -rf build test_instr.mem test_data.mem

# Simulator / coverage switch: SIM=questa|vcs, COV=0|1 (scripts/sim.mk). Kept last:
# including it changes $(lastword $(MAKEFILE_LIST)), which the lines above use.
include $(dir $(lastword $(MAKEFILE_LIST)))../../../../scripts/sim.mk
