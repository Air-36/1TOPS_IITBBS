# ==============================================================================
# Makefile: Firmware compilation for 1TOPS RISC-V SoC Verification
# ==============================================================================

# Toolchain: the first RISC-V gcc this user can execute ($RISCV_BIN, the team install
# paths, then PATH). Override with make TOOLCHAIN_BIN=<dir> RV_PREFIX=riscv64-unknown-elf-
ifneq ($(strip $(TOOLCHAIN_BIN)),)
  RV_PREFIX ?= riscv-none-elf-
  RV_GCC    := $(TOOLCHAIN_BIN)/$(RV_PREFIX)gcc
else
  RV_GCC_CANDIDATES := \
    $(foreach p,riscv64-unknown-elf- riscv32-unknown-elf- riscv-none-elf-,$(if $(RISCV_BIN),$(RISCV_BIN)/$(p)gcc)) \
    /home/23EC01043/tools/xpack-riscv-none-elf-gcc-15.2.0-1/bin/riscv-none-elf-gcc \
    /home/23EC01009/cvw/1tops_soc/1tops_iitbbs/riscv_gcc/bin/riscv64-unknown-elf-gcc \
    /cad/mentor/xpack-riscv-none-elf-gcc/bin/riscv-none-elf-gcc \
    /opt/riscv/bin/riscv64-unknown-elf-gcc \
    $(shell command -v riscv64-unknown-elf-gcc riscv32-unknown-elf-gcc riscv-none-elf-gcc 2>/dev/null)
  RV_GCC := $(firstword $(foreach c,$(RV_GCC_CANDIDATES),$(shell test -x $(c) && echo $(c))))
  ifeq ($(RV_GCC),)
    ifneq ($(MAKECMDGOALS),clean)
      $(error no executable RISC-V gcc found; set TOOLCHAIN_BIN=<dir> (and RV_PREFIX) or RISCV_BIN=<dir>)
    endif
  endif
endif
CC            := $(RV_GCC)
OBJCOPY       := $(patsubst %gcc,%objcopy,$(RV_GCC))
OBJDUMP       := $(patsubst %gcc,%objdump,$(RV_GCC))
PYTHON        := python3

BSP_DIR       := ../bsp
LDSCRIPT      := $(BSP_DIR)/link.ld
CRT0          := $(BSP_DIR)/crt0.s
ELF2MEMS      := $(BSP_DIR)/elf2mems.py

CFLAGS        := -march=rv32i_zicsr -mabi=ilp32 -O1 -nostdlib -nostartfiles \
                 -T $(LDSCRIPT) -I$(BSP_DIR) -I../../../../rconvcotm/C-code -Wall

SRCS          := $(wildcard *.c)
TESTS         := $(basename $(SRCS))
ELFS          := $(addsuffix .elf, $(TESTS))
DIS           := $(addsuffix .dis, $(TESTS))
MEMS          := $(addsuffix _instr.mem, $(TESTS))

.PHONY: all clean

# .dis listings only when objdump exists (they are not needed to run the tests)
all: $(ELFS) $(MEMS) $(if $(wildcard $(OBJDUMP)),$(DIS))

%.elf: %.c $(CRT0) $(LDSCRIPT) $(BSP_DIR)/soc_regs.h
	$(CC) $(CFLAGS) $(CRT0) $< -o $@

%.dis: %.elf
	$(OBJDUMP) -d -S $< > $@

%_instr.mem %_data.mem: %.elf $(ELF2MEMS)
	$(PYTHON) $(ELF2MEMS) $< $*_instr.mem $*_data.mem

clean:
	rm -f *.elf *.dis *.mem

