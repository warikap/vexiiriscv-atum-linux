/*
 * SDRAM test: quick (MEMTEST_SIZE at DDR_BASE, run at boot) and full
 * (everything below the ROM CRC tables, 'm' command).
 */
#ifndef MEMTEST_H
#define MEMTEST_H

#include <stdint.h>

/* Default test size, override with make MEMTEST_SIZE=... */
#ifndef MEMTEST_SIZE
#define MEMTEST_SIZE    (1024u * 1024u)
#endif

/* Returns 0 on PASS, number of failing words otherwise.
 * Prints the result (and the first failing address) on the UART. */
uint32_t memtest_run(uint32_t base, uint32_t size);

/* Test [DDR_BASE, ROM_DDR_TABLES) in two memtest_run() calls; returns the
 * total number of failing words. */
uint32_t memtest_full(void);

#endif /* MEMTEST_H */
