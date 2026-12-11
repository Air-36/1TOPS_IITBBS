RISCV_BIN = /opt/riscv/bin
ifneq ($(wildcard $(RISCV_BIN)/riscv64-unknown-elf-gcc),)
  RISCV_PREFIX ?= $(RISCV_BIN)/riscv64-unknown-elf-
else
  RISCV_PREFIX ?= riscv64-unknown-elf-
endif

CC = $(RISCV_PREFIX)gcc
OBJCOPY = $(RISCV_PREFIX)objcopy

# Boot ROMs (internal: 0x1000, external: 0x80007C00). loader.S is #included, so -Icommon.
CROSS ?= $(RISCV_PREFIX)
ARCH  ?= -march=rv32i -mabi=ilp32
CFLAGS2 = $(ARCH) -nostdlib -nostartfiles -Icommon
# Print the boot ROM size (informational: the linker scripts already enforce 4 KB / 1 KB).
# Falls back to Python (pyelftools) when the toolchain has no `size` binary.
SHOW_SIZE = @if command -v $(CROSS)size >/dev/null 2>&1; then $(CROSS)size $@; \
  else python3 -c "import sys; from elftools.elf.elffile import ELFFile; e = ELFFile(open(sys.argv[1], 'rb')); \
  print(sys.argv[1] + ':', sum(g['p_filesz'] for g in e.iter_segments() if g['p_type'] == 'PT_LOAD'), 'bytes loaded')" $@ 2>/dev/null || echo "$@: size not shown (no size tool or pyelftools)"; fi
# The internal ROM is RTL: a generated case table in source/uncore/rom_ahb.sv (see `make rom`)
ROM_RTL = ../source/uncore/rom_ahb.sv
ROM_MEM = ../source/uncore/bootrom.mem

CFLAGS = -march=rv32i -mabi=ilp32 -mcmodel=medany -nostartfiles -nostdlib -T link.ld -O2

all: factorial.bin trap_test.bin spi_test.bin step_test.bin build/bootrom_int.elf build/bootrom_ext.elf

factorial.elf: factorial.S
	$(CC) -march=rv32i -mabi=ilp32 -nostartfiles -nostdlib -T link.ld $< -o $@

factorial.bin: factorial.elf
	$(OBJCOPY) -O binary --only-section=.text $< $@
	mkdir -p ../fpga
	cp -f $@ ../fpga/factorial.bin

step_test.elf: step_test.S
	$(CC) -march=rv32i -mabi=ilp32 -nostartfiles -nostdlib -T link.ld $< -o $@

step_test.bin: step_test.elf
	$(OBJCOPY) -O binary --only-section=.text $< $@
	mkdir -p ../fpga
	cp -f $@ ../fpga/step_test.bin

trap_test.elf: trap_test.S
	$(CC) -march=rv32i_zicsr -mabi=ilp32 -nostartfiles -nostdlib -T link.ld $< -o $@

trap_test.bin: trap_test.elf
	$(OBJCOPY) -O binary --only-section=.text $< $@
	mkdir -p ../fpga
	cp -f $@ ../fpga/trap_test.bin

spi_test.elf: spi_test.S
	$(CC) -march=rv32i -mabi=ilp32 -nostartfiles -nostdlib -T link.ld $< -o $@

spi_test.bin: spi_test.elf
	$(OBJCOPY) -O binary --only-section=.text $< $@
	mkdir -p ../fpga
	cp -f $@ ../fpga/spi_test.bin

build:
	mkdir -p build

build/bootrom_int.elf: bootrom_int/bootrom_int.S bootrom_int/bootrom_int.ld common/loader.S | build
	$(CROSS)gcc $(CFLAGS2) -T bootrom_int/bootrom_int.ld $< -o $@
	$(SHOW_SIZE)

# Write the internal boot ROM into the RTL: rewrites the generated case table in rom_ahb.sv
# and bootrom.mem. Explicit target (not part of `all`) because it edits RTL source.
rom: build/bootrom_int.elf
	python3 gen_bootrom.py --elf $< --rom $(ROM_RTL) --mem $(ROM_MEM) --objdump $(CROSS)objdump

build/bootrom_ext.elf: bootrom_ext/bootrom_ext.S bootrom_ext/bootrom_ext.ld common/loader.S | build
	$(CROSS)gcc $(CFLAGS2) -T bootrom_ext/bootrom_ext.ld $< -o $@
	$(SHOW_SIZE)

# usage: make image MODE=0|1 TEST=path/to/test.elf   ->  build/flash.bin (SPI boot stream)
ifneq ($(filter image,$(MAKECMDGOALS)),)
  ifeq ($(and $(MODE),$(TEST)),)
    $(error usage: make image MODE=0|1 TEST=path/to/test.elf)
  endif
endif
image: build/bootrom_ext.elf $(TEST)
	python3 make_image.py --mode $(MODE) --test $(TEST) --ext build/bootrom_ext.elf -o build/flash.bin --dump

# Prebuilt boot streams for the host PC that loads the Pi 4 SPI slave (committed, so a host PC
# needs neither the RISC-V toolchain nor pyelftools): rpi4_spi_slave/host/images/<prog>_mode0.bin
# ([program]) and <prog>_mode1.bin ([external boot ROM][program]). Run on the server, then commit.
HOST_IMG   = rpi4_spi_slave/host/images
HOST_PROGS = factorial step_test trap_test spi_test
host_images: $(addsuffix .elf,$(HOST_PROGS)) build/bootrom_ext.elf
	@mkdir -p $(HOST_IMG)
	@for t in $(HOST_PROGS); do \
	  python3 make_image.py --mode 0 --test $$t.elf -o $(HOST_IMG)/$${t}_mode0.bin || exit 1; \
	  python3 make_image.py --mode 1 --test $$t.elf --ext build/bootrom_ext.elf -o $(HOST_IMG)/$${t}_mode1.bin || exit 1; \
	done
	@cd $(HOST_IMG) && sha256sum *.bin > SHA256SUMS && ls -l *.bin

.PHONY: all clean image rom host_images

clean:
	rm -f test.elf test.bin test_instr.mem test_data.mem factorial.elf factorial.bin step_test.elf step_test.bin trap_test.elf trap_test.bin profile_accel.elf profile_accel.bin spi_test.elf spi_test.bin ../fpga/factorial.bin ../fpga/step_test.bin ../fpga/trap_test.bin ../fpga/profile_accel.bin ../fpga/spi_test.bin
	rm -rf build
