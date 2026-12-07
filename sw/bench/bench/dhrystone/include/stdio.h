/*
 * Replacement <stdio.h> for the unmodified Dhrystone 2.1 sources (netlib):
 * dhry.h includes it "for strcpy, strcmp". Declares only what dhry_1.c and
 * dhry_2.c use; the implementations are in common/hal.c, common/libc.c
 * and dhrystone/dhry_port.c.
 */
#ifndef BENCH_DHRY_STDIO_H
#define BENCH_DHRY_STDIO_H

#include <stddef.h>

int   printf(const char *fmt, ...);
int   scanf(const char *fmt, ...);
int   puts(const char *s);
int   putchar(int c);
char *strcpy(char *dst, const char *src);
int   strcmp(const char *a, const char *b);
void *memcpy(void *dst, const void *src, size_t n);

#endif
