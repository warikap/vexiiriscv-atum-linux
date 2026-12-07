/*
 * Self-test of the intel_mailbox_client / SDM / QSPI flash model of
 * tb/tb_soc.cpp (step E6.2). Runs from the ROM at 0x0, prints through the
 * testbench control block and returns the number of failed checks.
 *
 * Expects the flash pattern written by tests/run.sh (mbx-model):
 *   flash[0x400000 + 4k .. +3] = pat(k) (little-endian), k < 16384
 *   the rest of the 16 MiB flash erased (0xFF)
 * and the model defaults: command FIFO 16, at most MAX_WORDS words per
 * QSPI_READ, "not open" error 0x3FF, reopen error 0x1FF.
 */
#include <stdint.h>

#define SIMCTL      0x9F000000u
#define MBX         0x96000000u
#define R(o)        (*(volatile uint32_t *)(MBX + (o)))
#define CMD         0x00u
#define EOP         0x04u
#define SPACE       0x08u
#define RSP         0x14u
#define LVL         0x18u
#define IER         0x1Cu
#define ISR         0x20u
#define TIMER1      0x24u

#ifndef MAX_WORDS
#define MAX_WORDS   256u
#endif
#define FLASH_SIZE  0x1000000u
#define PAT_BASE    0x400000u
#define PAT_WORDS   16384u

static uint32_t pat(uint32_t k) { return k * 0x9E3779B9u ^ 0xA5A50000u ^ (k >> 3); }

static void putc_(char c) { *(volatile uint32_t *)(SIMCTL + 4) = (uint8_t)c; }
static void puts_(const char *s) { while (*s) putc_(*s++); }
static void puthex(uint32_t v) { for (int i = 28; i >= 0; i -= 4) putc_("0123456789abcdef"[(v >> i) & 15]); }
static uint32_t cycle(void) { return *(volatile uint32_t *)(SIMCTL + 8); }

static int fails;
static void check(const char *name, int ok, uint32_t got)
{
    puts_(name);
    puts_(ok ? " PASS" : " FAIL");
    puts_(" (0x"); puthex(got); puts_(")\r\n");
    if (!ok) fails++;
}

static uint32_t buf[1024];
static uint32_t rsp_len, rsp_hdr, sop_seen;

/* HAL sequence: header (+ args) with the last word on EOP; then wait for
 * SOP, read the header, drain 'length' words polling the fill level.
 * Returns the error code, or 0x10000 on a response timeout. */
static uint32_t cmd(uint32_t code, const uint32_t *args, uint32_t n, uint32_t hdr_len)
{
    uint32_t hdr = 9u << 24 | hdr_len << 12 | code, t0;
    while (R(SPACE) == 0) ;
    if (n == 0) R(EOP) = hdr; else R(CMD) = hdr;
    for (uint32_t i = 0; i < n; i++) {
        while (R(SPACE) == 0) ;
        if (i + 1 == n) R(EOP) = args[i]; else R(CMD) = args[i];
    }
    t0 = cycle();
    while ((R(LVL) & 1) == 0)
        if (cycle() - t0 > 200000) return 0x10000;
    sop_seen = R(LVL) & 3;
    rsp_hdr = R(RSP);
    rsp_len = rsp_hdr >> 12 & 0x7FF;
    for (uint32_t i = 0; i < rsp_len; ) {
        uint32_t l;
        while ((l = R(LVL)) >> 2 == 0)
            if (cycle() - t0 > 2000000) return 0x10000;
        for (l >>= 2; l && i < rsp_len; l--, i++) {
            uint32_t w = R(RSP);
            if (i < 1024) buf[i] = w;
        }
    }
    return rsp_hdr & 0x7FF;
}

static uint32_t rd(uint32_t off, uint32_t n)
{
    uint32_t a[2] = { off, n };
    return cmd(0x3A, a, 2, 2);
}

