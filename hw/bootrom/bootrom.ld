/*
 * Atum A3 Nano VexiiRiscv boot ROM linker script.
 * Single 32 KiB on-chip memory region at 0x00000000 (intel_onchip_memory,
 * Avalon-MM on pBus, configured as a WRITABLE RAM initialised from
 * bootrom.hex, uncached): code + read-only data + bss + stack (last 4 KiB).
 * Only the CRC-32 tables live in the SDRAM (last 4 KiB, ROM_DDR_TABLES in
 * platform.h); the rest of the SDRAM is free for the loaded image
 * (OpenSBI fw_payload at 0x80000000).
 *
 * Initialised writable data (.data/.sdata) is not allowed: the memory is
 * initialised only by the FPGA configuration, so after a warm reset (SoC
 * reset without FPGA reconfiguration) modified .data would not be
 * restored. For the same reason the code never writes below _bss_start.
 */
OUTPUT_ARCH("riscv")
ENTRY(_start)

STACK_SIZE = DEFINED(STACK_SIZE) ? STACK_SIZE : 4K;

MEMORY
{
    ROM (rwx) : ORIGIN = 0x00000000, LENGTH = 32K
}

SECTIONS
{
    .text : {
        KEEP(*(.text.start))
        *(.text .text.*)
    } > ROM

    .rodata : ALIGN(4) {
        *(.rodata .rodata.*)
        *(.srodata .srodata.*)
    } > ROM

    .data : ALIGN(4) {
        _data_start = .;
        *(.data .data.*)
        *(.sdata .sdata.*)
        _data_end = .;
    } > ROM

    .bss (NOLOAD) : ALIGN(4) {
        _bss_start = .;
        *(.sbss .sbss.*)
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(4);
        _bss_end = .;
    } > ROM

    __global_pointer$ = _bss_start + 0x800;

    _end = .;

    /* Stack grows down from the top of the on-chip memory */
    _stack_top    = ORIGIN(ROM) + LENGTH(ROM);
    _stack_bottom = _stack_top - STACK_SIZE;

    /DISCARD/ : {
        *(.comment)
        *(.note .note.*)
        *(.eh_frame .eh_frame_hdr)
    }
}

ASSERT(SIZEOF(.data) == 0, "boot ROM must not use initialised writable data (.data/.sdata)")
ASSERT(_end <= _stack_bottom, "boot ROM image + bss + stack do not fit in the 32 KiB on-chip memory")
