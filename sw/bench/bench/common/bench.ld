/*
 * Benchmarks in DDR at 0x80000000, loaded by the boot ROM
 * (tools/uart_load.py). One PT_LOAD segment: the image is a single UART
 * frame (needed by the biRISC-V ROM, which has no segment support). .bss,
 * heap and stack are NOLOAD (not sent; start.S clears .bss).
 */
OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
    DDR (rwx) : ORIGIN = 0x80000000, LENGTH = 255M
}

PHDRS
{
    image PT_LOAD;
}

SECTIONS
{
    .text : {
        KEEP(*(.text.start))
        *(.text .text.*)
    } > DDR :image

    .rodata : ALIGN(8) {
        *(.rodata .rodata.*)
        *(.srodata .srodata.*)
    } > DDR :image

    .data : ALIGN(8) {
        *(.data .data.*)
        *(.sdata .sdata.*)
    } > DDR :image

    .bss (NOLOAD) : ALIGN(8) {
        _bss_start = .;
        *(.sbss .sbss.*)
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(8);
        _bss_end = .;
    } > DDR :image

    __global_pointer$ = ADDR(.data) + 0x800;

    .heap (NOLOAD) : ALIGN(16) {
        _heap_start = .;
        . += 64K;
        _heap_end = .;
    } > DDR :image

    .stack (NOLOAD) : ALIGN(16) {
        . += 64K;
        _stack_top = .;
    } > DDR :image

    /DISCARD/ : {
        *(.comment)
        *(.note .note.*)
        *(.eh_frame .eh_frame_hdr)
    }
}
