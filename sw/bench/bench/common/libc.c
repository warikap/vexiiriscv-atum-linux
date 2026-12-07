/*
 * Minimal C library for the benchmarks: the string functions used by
 * Dhrystone (strcpy, strcmp, called inside the measured loop) and by the
 * compiler (memcpy for structure assignment, memset), and a bump malloc.
 * Plain portable C, the same code for both platforms. Built with
 * -fno-builtin -fno-tree-loop-distribute-patterns so GCC does not turn
 * the loops back into calls to themselves.
 */
#include <stddef.h>
#include <stdint.h>

void *memcpy(void *dst, const void *src, size_t n)
{
    uint8_t *d = dst;
    const uint8_t *s = src;

    if ((((uintptr_t)d | (uintptr_t)s) & 3u) == 0) {
        uint32_t *dw = (uint32_t *)d;
        const uint32_t *sw = (const uint32_t *)s;

        for (; n >= 4; n -= 4)
            *dw++ = *sw++;
        d = (uint8_t *)dw;
        s = (const uint8_t *)sw;
    }
    while (n--)
        *d++ = *s++;
    return dst;
}

void *memset(void *dst, int c, size_t n)
{
    uint8_t *d = dst;

    while (n--)
        *d++ = (uint8_t)c;
    return dst;
}

char *strcpy(char *dst, const char *src)
{
    char *d = dst;

    while ((*d++ = *src++) != '\0')
        ;
    return dst;
}

int strcmp(const char *a, const char *b)
{
    unsigned char ca, cb;

    do {
        ca = (unsigned char)*a++;
        cb = (unsigned char)*b++;
    } while (ca != '\0' && ca == cb);
    return (int)ca - (int)cb;
}

size_t strlen(const char *s)
{
    const char *p = s;

    while (*p)
        p++;
    return (size_t)(p - s);
}

/* Bump allocator over [_heap_start, _heap_end) from bench.ld, no free */
extern char _heap_start[], _heap_end[];
static char *heap_ptr = _heap_start;

void *malloc(size_t n)
{
    char *p = (char *)(((uintptr_t)heap_ptr + 7u) & ~(uintptr_t)7u);

    if (n > (size_t)(_heap_end - p))
        return NULL;
    heap_ptr = p + n;
    return p;
}

void free(void *p)
{
    (void)p;
}
