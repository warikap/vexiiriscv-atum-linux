/*
 * Boot from the QSPI configuration flash through the SDM mailbox, and
 * the flash diagnostic (see flashboot.h).
 */
#include <stddef.h>
#include <stdint.h>
#include "platform.h"
#include "uart.h"
#include "crc32.h"
#include "image.h"
#include "mbox.h"
#include "flashboot.h"

#ifdef MBOX_HOST
uint64_t host_cycles64(void);
void    *host_ddr(uint32_t addr);
#define CYCLES64()          host_cycles64()
#define DDR_PTR(addr)       host_ddr(addr)
#else
#define CYCLES64()          rdcycle64()
#define DDR_PTR(addr)       ((void *)(uintptr_t)(addr))
#endif

/* Magic as read when the flash bytes are bit-reversed (each byte LSB
 * first: 'B' 0x42 -> 0x42, 'R' 0x52 -> 0x4A, 'V' 0x56 -> 0x6A,
 * 'L' 0x4C -> 0x32) or when the bytes of each word are swapped */
#define MAGIC_BITREV        0x326A4A42u
#define MAGIC_BSWAP         0x4252564Cu

static void put_hex8(uint32_t v)
{
    static const char hex[] = "0123456789abcdef";
    uart_putc(hex[(v >> 4) & 0xfu]);
    uart_putc(hex[v & 0xfu]);
}

/* "<what> failed: <text> (code 0x..., rsp 0x..., isr 0x...)" */
static void report(const char *what, int rc)
{
    uart_puts("QSPI: ");
    uart_puts(what);
    uart_puts(" failed: ");
    uart_puts(mbox_strerror(rc));
    uart_puts(" (code ");
    uart_puthex((uint32_t)rc);
    uart_puts(", rsp ");
    uart_puthex(mbox_last_hdr);
    if (rc == MBOX_ERR_CMD_TIMEOUT || rc == MBOX_ERR_RSP_TIMEOUT) {
        uart_puts(", isr ");
        uart_puthex(mbox_last_isr);
    }
    uart_puts(")\n");
}

/* Milliseconds since t0 with 32-bit arithmetic only (no __udivdi3):
 * cycles / 64 fits 32 bits for 34 minutes at 133.33 MHz; the divisor
 * CPU_HZ / 64000 is truncated by less than 0.05 % */
static uint32_t ms_since(uint64_t t0)
{
    return (uint32_t)((CYCLES64() - t0) >> 6) / (CPU_HZ / 64000u);
}

/* "<bytes> B in <ms> ms (<KB/s> KB/s)". KB/s = bytes * 1000 / 1024 / ms
 * = bytes * 125 / (ms * 128), exact in 32 bits for bytes < 34 MB (the
 * flash holds 16 MB) and ms < 33 554 432 (9 hours); "-" for ms = 0 */
static void put_rate(uint32_t bytes, uint32_t ms)
{
    uart_putdec(bytes);
    uart_puts(" B in ");
    uart_putdec(ms);
    uart_puts(" ms (");
    if (ms)
        uart_putdec(bytes * 125u / (ms * 128u));
    else
        uart_puts("-");
    uart_puts(" KB/s)");
}

/* Words per READ of the boot path: QSPI_CHUNK_WORDS, lowered once (per
 * flash_boot_load) to QSPI_FALLBACK_WORDS when the first READ larger
 * than QSPI_FALLBACK_WORDS fails; big_read_ok is set by the first such
 * READ that succeeds, after which an error is final */
static uint32_t chunk_words;
static int big_read_ok;

/* Probe the mailbox, then OPEN (one retry after CLOSE when the SDM
 * refuses it, e.g. left open by an interrupted earlier run) and SET_CS.
 * *opened = 1 once OPEN has been sent (CLOSE is then due). */
