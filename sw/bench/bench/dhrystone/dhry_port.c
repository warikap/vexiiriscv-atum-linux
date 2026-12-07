/*
 * Platform glue for the unmodified Dhrystone 2.1 sources (netlib
 * dhry_1.c, dhry_2.c, dhry.h):
 *   - scanf() answers the "number of runs" prompt with DHRY_RUNS
 *   - times() returns cycles / 8 (dhry_1.c is built with -DHZ=CPU_HZ/8)
 *     and records the exact 64-bit cycle count of its first two calls
 *     (start and end of the measured loop)
 *   - bench_report() (after main) checks the final values of the global
 *     variables and prints the result and the BENCH line.
 */
#include <stdarg.h>
#include <stdint.h>
#include "hal.h"
#include "dhry.h"

#ifndef DHRY_RUNS
#error "DHRY_RUNS not defined"
#endif
#ifndef BENCH_VARIANT
#define BENCH_VARIANT "unknown"
#endif
#ifndef BENCH_FLAGS
#define BENCH_FLAGS "unknown"
#endif

#define DMIPS_REF   1757u       /* Dhrystones/s of the VAX 11/780 */
#define MIN_SECS    10u

extern Rec_Pointer Ptr_Glob, Next_Ptr_Glob;
extern int Int_Glob;
extern Boolean Bool_Glob;
extern char Ch_1_Glob, Ch_2_Glob;
extern int Arr_1_Glob[50];
extern int Arr_2_Glob[50][50];

int times(struct tms *t);
int scanf(const char *fmt, ...);

static uint64_t t_begin, t_end;
static unsigned n_times;

int times(struct tms *t)
{
    uint64_t c = hal_cycles();

    if (n_times == 0)
        t_begin = c;
    else if (n_times == 1)
        t_end = c;
    n_times++;
    t->tms_utime = (clock_t)(c >> TICK_SHIFT);
    t->tms_stime = 0;
    t->tms_cutime = 0;
    t->tms_cstime = 0;
    return (int)t->tms_utime;
}

int scanf(const char *fmt, ...)
{
    va_list ap;

    (void)fmt;
    va_start(ap, fmt);
    *va_arg(ap, int *) = DHRY_RUNS;
    va_end(ap);
    printf("%d (built in)\n", DHRY_RUNS);
    return 1;
}

static int str_eq(const char *a, const char *b)
{
    while (*a && *a == *b) {
        a++;
        b++;
    }
    return *a == *b;
}

static int check(const char *what, int got, int want)
{
    if (got == want)
        return 0;
    printf("Dhrystone: %s = %d, expected %d\n", what, got, want);
    return 1;
}

void bench_report(void)
{
    int err = 0;
    const uint64_t runs = DHRY_RUNS;

    err += check("calls of times()", (int)n_times, 2);
    err += check("Int_Glob", Int_Glob, 5);
    err += check("Bool_Glob", Bool_Glob, 1);
    err += check("Ch_1_Glob", Ch_1_Glob, 'A');
    err += check("Ch_2_Glob", Ch_2_Glob, 'B');
    err += check("Arr_1_Glob[8]", Arr_1_Glob[8], 7);
    err += check("Arr_2_Glob[8][7]", Arr_2_Glob[8][7], DHRY_RUNS + 10);
    err += check("Ptr_Glob->Discr", Ptr_Glob->Discr, 0);
    err += check("Ptr_Glob->Enum_Comp", Ptr_Glob->variant.var_1.Enum_Comp, 2);
    err += check("Ptr_Glob->Int_Comp", Ptr_Glob->variant.var_1.Int_Comp, 17);
    err += check("Ptr_Glob->Str_Comp",
                 str_eq(Ptr_Glob->variant.var_1.Str_Comp,
                        "DHRYSTONE PROGRAM, SOME STRING"), 1);
    err += check("Next_Ptr_Glob->Discr", Next_Ptr_Glob->Discr, 0);
    err += check("Next_Ptr_Glob->Enum_Comp",
                 Next_Ptr_Glob->variant.var_1.Enum_Comp, 1);
    err += check("Next_Ptr_Glob->Int_Comp",
                 Next_Ptr_Glob->variant.var_1.Int_Comp, 18);
    err += check("Next_Ptr_Glob->Str_Comp",
                 str_eq(Next_Ptr_Glob->variant.var_1.Str_Comp,
                        "DHRYSTONE PROGRAM, SOME STRING"), 1);
    err += check("Ptr_Comp (same)",
                 Ptr_Glob->Ptr_Comp == Next_Ptr_Glob->Ptr_Comp, 1);

    uint64_t cyc = t_end - t_begin;
    int time_ok = cyc >= (uint64_t)MIN_SECS * CPU_HZ;
    int valid = err == 0 && cyc != 0;

    printf("\nDhrystone 2.1 on %s, %u Hz, variant %s\n",
           PLATFORM_NAME, (unsigned)CPU_HZ, BENCH_VARIANT);
    printf("Compiler flags   : %s\n", BENCH_FLAGS);
    printf("Runs             : %u\n", (unsigned)runs);
    printf("Cycles           : %llu\n", (unsigned long long)cyc);
    hal_puts("Time (s)         : ");
    hal_put_fixed(cyc, CPU_HZ, 3);
    hal_puts("\nCycles per run   : ");
    hal_put_fixed(cyc, runs, 1);
    hal_puts("\nDhrystones/s     : ");
    hal_put_fixed(runs * CPU_HZ, cyc, 1);
    hal_puts("\nDMIPS            : ");
    hal_put_fixed(runs * CPU_HZ, cyc * DMIPS_REF, 3);
    hal_puts("\nDMIPS/MHz        : ");
    hal_put_fixed(runs * 1000000u, cyc * DMIPS_REF, 3);
    hal_puts("\n");
    if (!time_ok)
        printf("WARNING: measured time below %u s, increase DHRY_RUNS\n",
               MIN_SECS);
    printf("Final values     : %s\n", err ? "WRONG" : "OK");

    printf("BENCH: name=dhrystone platform=%s variant=%s cycles=%llu "
           "iters=%u hz=%u secs=", PLATFORM_NAME, BENCH_VARIANT,
           (unsigned long long)cyc, (unsigned)runs, (unsigned)CPU_HZ);
    hal_put_fixed(cyc, CPU_HZ, 3);
    hal_puts(" result=");
    hal_put_fixed(runs * CPU_HZ, cyc, 1);
    hal_puts(" dmips=");
    hal_put_fixed(runs * CPU_HZ, cyc * DMIPS_REF, 3);
    hal_puts(" dmips_mhz=");
    hal_put_fixed(runs * 1000000u, cyc * DMIPS_REF, 3);
    printf(" valid=%d time_ok=%d flags=\"%s\"\n", valid, time_ok, BENCH_FLAGS);
}
