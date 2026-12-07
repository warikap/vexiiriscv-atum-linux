/* E1.2-V test program: everything in the 4 KiB on-chip "ROM" at 0 */
OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY { ROM (rx) : ORIGIN = 0x00000000, LENGTH = 4K }
SECTIONS
{
    .text : { *(.text.start) *(.text*) *(.rodata*) } > ROM
    /DISCARD/ : { *(.data*) *(.bss*) *(.riscv.attributes) *(.comment) }
}