static const char *flash_open(int *opened)
{
    uint32_t space;
    int rc;

    *opened = 0;
    if (mbox_probe(&space) != 0) {
        uart_puts("QSPI: no mailbox client at ");
        uart_puthex(MBOX_BASE);
        uart_puts(" (CMD_SPACE ");
        uart_puthex(space);
        uart_puts(")\n");
        return "no mailbox client";
    }

    *opened = 1;
    rc = qspi_open();
    uart_puts("QSPI: OPEN response ");
    uart_puthex(mbox_last_hdr);
    uart_puts(", code ");
    uart_puthex((uint32_t)rc);
    uart_puts("\n");
    if (rc > 0) {
        /* Refused by the SDM: close and try once more */
        (void)qspi_close();
        rc = qspi_open();
        uart_puts("QSPI: OPEN retry after CLOSE, code ");
        uart_puthex((uint32_t)rc);
        uart_puts("\n");
    }
    if (rc != 0) {
        report("OPEN", rc);
        return "OPEN failed";
    }
    if ((rc = qspi_set_cs()) != 0) {
        report("SET_CS", rc);
        return "SET_CS failed";
    }
    return NULL;
}

static void flash_close(void)
{
    int rc = qspi_close();
    if (rc != 0)
        report("CLOSE", rc);
}

/* Copy one frame (header at flash offset off) to the SDRAM. Returns NULL
 * with *h filled in, else a reason. *progress counts payload bytes for
 * flash_progress(). */
static const char *load_frame(uint32_t off, uint32_t seg,
                              struct image_hdr *h, uint32_t *progress)
{
    uint32_t raw[IMAGE_HDR_SIZE / 4u];
    const char *bad;
    int rc;

    if ((rc = qspi_read_words(off, raw, IMAGE_HDR_SIZE / 4u, NULL)) != 0) {
        report("READ (header)", rc);
        return "READ failed";
    }

    uart_puts("QSPI: segment ");
    uart_putdec(seg);
    uart_puts(" at ");
    uart_puthex(off);
    uart_puts(": magic ");
    uart_puthex(raw[0]);
    uart_puts("\n");
    if (raw[0] == 0xffffffffu)
        return seg == 1u ? "no image (erased flash)"
                         : "missing segment (erased flash)";
    if (raw[0] == MAGIC_BITREV)
        return "magic bit-reversed (bit order of the flash data)";
    if (raw[0] == MAGIC_BSWAP)
        return "magic byte-swapped (byte order of the flash data)";
    if ((bad = image_parse_header((const uint8_t *)raw, h)) != NULL)
        return bad;
    if (h->load_addr & 3u)
        return "load address not word aligned";
    /* off <= FLASH_SIZE - IMAGE_HDR_SIZE is guaranteed by the caller */
    if (h->size > FLASH_SIZE - IMAGE_HDR_SIZE - off)
        return "size (beyond flash end)";

    uart_puts("QSPI:   load ");
    uart_puthex(h->load_addr);
    uart_puts(" size ");
    uart_putdec(h->size);
    uart_puts(" entry ");
    uart_puthex(h->entry);
    uart_puts(h->entry == IMAGE_ENTRY_CONTINUE ? " (more follow)\n"
                                               : " (last)\n");

    uint32_t *dst = (uint32_t *)DDR_PTR(h->load_addr);
    const uint32_t src = off + IMAGE_HDR_SIZE;  /* word aligned */
    const uint32_t words = h->size / 4u;
    uint32_t state = 0xffffffffu;

    for (uint32_t done = 0; done < words; ) {
        uint32_t n = words - done;
        if (n > chunk_words)
            n = chunk_words;
        /* mbox_cmd folds the words it received into state even when the
         * command fails (short or cut response): kept for a retry */
        const uint32_t saved = state;
        rc = qspi_read_words(src + 4u * done, dst + done, n, &state);
        if (rc != 0 && !big_read_ok && n > QSPI_FALLBACK_WORDS) {
            uart_puts("\n");
            report("READ", rc);
            uart_puts("QSPI:   READ of ");
            uart_putdec(n);
            uart_puts(" words at flash offset ");
            uart_puthex(src + 4u * done);
            uart_puts(" failed, retrying with ");
            uart_putdec(QSPI_FALLBACK_WORDS);
            uart_puts(" words per READ\n");
            chunk_words = QSPI_FALLBACK_WORDS;
            state = saved;
            continue;
        }
        if (rc != 0) {
            uart_puts("\n");
            report("READ", rc);
            uart_puts("QSPI:   at flash offset ");
            uart_puthex(src + 4u * done);
            uart_puts("\n");
            return "READ failed";
        }
        if (n > QSPI_FALLBACK_WORDS)
            big_read_ok = 1;
        done += n;
        *progress += 4u * n;
        while (*progress >= FLASH_PROGRESS) {
            *progress -= FLASH_PROGRESS;
            flash_progress();
        }
    }

