/*
 * Polled Mailbox Client driver and SDM QSPI commands (see mbox.h).
 */
#include <stddef.h>
#include "mbox.h"
#include "crc32.h"
#include "platform.h"

#ifdef MBOX_HOST
uint32_t mbox_host_rd(uint32_t off);
void     mbox_host_wr(uint32_t off, uint32_t v);
uint32_t mbox_host_cycles(void);
int      mbox_host_probe(uint32_t addr, uint32_t *val);
#define MBOX_RD(off)        mbox_host_rd(off)
#define MBOX_WR(off, v)     mbox_host_wr((off), (v))
#define MBOX_CYCLES()       mbox_host_cycles()
#define MBOX_PROBE(a, v)    mbox_host_probe((a), (v))
#else
#define MBOX_RD(off)        (*(volatile uint32_t *)(MBOX_BASE + (off)))
#define MBOX_WR(off, v)     (*(volatile uint32_t *)(MBOX_BASE + (off)) = (v))
#define MBOX_CYCLES()       rdcycle()
#define MBOX_PROBE(a, v)    probe_read32((a), (v))
#endif

#define HDR_ERR(h)          ((h) & 0x7FFu)
#define HDR_LEN(h)          (((h) >> 12) & 0x7FFu)
#define HDR_ID(h)           (((h) >> 24) & 0xFu)

uint32_t mbox_last_hdr;
uint32_t mbox_last_isr;

int mbox_probe(uint32_t *space)
{
    uint32_t v = 0;

    if (MBOX_PROBE(MBOX_BASE + MBOX_CMD_SPACE, &v) != 0) {
        *space = 0;
        return MBOX_ERR_NODEV;
    }
    *space = v;
    return (v >= 1u && v <= 1024u) ? 0 : MBOX_ERR_NODEV;
}

uint32_t mbox_flush(void)
{
    uint32_t n = 0, lvl;

    /* Bounded: a FIFO holds at most 1024 words, but the SDM may still be
     * pushing a long response */
    while ((lvl = MBOX_RD(MBOX_RSP_LVL) >> 2) != 0 && n < 65536u) {
        while (lvl--) {
            (void)MBOX_RD(MBOX_RSP_DATA);
            n++;
        }
    }
    return n;
}

/* Wait for a free command FIFO entry, then write one command word */
static int put_word(uint32_t reg, uint32_t w)
{
    uint32_t t0 = MBOX_CYCLES();

    while (MBOX_RD(MBOX_CMD_SPACE) == 0) {
        if (MBOX_CYCLES() - t0 > MBOX_TIMEOUT)
            return MBOX_ERR_CMD_TIMEOUT;
    }
    MBOX_WR(reg, w);
    return 0;
}

/* Wait until the response FIFO holds at least one word. Returns the
 * number of words, or 0 after the deadline (started at t0). */
static uint32_t wait_rsp(uint32_t t0)
{
    uint32_t lvl;

    while ((lvl = MBOX_RD(MBOX_RSP_LVL) >> 2) == 0) {
        if (MBOX_CYCLES() - t0 > MBOX_TIMEOUT)
            return 0;
    }
    return lvl;
}

