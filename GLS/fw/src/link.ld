ENTRY(_start)
MEMORY { IRAM (rwx) : ORIGIN = 0x80000000, LENGTH = 30K }
SECTIONS {
  .text : { *(.text.start) *(.text*) *(.rodata*) *(.srodata*) } > IRAM
  .data : { *(.data*) *(.sdata*) } > IRAM
  .bss  : { _bss_start = .; *(.bss*) *(.sbss*) *(COMMON) . = ALIGN(4); _bss_end = .; } > IRAM
}
