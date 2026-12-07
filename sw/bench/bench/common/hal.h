/*
 * Minimal bare-metal HAL for the benchmarks. The board/core specific part
 * comes from boards/<board>/<core>/platform.h (found through the include
 * path set by the Makefile), which defines:
 *
 *   PLATFORM_NAME      short name printed in the BENCH line, e.g. "vexii"
 *   HAL_UART_16550     base of a 16550 register file, registers 4 bytes
 *                      apart (divisor already set by the boot ROM), or
 *   HAL_UART_LITE      base of a Xilinx AXI UART-Lite (fixed baud rate)
 *   HAL_CYCLE_CSR_LO   CSR name/number of the low half of the cycle counter
 *   HAL_CYCLE_CSR_HI   CSR name/number of the high half
 *
 * CPU_HZ (the CPU clock) is passed by the Makefile from platform.mk.
 * Every platform: program in cached memory, loaded by a boot ROM and
 * entered in M-mode with interrupts disabled.
 */
#ifndef BENCH_HAL_H
#define BENCH_HAL_H

#include <stdint.h>
#include "platform.h"

#ifndef PLATFORM_NAME
#  error "platform.h must define PLATFORM_NAME"
#endif
#ifndef CPU_HZ
#  error "CPU_HZ must be defined (platform.mk)"
#endif

/* Coarse tick for the benchmark-internal time bases (Dhrystone times(),
 * CoreMark CORE_TICKS): cycles / 8. 8 divides both clock rates exactly
 * (10156250 and 5078125 ticks/s) and a signed 32-bit tick difference
 * covers more than 200 s. The BENCH result lines use full cycles. */
#define TICK_SHIFT      3u
#define TICK_HZ         (CPU_HZ >> TICK_SHIFT)
_Static_assert((CPU_HZ & ((1u << TICK_SHIFT) - 1u)) == 0u,
               "CPU_HZ must be a multiple of the tick divider");

/* 64-bit cycle counter */
uint64_t hal_cycles(void);

void hal_putc(char c);              /* raw byte */
void hal_puts(const char *s);       /* '\n' -> "\r\n" */
void hal_flush(void);               /* wait until the TX side is idle */
int  puts(const char *s);           /* s + newline, '\n' -> "\r\n" */
int  putchar(int c);                /* '\n' -> "\r\n" */

/* Formatted output ('\n' -> "\r\n"): %d %i %u %x %X %c %s %p %%, l/ll
 * length modifiers, flags '-' '0', width, precision, %f (double) */
int printf(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

/* Print a fixed-point value num/den with 'decimals' digits (rounded) */
void hal_put_fixed(uint64_t num, uint64_t den, unsigned decimals);

/* Called by start.S after main() returns; a benchmark overrides it to
 * print its BENCH line (weak default does nothing) */
void bench_report(void);

/* Stop: flush the UART and wait in a 'wfi' loop forever */
void hal_halt(void) __attribute__((noreturn));

#endif /* BENCH_HAL_H */
