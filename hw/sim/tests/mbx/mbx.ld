/* Mailbox model self-test: everything in the 32 KB ROM at 0x0 (as
 * tests/soc.ld), with .bss bounds for start.S. */
OUTPUT_ARCH("riscv")
ENTRY(_start)
MEMORY { ROM (rwx) : ORIGIN = 0x00000000, LENGTH = 32K }
SECTIONS
{
    .text : { *(.text.start) *(.text*) *(.rodata*) *(.srodata*) } > ROM
    .data : ALIGN(4) { *(.data*) *(.sdata*) } > ROM
    .bss  : ALIGN(4) { _bss_start = .; *(.bss*) *(.sbss*) *(COMMON) . = ALIGN(4); _bss_end = .; } > ROM
    /DISCARD/ : { *(.riscv.attributes) *(.comment) }
    _stack_top = ORIGIN(ROM) + LENGTH(ROM);
}
