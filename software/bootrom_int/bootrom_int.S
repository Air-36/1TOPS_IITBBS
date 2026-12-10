# bootrom_int.S - internal hardwired boot ROM (placed at reset vector, never sent over SPI)
# Flash holds [test image] or [ext boot ROM image][test image]; either way this ROM just runs
# "load_image". The SoC has no boot-mode pin (removed in R12): what Python loads into the Pico
# decides the flow.

.equ DMEM_TOP,       0x80018000     # top of data RAM (0x8001_0000 + 32 KB)

.section .text.rom, "ax"
.globl _rom_start
_rom_start:
    li   sp, DMEM_TOP
    call spi_init
    j    load_image               # never returns: jumps to the image entry

#include "loader.S"