    /* 1..3 trailing bytes: one more word, only its valid bytes stored */
    const uint32_t tail = h->size & 3u;
    if (tail) {
        uint32_t w;
        uint8_t *d = (uint8_t *)DDR_PTR(h->load_addr) + 4u * words;
        if ((rc = qspi_read_words(src + 4u * words, &w, 1, NULL)) != 0) {
            uart_puts("\n");
            report("READ (tail)", rc);
            return "READ failed";
        }
        for (uint32_t i = 0; i < tail; i++) {
            d[i] = (uint8_t)(w >> (8u * i));
            state = crc32_step(state, d[i]);
        }
    }

    if (~state != h->crc_payload) {
        uart_puts("\nQSPI: crc ");
        uart_puthex(~state);
        uart_puts(", expected ");
        uart_puthex(h->crc_payload);
        uart_puts("\n");
        return "CRC ERR";
    }
    uart_puts("\nQSPI: segment ");
    uart_putdec(seg);
    uart_puts(" crc ");
    uart_puthex(h->crc_payload);
    uart_puts(" OK\n");
    return NULL;
}

const char *flash_boot_load(uint32_t *entry)
{
    struct image_hdr h;
    const char *bad;
    uint32_t off, seg, total = 0, progress = 0;
    int opened;

    chunk_words = QSPI_CHUNK_WORDS;
    big_read_ok = 0;
    uart_puts("QSPI: boot image at flash offset ");
    uart_puthex(FLASH_IMG_OFFSET);
    uart_puts(", ");
    uart_putdec(QSPI_CHUNK_WORDS);
    uart_puts(" words per READ\n");

    const uint64_t t_open = CYCLES64();
    if ((bad = flash_open(&opened)) != NULL)
        goto out;
    uart_puts("QSPI: OPEN + SET_CS in ");
    uart_putdec(ms_since(t_open));
    uart_puts(" ms\n");

    const uint64_t t0 = CYCLES64();
    for (off = FLASH_IMG_OFFSET, seg = 1u; ; seg++) {
        if (off > FLASH_SIZE - IMAGE_HDR_SIZE) {
            bad = "no last segment (flash end)";
            goto out;
        }
        if ((bad = load_frame(off, seg, &h, &progress)) != NULL)
            goto out;
        total += h.size;
        if (h.entry != IMAGE_ENTRY_CONTINUE)
            break;
        /* No overflow: off + IMAGE_HDR_SIZE + size <= FLASH_SIZE */
        off = (off + IMAGE_HDR_SIZE + h.size + IMAGE_FLASH_ALIGN - 1u) &
              ~(IMAGE_FLASH_ALIGN - 1u);
    }
    const uint32_t ms = ms_since(t0);

    uart_puts("QSPI: ");
    put_rate(total, ms);
    uart_puts(", ");
    uart_putdec(seg);
    uart_puts(seg == 1u ? " segment, " : " segments, ");
    uart_putdec(chunk_words);
    uart_puts(" words per READ\n");
    *entry = h.entry;

out:
    if (opened)
        flash_close();
    return bad;
}

/* ------------------------------------------------------------------ */
/* Diagnostic (ROM menu 'q')                                           */
/* ------------------------------------------------------------------ */
static void hexdump(uint32_t off)
{
    uint32_t w[16];
    int rc = qspi_read_words(off, w, 16, NULL);

    if (rc != 0) {
        report("READ", rc);
        return;
    }
    const uint8_t *b = (const uint8_t *)w;
    for (uint32_t i = 0; i < 64u; i += 16u) {
        uart_puthex(off + i);
        uart_puts(":");
        for (uint32_t j = 0; j < 16u; j++) {
            uart_putc(' ');
            put_hex8(b[i + j]);
        }
        uart_puts("  ");
        for (uint32_t j = 0; j < 16u; j++) {
            uint8_t c = b[i + j];
            uart_putc(c >= 0x20u && c < 0x7fu ? (char)c : '.');
        }
        uart_puts("\n");
    }
}