int mbox_cmd(uint32_t cmd, const uint32_t *args, uint32_t nargs,
             uint32_t *dst, uint32_t dst_words, int32_t expect_words,
             uint32_t *crc, uint32_t *rsp_words)
{
    const uint32_t hdr = (MBOX_ID << 24) | (nargs << 12) | cmd;
    int rc;

    mbox_last_hdr = 0;
    if (rsp_words)
        *rsp_words = 0;

    /* A response left over from an earlier timed-out command must not be
     * taken as the answer to this one */
    mbox_flush();

    /* Command packet: the last word goes to EOP */
    if ((rc = put_word(nargs ? MBOX_CMD : MBOX_EOP, hdr)) != 0)
        goto fail;
    for (uint32_t i = 0; i < nargs; i++)
        if ((rc = put_word(i + 1u == nargs ? MBOX_EOP : MBOX_CMD, args[i])) != 0)
            goto fail;

    /* Response header */
    const uint32_t t0 = MBOX_CYCLES();
    uint32_t lvl = wait_rsp(t0);
    if (lvl == 0) {
        rc = MBOX_ERR_RSP_TIMEOUT;
        goto fail;
    }
    const uint32_t rh = MBOX_RD(MBOX_RSP_DATA);
    lvl--;
    mbox_last_hdr = rh;
    const uint32_t len = HDR_LEN(rh);
    if (rsp_words)
        *rsp_words = len;

    /* Response data: as many words as the FIFO holds at a time; data
     * words go straight to dst (SDRAM through the D$) */
    uint32_t i = 0;
    uint32_t state = crc ? *crc : 0;
    const uint32_t keep = dst ? (len < dst_words ? len : dst_words) : 0;
    while (i < len) {
        if (lvl == 0 && (lvl = wait_rsp(t0)) == 0) {
            if (crc)
                *crc = state;
            rc = MBOX_ERR_RSP_TIMEOUT;
            goto fail;
        }
        uint32_t n = len - i < lvl ? len - i : lvl;
        lvl -= n;
        if (crc) {
            for (; n && i < keep; n--, i++) {
                uint32_t w = MBOX_RD(MBOX_RSP_DATA);
                dst[i] = w;
                state = crc32_word(state, w);
            }
        } else {
            for (; n && i < keep; n--, i++)
                dst[i] = MBOX_RD(MBOX_RSP_DATA);
        }
        for (; n; n--, i++)
            (void)MBOX_RD(MBOX_RSP_DATA);
    }
    if (crc)
        *crc = state;

    if (HDR_ERR(rh))
        return (int)HDR_ERR(rh);
    if (HDR_ID(rh) != MBOX_ID)
        return MBOX_ERR_ID;
    if (expect_words >= 0 && len != (uint32_t)expect_words)
        return MBOX_ERR_LEN;
    return 0;

fail:
    mbox_last_isr = MBOX_RD(MBOX_ISR);
    return rc;
}

int qspi_open(void)
{
    return mbox_cmd(SDM_QSPI_OPEN, NULL, 0, NULL, 0, 0, NULL, NULL);
}

int qspi_close(void)
{
    return mbox_cmd(SDM_QSPI_CLOSE, NULL, 0, NULL, 0, 0, NULL, NULL);
}

int qspi_set_cs(void)
{
    const uint32_t arg = 0;
    return mbox_cmd(SDM_QSPI_SET_CS, &arg, 1, NULL, 0, 0, NULL, NULL);
}

int qspi_read_words(uint32_t off, uint32_t *dst, uint32_t nwords,
                    uint32_t *crc)
{
    const uint32_t args[2] = { off, nwords };
    return mbox_cmd(SDM_QSPI_READ, args, 2, dst, nwords, (int32_t)nwords,
                    crc, NULL);
}

int qspi_read_dev_reg(uint32_t op, uint32_t nbytes, uint32_t dst[2])
{
    const uint32_t args[2] = { op, nbytes };
    dst[0] = dst[1] = 0;
    return mbox_cmd(SDM_QSPI_READ_DEV_REG, args, 2, dst, 2,
                    (int32_t)((nbytes + 3u) / 4u), NULL, NULL);
}

const char *mbox_strerror(int rc)
{
    switch (rc) {
    case 0:                    return "ok";
    case MBOX_ERR_CMD_TIMEOUT: return "command FIFO timeout";
    case MBOX_ERR_RSP_TIMEOUT: return "response timeout";
    case MBOX_ERR_ID:          return "response id mismatch";
    case MBOX_ERR_LEN:         return "response length mismatch";
    case MBOX_ERR_NODEV:       return "no mailbox client";
    default:                   return "SDM error";
    }
}
