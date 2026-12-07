/*
 * Replacement <sys/times.h> for Dhrystone: struct tms only. dhry_1.c
 * declares 'extern int times ();' itself, implemented in dhry_port.c
 * with tms_utime = cycles / 8 (HZ = CPU_HZ / 8).
 */
#ifndef BENCH_DHRY_SYS_TIMES_H
#define BENCH_DHRY_SYS_TIMES_H

#include <sys/types.h>

struct tms {
    clock_t tms_utime;
    clock_t tms_stime;
    clock_t tms_cutime;
    clock_t tms_cstime;
};

#endif
