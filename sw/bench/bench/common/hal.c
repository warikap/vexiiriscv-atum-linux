/*
 * Bare-metal HAL for the benchmarks: polled UART output, cycle counter,
 * a small printf, trap reporting and the final halt. Not timed: nothing
 * here runs inside the measured loops.
 */
#include <stdarg.h>
#include <stddef.h>
#include "hal.h"

/* ------------------------------------------------------------------ */
/* UART                                                                */
/* ------------------------------------------------------------------ */
#if defined(HAL_UART_16550)
/* 16550 register file (e.g. Xilinx AXI UART16550, PG143), 4 bytes apart */
#define UART_REGS       HAL_UART_16550
#define UART_REG(i)     (*(volatile uint32_t *)(UART_REGS + ((i) << 2)))
#define UART_THR        0
#define UART_LSR        5
#define LSR_THRE        (1u << 5)       /* TX FIFO empty */
#define LSR_TEMT        (1u << 6)       /* TX FIFO and shifter empty */

void hal_putc(char c)
{
    while (!(UART_REG(UART_LSR) & LSR_THRE))
        ;
    UART_REG(UART_THR) = (uint8_t)c;
}

void hal_flush(void)
{
    while (!(UART_REG(UART_LSR) & LSR_TEMT))
        ;
}

#elif defined(HAL_UART_LITE)
/* AXI UART-Lite (PG142): RX 0x0, TX 0x4, STAT 0x8, CTRL 0xC */
#define UARTLITE_BASE   HAL_UART_LITE
#define UL_REG(off)     (*(volatile uint32_t *)(UARTLITE_BASE + (off)))
#define UL_TX           0x4
#define UL_STAT         0x8
#define STAT_TX_EMPTY   (1u << 2)
#define STAT_TX_FULL    (1u << 3)

void hal_putc(char c)
{
    while (UL_REG(UL_STAT) & STAT_TX_FULL)
        ;
    UL_REG(UL_TX) = (uint8_t)c;
}

void hal_flush(void)
{
    while (!(UL_REG(UL_STAT) & STAT_TX_EMPTY))
        ;
}
#else
#  error "platform.h must define HAL_UART_16550 or HAL_UART_LITE"
#endif

void hal_puts(const char *s)
{
    while (*s) {
        if (*s == '\n')
            hal_putc('\r');
        hal_putc(*s++);
    }
}

/* stdio subset: GCC turns printf("x\n") / printf("c") into these */
int puts(const char *s)
{
    hal_puts(s);
    hal_puts("\n");
    return 1;
}

int putchar(int c)
{
    if (c == '\n')
        hal_putc('\r');
    hal_putc((char)c);
    return c;
}

/* ------------------------------------------------------------------ */
/* Cycle counter                                                       */
/* ------------------------------------------------------------------ */
uint64_t hal_cycles(void)
{
    uint32_t hi, lo, hi2;

    do {
        __asm__ volatile ("csrr %0, " HAL_CYCLE_CSR_HI : "=r"(hi));
        __asm__ volatile ("csrr %0, " HAL_CYCLE_CSR_LO : "=r"(lo));
        __asm__ volatile ("csrr %0, " HAL_CYCLE_CSR_HI : "=r"(hi2));
    } while (hi != hi2);
    return ((uint64_t)hi << 32) | lo;
}

/* ------------------------------------------------------------------ */
/* printf                                                              */
/* ------------------------------------------------------------------ */
static void out_ch(char c, int *n)
{
    if (c == '\n')
        hal_putc('\r');
    hal_putc(c);
    (*n)++;
}

static void out_pad(char c, int count, int *n)
{
    while (count-- > 0)
        out_ch(c, n);
}

/* Unsigned number into buf (reversed), returns the digit count */
static int utoa_rev(char *buf, unsigned long long v, unsigned base, int upper)
{
    const char *dig = upper ? "0123456789ABCDEF" : "0123456789abcdef";
    int i = 0;

    do {
        buf[i++] = dig[v % base];
        v /= base;
    } while (v);
    return i;
}

static void out_field(const char *pre, const char *body, int blen, int rev,
                      int width, int left, int zero, int *n)
{
    int plen = 0;

    while (pre[plen])
        plen++;
    int pad = width - plen - blen;

    if (!left && !zero)
        out_pad(' ', pad, n);
    for (int i = 0; i < plen; i++)
        out_ch(pre[i], n);
    if (!left && zero)
        out_pad('0', pad, n);
    for (int i = 0; i < blen; i++)
        out_ch(rev ? body[blen - 1 - i] : body[i], n);
    if (left)
        out_pad(' ', pad, n);
}

