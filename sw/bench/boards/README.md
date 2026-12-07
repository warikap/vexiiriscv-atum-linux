# Boards and platforms

A platform is a board plus a core: `boards/<board>/<core>/` with two files
used by `bench/Makefile` (`make -C bench PLATFORM=<board>/<core>`):

`platform.h` (included by `bench/common/hal.h`):

```c
#define PLATFORM_NAME       "name"        /* printed as platform= in BENCH lines */
#define HAL_UART_16550      0x........u   /* 16550 registers, 4 bytes apart, or */
#define HAL_UART_LITE       0x........u   /* Xilinx AXI UART-Lite base          */
#define HAL_CYCLE_CSR_LO    "mcycle"      /* CSR name or number (string)        */
#define HAL_CYCLE_CSR_HI    "mcycleh"
```

`platform.mk`:

```make
PLATFORM_NAME  := name         # build directory bench/build/<name>/
CPU_HZ         := 100000000    # exact CPU clock in Hz, a multiple of 8
DHRY_RUNS      ?= 4000000      # >= 10 s at the expected speed
CM_ITERATIONS  ?= 4000
LOAD_FLAGS     :=              # extra tools/uart_load.py options, e.g. --single
```

Requirements of the SoC: RV32IM + Zicsr, a 64-bit cycle counter readable
as two 32-bit CSRs, cached RAM at 0x80000000 (at least 256 KiB: image, 64 KiB heap, 64 KiB
stack; the linker
script is `bench/common/bench.ld`), a polled UART, and a loader that starts
the image at 0x80000000 in M-mode. Another UART needs a few lines in
`bench/common/hal.c` (`hal_putc`, `hal_flush`) under a new `HAL_UART_*`
macro.

Add the platform to the board README (`boards/<board>/README.md`: FPGA,
memory, clocks), the core to `cores/<core>/` (configuration and source
SHA), and the results to `data/` and `RESULTS.md`; see
[METHODOLOGY.md](https://github.com/warikap/riscv-softcore-bench/blob/main/METHODOLOGY.md), section "Adding a board or a
core".