static void dev_reg(uint32_t op)
{
    uint32_t r[2];
    int rc = qspi_read_dev_reg(op, 8, r);

    uart_puts("QSPI: READ_DEVICE_REG ");
    put_hex8(op);
    uart_puts(" (8 B): ");
    if (rc != 0) {
        uart_puts("\n");
        report("READ_DEVICE_REG", rc);
        return;
    }
    uart_puthex(r[0]);
    uart_puts(" ");
    uart_puthex(r[1]);
    uart_puts("\n");
}

/* Read 256 KB from FLASH_IMG_OFFSET into the SDRAM with chunk words
 * per READ; print the rate, the time per READ and the crc, or the error
 * (the next size is tried anyway) */
static void read_test(uint32_t chunk)
{
    const uint32_t bytes = 256u * 1024u;
    const uint32_t reads = bytes / 4u / chunk;   /* chunk divides 65536 */
    uint32_t crc = 0xffffffffu, done, n;
    int rc = 0;

    const uint64_t t0 = CYCLES64();
    for (done = 0; done < bytes / 4u; done += n) {
        n = bytes / 4u - done;
        if (n > chunk)
            n = chunk;
        rc = qspi_read_words(FLASH_IMG_OFFSET + 4u * done,
                             (uint32_t *)DDR_PTR(DDR_BASE) + done, n, &crc);
        if (rc != 0)
            break;
    }
    const uint32_t ms = ms_since(t0);

    uart_puts("QSPI: read test ");
    if (chunk < 1000u)
        uart_putc(' ');
    uart_putdec(chunk);
    uart_puts(" words/READ: ");
    if (rc != 0) {
        uart_puts("READ ");
        uart_putdec(done / chunk + 1u);
        uart_puts(" of ");
        uart_putdec(reads);
        uart_puts(" failed\n");
        report("READ", rc);
        return;
    }
    put_rate(bytes, ms);
    uart_puts(", ");
    uart_putdec(ms * 1000u / reads);
    uart_puts(" us/READ, crc ");
    uart_puthex(~crc);
    uart_puts("\n");
}

void flash_diag(void)
{
    uint32_t space, lvl, isr, ier;
    int opened;

    if (probe_read32(MBOX_BASE + MBOX_RSP_LVL, &lvl) == 0 &&
        probe_read32(MBOX_BASE + MBOX_ISR, &isr) == 0 &&
        probe_read32(MBOX_BASE + MBOX_IER, &ier) == 0) {
        (void)probe_read32(MBOX_BASE + MBOX_CMD_SPACE, &space);
        uart_puts("QSPI: mailbox CMD_SPACE ");
        uart_puthex(space);
        uart_puts(" RSP_LVL ");
        uart_puthex(lvl);
        uart_puts(" ISR ");
        uart_puthex(isr);
        uart_puts(" IER ");
        uart_puthex(ier);
        uart_puts("\n");
    }

    const uint64_t t_open = CYCLES64();
    const char *bad = flash_open(&opened);
    if (bad) {
        uart_puts("QSPI: ");
        uart_puts(bad);
        uart_puts("\n");
        goto out;
    }
    uart_puts("QSPI: OPEN + SET_CS in ");
    uart_putdec(ms_since(t_open));
    uart_puts(" ms\n");

    /* JEDEC ID (0x9F, Micron: 20 bb 18 ...) and the multiple I/O read ID
     * (0xAF) the Intel HAL uses */
    dev_reg(0x9Fu);
    dev_reg(0xAFu);

    uart_puts("QSPI: boot image area\n");
    hexdump(FLASH_IMG_OFFSET);
    uart_puts("QSPI: bitstream area\n");
    hexdump(FLASH_BITSTREAM);

    /* Throughput: 256 KB from the image area into the SDRAM, once for
     * each READ size (independent of the boot path's QSPI_CHUNK_WORDS);
     * the crc must be the same for all sizes */
    static const uint16_t sizes[] = { 128, 256, 512, 1024 };
    for (uint32_t k = 0; k < sizeof(sizes) / sizeof(sizes[0]); k++)
        read_test(sizes[k]);

out:
    if (opened) {
        int c = qspi_close();
        uart_puts("QSPI: CLOSE code ");
        uart_puthex((uint32_t)c);
        uart_puts("\n");
    }
}