int main(void)
{
    uint32_t e, a[2];

    puts_("MBX model self-test\r\n");
    check("T01 reset: CMD_SPACE = 16", R(SPACE) == 16, R(SPACE));
    check("T02 reset: RSP_LVL = 0", R(LVL) == 0, R(LVL));
    check("T03 reset: ISR = 0x2 (cmd FIFO not full)", R(ISR) == 2, R(ISR));
    R(IER) = 0xFFFFFFFFu;
    check("T04 IER readback mask 0x3FB", R(IER) == 0x3FB, R(IER));
    R(IER) = 0;
    R(TIMER1) = 0;
    check("T05 TIMER1 written 0 -> 0x07FFFFFF", R(TIMER1) == 0x07FFFFFF, R(TIMER1));
    check("T06 CMD/EOP read 0", R(CMD) == 0 && R(EOP) == 0, R(CMD));

    e = rd(PAT_BASE, 4);
    check("T07 READ before OPEN -> 0x3FF, no data", e == 0x3FF && rsp_len == 0, e);
    check("T08 response header id 9 echoed, SOP and EOP on a 1-word response", (rsp_hdr >> 24) == 9 && sop_seen == 3, rsp_hdr);
    e = cmd(0x33, 0, 0, 0);
    check("T09 CLOSE before OPEN -> 0x3FF", e == 0x3FF, e);
    e = cmd(0x32, 0, 0, 0);
    check("T10 OPEN -> 0", e == 0 && rsp_len == 0, e);
    e = cmd(0x32, 0, 0, 0);
    check("T11 second OPEN -> 0x1FF", e == 0x1FF, e);
    a[0] = 0;
    e = cmd(0x34, a, 1, 1);
    check("T12 SET_CS(0) -> 0", e == 0, e);
    a[0] = 1;
    e = cmd(0x34, a, 1, 1);
    check("T13 SET_CS(1) -> 0x004", e == 0x004, e);
    a[0] = 0x9F; a[1] = 3;
    e = cmd(0x35, a, 2, 2);
    check("T14 READ_DEVICE_REG 0x9F, 3 B -> 1 word 0x0018BB20", e == 0 && rsp_len == 1 && buf[0] == 0x0018BB20, buf[0]);

    e = rd(PAT_BASE, MAX_WORDS);
    {
        int ok = e == 0 && rsp_len == MAX_WORDS;
        for (uint32_t k = 0; ok && k < MAX_WORDS; k++) ok = buf[k] == pat(k);
        check("T15 READ MAX_WORDS words at 0x400000 = pattern", ok, e);
        check("T16 RSP_LVL at the header: SOP without EOP", sop_seen == 1, sop_seen);
    }
    e = rd(PAT_BASE + 4 * 1001, 7);
    {
        int ok = e == 0 && rsp_len == 7;
        for (uint32_t k = 0; ok && k < 7; k++) ok = buf[k] == pat(1001 + k);
        check("T17 READ 7 words at 0x400000 + 4004", ok, e);
    }
    e = rd(PAT_BASE, MAX_WORDS + 1);
    check("T18 READ MAX_WORDS + 1 words -> 0x004, no data", e == 0x004 && rsp_len == 0, e);
    e = rd(PAT_BASE, 0);
    check("T19 READ 0 words -> 0x004", e == 0x004, e);
    e = rd(PAT_BASE + 2, 1);
    check("T20 READ unaligned offset -> 0x004", e == 0x004, e);
    e = rd(FLASH_SIZE - 4, 2);
    check("T21 READ past the end of the flash -> 0x004", e == 0x004, e);
    e = rd(FLASH_SIZE - 4, 1);
    check("T22 READ last word of the flash -> 0xFFFFFFFF", e == 0 && rsp_len == 1 && buf[0] == 0xFFFFFFFFu, buf[0]);
    a[0] = PAT_BASE;
    e = cmd(0x3A, a, 1, 2);
    check("T23 header length 2, 1 argument sent -> 0x006", e == 0x006, e);
    e = cmd(0x7F0, 0, 0, 0);
    check("T24 unknown command -> 0x001", e == 0x001, e);

    /* Response stays in the FIFO until read; ISR[0] follows it */
    a[0] = PAT_BASE; a[1] = 8;
    R(CMD) = 9u << 24 | 2u << 12 | 0x3A; R(CMD) = a[0]; R(EOP) = a[1];
    {
        uint32_t t0 = cycle();
        while ((R(LVL) >> 2) < 9 && cycle() - t0 < 200000) ;
        uint32_t l = R(LVL), i = R(ISR);
        check("T25 complete response in the FIFO: level 9, SOP at head, ISR[0]", l == (9u << 2 | 1) && (i & 1), l);
        R(IER) = 1;
        check("T26 IER[0] with data valid: irq status (ISR & IER) != 0", (R(ISR) & R(IER)) != 0, R(ISR));
        R(IER) = 0;
        for (int k = 0; k < 8; k++) (void)R(RSP);
        l = R(LVL);
        check("T26b last word at the head: level 1, EOP without SOP", l == (1u << 2 | 2), l);
        (void)R(RSP);
        check("T27 drained: level 0, ISR[0] = 0", R(LVL) == 0 && (R(ISR) & 1) == 0, R(ISR));
    }
    e = cmd(0x33, 0, 0, 0);
    check("T28 CLOSE -> 0", e == 0, e);
    e = rd(PAT_BASE, 1);
    check("T29 READ after CLOSE -> 0x3FF", e == 0x3FF, e);
    (void)R(RSP);
    check("T30 RSP_DATA read on empty FIFO: sticky ISR[9]", (R(ISR) & 0x200) != 0, R(ISR));

    puts_(fails ? "MBX SELFTEST FAIL\r\n" : "MBX SELFTEST PASS\r\n");
    return fails;
}