int printf(const char *fmt, ...)
{
    va_list ap;
    int n = 0;
    char buf[48];

    va_start(ap, fmt);
    for (; *fmt; fmt++) {
        if (*fmt != '%') {
            out_ch(*fmt, &n);
            continue;
        }
        int left = 0, zero = 0, width = 0, prec = -1, lng = 0;

        for (;; fmt++) {
            if (fmt[1] == '-')
                left = 1;
            else if (fmt[1] == '0')
                zero = 1;
            else
                break;
        }
        while (fmt[1] >= '0' && fmt[1] <= '9')
            width = width * 10 + (*++fmt - '0');
        if (fmt[1] == '.') {
            fmt++;
            prec = 0;
            while (fmt[1] >= '0' && fmt[1] <= '9')
                prec = prec * 10 + (*++fmt - '0');
        }
        while (fmt[1] == 'l') {
            lng++;
            fmt++;
        }
        char conv = *++fmt;
        if (conv == '\0')
            break;

        switch (conv) {
        case 'd':
        case 'i': {
            long long v = lng >= 2 ? va_arg(ap, long long)
                        : lng == 1 ? va_arg(ap, long) : va_arg(ap, int);
            unsigned long long u = v < 0 ? 0ull - (unsigned long long)v
                                         : (unsigned long long)v;
            int len = utoa_rev(buf, u, 10, 0);
            out_field(v < 0 ? "-" : "", buf, len, 1, width, left, zero, &n);
            break;
        }
        case 'u':
        case 'x':
        case 'X': {
            unsigned long long u = lng >= 2 ? va_arg(ap, unsigned long long)
                                 : lng == 1 ? va_arg(ap, unsigned long)
                                            : va_arg(ap, unsigned int);
            int len = utoa_rev(buf, u, conv == 'u' ? 10 : 16, conv == 'X');
            out_field("", buf, len, 1, width, left, zero, &n);
            break;
        }
        case 'p': {
            uintptr_t u = (uintptr_t)va_arg(ap, void *);
            int len = utoa_rev(buf, u, 16, 0);
            out_field("0x", buf, len, 1, width, left, zero, &n);
            break;
        }
        case 'c':
            buf[0] = (char)va_arg(ap, int);
            out_field("", buf, 1, 0, width, left, 0, &n);
            break;
        case 's': {
            const char *s = va_arg(ap, const char *);
            int len = 0;

            if (!s)
                s = "(null)";
            while (s[len] && (prec < 0 || len < prec))
                len++;
            out_field("", s, len, 0, width, left, 0, &n);
            break;
        }
        case 'f': {
            /* Plain fixed notation, enough for result lines */
            double d = va_arg(ap, double);
            int neg = d < 0;
            unsigned long long scale = 1;

            if (prec < 0)
                prec = 6;
            if (prec > 9)
                prec = 9;
            for (int i = 0; i < prec; i++)
                scale *= 10;
            if (neg)
                d = -d;
            unsigned long long v = (unsigned long long)(d * (double)scale + 0.5);
            int len = 0;
            unsigned long long ip = v / scale, fp = v % scale;

            for (int i = 0; i < prec; i++) {
                buf[len++] = (char)('0' + fp % 10);
                fp /= 10;
            }
            if (prec)
                buf[len++] = '.';
            len += utoa_rev(buf + len, ip, 10, 0);
            out_field(neg ? "-" : "", buf, len, 1, width, left, zero, &n);
            break;
        }
        case '%':
            out_ch('%', &n);
            break;
        default:
            out_ch('%', &n);
            out_ch(conv, &n);
            break;
        }
    }
    va_end(ap);
    return n;
}

void hal_put_fixed(uint64_t num, uint64_t den, unsigned decimals)
{
    uint64_t scale = 1;

    for (unsigned i = 0; i < decimals; i++)
        scale *= 10u;
    if (den == 0) {
        hal_puts("nan");
        return;
    }
    /* round(num * scale / den); num * scale must not overflow 64 bits,
     * which holds for every value printed here */
    uint64_t v = (num * scale + den / 2u) / den;

    printf("%llu", (unsigned long long)(v / scale));
    if (decimals) {
        uint64_t f = v % scale;

        hal_putc('.');
        for (uint64_t d = scale / 10u; d; d /= 10u)
            hal_putc((char)('0' + (f / d) % 10u));
    }
}

/* ------------------------------------------------------------------ */
/* Traps, end of program                                               */
/* ------------------------------------------------------------------ */
void __attribute__((weak)) bench_report(void)
{
}

void hal_halt(void)
{
    hal_flush();
    for (;;)
        __asm__ volatile ("wfi");
}

/* Called from the trap vector in start.S: no trap is expected */
void hal_trap(uint32_t mcause, uint32_t mepc, uint32_t mtval)
{
    printf("\nTRAP mcause=0x%08x mepc=0x%08x mtval=0x%08x\n",
           (unsigned)mcause, (unsigned)mepc, (unsigned)mtval);
    printf("BENCH: name=trap platform=%s valid=0\n", PLATFORM_NAME);
    hal_flush();
    for (;;)
        ;
}
