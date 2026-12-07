/* SPDX-License-Identifier: Apache-2.0 */
/*
 * Modified file: changed in 2026 from EEMBC CoreMark barebones/core_portme.c
 * into the Arty A7-35 bare-metal benchmark port described after the EEMBC
 * notice, by the copyright holder named in LICENSE. The modifications are
 * licensed under the Apache License, Version 2.0, like the original.
 */
/*
Copyright 2018 Embedded Microprocessor Benchmark Consortium (EEMBC)

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.

Original Author: Shay Gal-on
*/
/*
 * CoreMark port for the Arty A7-35 bare-metal benchmarks (bench/), based
 * on barebones/core_portme.c. Output goes through the upstream
 * barebones/ee_printf.c (patched to call uart_send_char() below).
 *
 * The score is printed by portable_fini() from the exact cycle count:
 *   CoreMark      = iterations * CPU_HZ / cycles
 *   CoreMark/MHz  = iterations * 1e6 / cycles
 * (core_main.c prints no score with HAS_FLOAT 0). The validity of the run
 * is taken from core_main.c's own verdict: uart_send_char() watches the
 * output lines for "Correct operation validated" and for error lines.
 */
#include "coremark.h"
#include "core_portme.h"
#include "hal.h"

#ifndef BENCH_VARIANT
#define BENCH_VARIANT "unknown"
#endif

#if VALIDATION_RUN
volatile ee_s32 seed1_volatile = 0x3415;
volatile ee_s32 seed2_volatile = 0x3415;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PERFORMANCE_RUN
volatile ee_s32 seed1_volatile = 0x0;
volatile ee_s32 seed2_volatile = 0x0;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PROFILE_RUN
volatile ee_s32 seed1_volatile = 0x8;
volatile ee_s32 seed2_volatile = 0x8;
volatile ee_s32 seed3_volatile = 0x8;
#endif
volatile ee_s32 seed4_volatile = ITERATIONS;
volatile ee_s32 seed5_volatile = 0;

ee_u32 default_num_contexts = 1;

/* ------------------------------------------------------------------ */
/* Timing                                                              */
/* ------------------------------------------------------------------ */
#define EE_TICKS_PER_SEC    TICK_HZ

static uint64_t start_cycles, stop_cycles;

void start_time(void)
{
    start_cycles = hal_cycles();
}

void stop_time(void)
{
    stop_cycles = hal_cycles();
}

CORE_TICKS get_time(void)
{
    return (CORE_TICKS)((stop_cycles - start_cycles) >> TICK_SHIFT);
}

secs_ret time_in_secs(CORE_TICKS ticks)
{
    return (secs_ret)(ticks / EE_TICKS_PER_SEC);
}

/* ------------------------------------------------------------------ */
/* Output and verdict sniffing                                         */
/* ------------------------------------------------------------------ */
static char line[96];
static unsigned line_len;
static int seen_valid, seen_error;

static int starts_with(const char *s, const char *prefix)
{
    while (*prefix)
        if (*s++ != *prefix++)
            return 0;
    return 1;
}

static int contains(const char *s, const char *pat)
{
    for (; *s; s++)
        if (starts_with(s, pat))
            return 1;
    return 0;
}

void uart_send_char(char c)
{
    if (c == '\n') {
        hal_putc('\r');
        line[line_len] = '\0';
        if (starts_with(line, "Correct operation validated"))
            seen_valid = 1;
        if (contains(line, "ERROR") || starts_with(line, "Errors detected")
            || starts_with(line, "Cannot validate"))
            seen_error = 1;
        line_len = 0;
    } else if (line_len < sizeof(line) - 1u) {
        line[line_len++] = c;
    }
    hal_putc(c);
}

/* ------------------------------------------------------------------ */
/* Init / fini                                                         */
/* ------------------------------------------------------------------ */
void portable_init(core_portable *p, int *argc, char *argv[])
{
    (void)argc;
    (void)argv;
    if (sizeof(ee_ptr_int) != sizeof(ee_u8 *))
        ee_printf("ERROR! Please define ee_ptr_int to a type that holds a "
                  "pointer!\n");
    if (sizeof(ee_u32) != 4)
        ee_printf("ERROR! Please define ee_u32 to a 32b unsigned type!\n");
    ee_printf("\nCoreMark on %s, %u Hz, variant %s, %d iterations\n",
              PLATFORM_NAME, (unsigned)CPU_HZ, BENCH_VARIANT, ITERATIONS);
    p->portable_id = 1;
}

void portable_fini(core_portable *p)
{
    uint64_t cyc = stop_cycles - start_cycles;
    uint64_t it = (uint32_t)seed4_volatile;
    int time_ok = cyc >= 10ull * CPU_HZ;
    int valid = seen_valid && !seen_error && cyc != 0;

    p->portable_id = 0;

    hal_puts("Cycles           : ");
    printf("%llu", (unsigned long long)cyc);
    hal_puts("\nTime (s)         : ");
    hal_put_fixed(cyc, CPU_HZ, 3);
    hal_puts("\nIterations/Sec   : ");
    hal_put_fixed(it * CPU_HZ, cyc, 3);
    hal_puts("\nCoreMark/MHz     : ");
    hal_put_fixed(it * 1000000u, cyc, 3);
    hal_puts("\n");
    if (valid) {
        /* Score line in the format of core_main.c (HAS_FLOAT 1) */
        hal_puts("CoreMark 1.0 : ");
        hal_put_fixed(it * CPU_HZ, cyc, 3);
        printf(" / %s %s / %s\n", COMPILER_VERSION, COMPILER_FLAGS,
               MEM_LOCATION);
    }

    printf("BENCH: name=coremark platform=%s variant=%s cycles=%llu "
           "iters=%u hz=%u secs=", PLATFORM_NAME, BENCH_VARIANT,
           (unsigned long long)cyc, (unsigned)it, (unsigned)CPU_HZ);
    hal_put_fixed(cyc, CPU_HZ, 3);
    hal_puts(" result=");
    hal_put_fixed(it * CPU_HZ, cyc, 3);
    hal_puts(" cm_mhz=");
    hal_put_fixed(it * 1000000u, cyc, 3);
    printf(" valid=%d time_ok=%d flags=\"%s\"\n", valid, time_ok,
           COMPILER_FLAGS);
}
