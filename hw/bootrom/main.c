/*
 * Terasic Atum A3 Nano (Agilex 3) VexiiRiscv boot ROM.
 *
 * Prints a banner, runs a quick SDRAM test and waits for an image on the
 * UART (see the protocol description below and tools/uart_load.py).
 *
 * With sw[0] = 1 the ROM first boots from the QSPI configuration flash:
 * the same frames (header + payload) are read from flash offset
 * 0x00400000 through the SDM mailbox (flashboot.c, mbox.c; image built by
 * tools/mk_flash_img.py); on any error it reports the reason and falls
 * back to the UART loader. 'f' starts the same flash boot from the menu,
 * 'q' runs a flash access diagnostic.
 *
 * An image is a sequence of one or more frames (image.h): every frame but
 * the last has entry = 0xFFFFFFFF (IMAGE_ENTRY_CONTINUE: load, do not
 * jump); the last frame has the real entry, inside that last frame. A
 * one-frame image is the original protocol, unchanged.
 *
 * UART load protocol (all words little-endian), per frame:
 *
 *   host -> ROM  header, 24 bytes:
 *       u32 magic       0x4C565242 ('B','R','V','L' on the wire)
 *       u32 load_addr   destination in DDR
 *       u32 size        payload size in bytes (> 0)
 *       u32 entry       jump address, or 0xFFFFFFFF = more frames follow
 *       u32 crc_payload zlib crc32 of the payload
 *       u32 crc_header  zlib crc32 of the preceding 20 header bytes
 *   ROM -> host  'K'                       header accepted
 *                "E <reason>\r\n"          header rejected, reason is one of
 *                    timeout  no byte for 2 s inside the frame
 *                    overrun  RX FIFO overrun (bytes were lost)
 *                    frame    RX framing error
 *                    magic    the bytes after a non-last frame are not
 *                             the magic of the next frame
 *                    hdr-crc  header crc mismatch
 *                    size     size == 0
 *                    range    [load_addr, load_addr+size) not inside
 *                             SDRAM below IMAGE_DDR_END (0x83FFF000)
 *                    entry    entry (other than 0xFFFFFFFF) not word
 *                             aligned or outside [load_addr, load_addr+size)
 *   host -> ROM  payload in blocks of 64 KB (the last block may be shorter)
 *   ROM -> host  '.' after every complete 64 KB block
 *                (the host must not send the next block before it gets
 *                 the '.', so at most one block is ever in flight)
 *                "E <reason>\r\n" on timeout / overrun / frame error
 *   ROM -> host  "OK\r\n" followed by the segment line
 *                "UART: segment <n>: 0x<load> + <size> B, crc 0x<crc>,
 *                 more follow\r\n" (non-last frame) or "..., last\r\n"
 *                crc matches. Non-last frame: the host sends the next
 *                header once the segment line is complete; the ROM
 *                expects its magic as the next 4 bytes (2 s timeout per
 *                byte). Last frame: the ROM prints
 *                               "Jumping to 0x<entry>\r\n", executes
 *                               'fence; fence.i' (D$ write-back + I$
 *                               invalidate) and jumps to entry in M-mode,
 *                               interrupts disabled, a0 = mhartid (0),
 *                               a1 = 0 (OpenSBI fw_payload uses its
 *                               built-in FDT)
 *                "CRC ERR\r\n"  crc mismatch
 *
 * Any error aborts the whole sequence (segments already loaded are
 * discarded: the host has to start over with the first frame).
 *
 * After any error ("E ...", "CRC ERR") the ROM discards RX bytes until the
 * line has been silent for 50 ms (leftovers of the payload must not be
 * taken as commands or as a new magic), then prints the prompt again.
 *
 * While idle, bytes are scanned for the magic. Commands:
 *   '?'  print the prompt line "Waiting for image on UART (h = help)";
 *        the host uses it to synchronise: once the prompt line has been
 *        received the ROM is idle and silent, so the next byte the host
 *        receives after the header is the protocol reply
 *   'm'  full SDRAM test (everything below the CRC tables, a few s)
 *   'r'  SoC soft reset (PIO_OUT bit 3)
 *   'f'  boot from the QSPI flash now (as with sw[0] = 1 at reset)
 *   'q'  QSPI flash diagnostic: mailbox status, OPEN/SET_CS, flash ID,
 *        hexdump of the first 64 B at 0x00400000 (boot image) and at
 *        0x00200000 (bitstream), 256 KB read throughput with 128,
 *        256, 512 and 1024 words per READ, CLOSE
 *   'h'  print help
 * Every other byte is ignored. None of the command bytes occurs in the
 * magic. An RX overrun/framing error seen while a magic prefix is being
 * matched is reported as "E overrun"/"E frame" once the magic completes.
 */
#include <stddef.h>
#include <stdint.h>
#include "platform.h"
#include "uart.h"
#include "crc32.h"
#include "memtest.h"
#include "image.h"
#include "flashboot.h"

#ifndef BOOTROM_VERSION
#define BOOTROM_VERSION "dev"
#endif
#ifdef BUILD_DATE
#define BUILD_DATE_SUFFIX " (" BUILD_DATE ")"
#else
#define BUILD_DATE_SUFFIX ""
#endif

#define LOADER_MAGIC        IMAGE_MAGIC     /* "BRVL" little-endian */
#define LOADER_HDR_SIZE     IMAGE_HDR_SIZE
#define LOADER_BLOCK        (64u * 1024u)
/* Max silence between bytes inside a frame before aborting */
#define LOADER_TIMEOUT      (2u * CPU_HZ)
/* Silence required after an error before returning to the idle loop */
#define LOADER_DRAIN_QUIET  (CPU_HZ / 20u)

/* LED[3:1] = PIO_OUT bits [2:0] (LED0 is driven by hardware). The
 * output PIO is not read back: led_state is the shadow copy, it never
 * contains PIO_OUT_SOFT_RESET. */
static uint32_t led_state;

static void led_write(void)
{
    PIO_OUT_DATA = led_state & LED_MASK;
}

static void led_set(uint32_t mask)
{
    led_state |= mask;
    led_write();
}

static void led_clr(uint32_t mask)
{
    led_state &= ~mask;
    led_write();
}

static void led_toggle(uint32_t mask)
{
    led_state ^= mask;
    led_write();
}

/* ------------------------------------------------------------------ */
/* Trap handler, called from start.S; never returns                    */
/* ------------------------------------------------------------------ */
void trap_handler(uint32_t mcause, uint32_t mepc, uint32_t mtval)
{
    PIO_OUT_DATA = LED_ERR;
    uart_puts("\n*** TRAP mcause=");
    uart_puthex(mcause);
    uart_puts(" mepc=");
    uart_puthex(mepc);
    uart_puts(" mtval=");
    uart_puthex(mtval);
    uart_puts(" ***\n");
    for (;;)
        ;
}

/* ------------------------------------------------------------------ */
/* Helpers                                                             */
/* ------------------------------------------------------------------ */
static void print_banner(void)
{
    uart_puts("\nAtum A3 Nano VexiiRiscv boot ROM " BOOTROM_VERSION BUILD_DATE_SUFFIX "\n");
    uart_puts("CPU ");
    uart_putdec(CPU_HZ);
    uart_puts(" Hz, UART ");
    uart_putdec(UART_BAUD);
    uart_puts(" bd (divisor ");
    uart_putdec(UART_DIVISOR);
    uart_puts(", actual ");
    uart_putdec(UART_BAUD_ACTUAL);
    uart_puts(" bd)\n");
    uart_puts("misa=");
    uart_puthex(csr_read(misa));
    uart_puts(" mhartid=");
    uart_puthex(csr_read(mhartid));
    uart_puts("\n");
}

static void print_help(void)
{
    uart_puts("Commands:\n"
              "  h  this help\n"
              "  m  full DDR test (64 MB minus the last 4 KB)\n"
              "  r  reset the SoC\n"
              "  f  boot from the QSPI flash (image at 0x00400000)\n"
              "  q  QSPI flash diagnostic (ID, hexdump, read speed)\n"
              "  ?  print the prompt (host sync)\n"
              "  send an image with tools/uart_load.py\n");
}

static void print_prompt(void)
{
    uart_puts("Waiting for image on UART (h = help)\n");
}

static void reject(const char *reason)
{
    led_set(LED_ERR);
    led_clr(LED_RX);
    uart_puts("E ");
    uart_puts(reason);
    uart_puts("\n");
}

static const char *rx_error_reason(int c)
{
    switch (c) {
    case UART_ERR_TIMEOUT: return "timeout";
    case UART_ERR_OVERRUN: return "overrun";
    default:               return "frame";
    }
}

/* Number of trailing bytes in the window (newest in bits 31:24) that form
 * a prefix of the magic, 0..3 */
static int magic_prefix_len(uint32_t window)
{
    for (int k = 3; k > 0; k--) {
        uint32_t mask = 0xffffffffu >> (32 - 8 * k);
        if ((window >> (32 - 8 * k)) == (LOADER_MAGIC & mask))
            return k;
    }
    return 0;
}

/* Request a SoC soft reset through PIO_OUT bit 3; the top level resets
 * the whole SoC including the PIO, which ends the request. Never returns. */
static void __attribute__((noreturn)) soc_reset(void)
{
    uart_puts("Resetting the SoC\n");
    uart_flush_tx();
    PIO_OUT_DATA = (led_state & LED_MASK) | PIO_OUT_SOFT_RESET;
    for (;;)
        ;
}

/*
 * Write back the D-cache, invalidate the I-cache and jump in M-mode with
 * interrupts disabled (mstatus.MIE = 0 and mie = 0 since reset, see
 * start.S); a0 = mhartid (0), a1 = 0. Never returns.
 */
static void __attribute__((noreturn)) boot_image(uint32_t entry)
{
    uart_puts("Jumping to ");
    uart_puthex(entry);
    uart_puts("\n");
    uart_flush_tx();

    csr_write(mie, 0);
    csr_write(mstatus, 0);
    sync_icache();

    register uint32_t a0 __asm__("a0") = csr_read(mhartid);
    register uint32_t a1 __asm__("a1") = 0;
    __asm__ volatile ("jr %2" :: "r"(a0), "r"(a1), "r"(entry) : "memory");
    __builtin_unreachable();
}

/* ------------------------------------------------------------------ */
/* Boot from the QSPI configuration flash (sw[0] = 1 or menu 'f')      */
/* ------------------------------------------------------------------ */
void flash_progress(void)
{
    uart_putc('.');
    led_toggle(LED_ACT);
}

/* Returns only on failure, the UART loader then takes over */
static void boot_from_flash(void)
{
    uint32_t entry;

    led_set(LED_RX);
    led_clr(LED_ERR);
    const char *bad = flash_boot_load(&entry);
    led_clr(LED_RX | LED_ACT);
    if (!bad)
        boot_image(entry);

    led_set(LED_ERR);
    uart_puts("QSPI boot failed: ");
    uart_puts(bad);
    uart_puts(", falling back to UART\n");
}

/* ------------------------------------------------------------------ */
/* Image reception; called once the magic of the first frame has been  */
/* seen. Returns only on failure (the reply has already been sent).    */
/* ------------------------------------------------------------------ */

/* Receive one frame whose magic has already been consumed. Returns 0
 * with *h filled in after "OK" and the segment line have been sent,
 * -1 after an error reply. */
static int receive_frame(uint32_t seg, struct image_hdr *h)
{
    uint8_t hdr[LOADER_HDR_SIZE];
    int c;

    hdr[0] = (uint8_t)(LOADER_MAGIC);
    hdr[1] = (uint8_t)(LOADER_MAGIC >> 8);
    hdr[2] = (uint8_t)(LOADER_MAGIC >> 16);
    hdr[3] = (uint8_t)(LOADER_MAGIC >> 24);

    for (uint32_t i = 4; i < LOADER_HDR_SIZE; i++) {
        c = uart_getc_timeout(LOADER_TIMEOUT);
        if (c < 0) {
            reject(rx_error_reason(c));
            return -1;
        }
        hdr[i] = (uint8_t)c;
    }

    /* The magic is always correct here, so the possible reasons are
     * hdr-crc, size, range and entry, checked in this order */
    const char *bad = image_parse_header(hdr, h);
    if (bad) {
        reject(bad);
        return -1;
    }

    /* Header accepted */
    uart_putc('K');

    volatile uint8_t *dst = (volatile uint8_t *)h->load_addr;
    const uint32_t size = h->size;
    uint32_t state = 0xffffffffu;
    uint32_t block = 0;

    for (uint32_t n = 0; n < size; n++) {
        c = uart_getc_timeout(LOADER_TIMEOUT);
        if (c < 0) {
            reject(rx_error_reason(c));
            return -1;
        }
        dst[n] = (uint8_t)c;
        state = crc32_step(state, (uint8_t)c);
        if (++block == LOADER_BLOCK) {
            block = 0;
            uart_putc('.');
            led_toggle(LED_ACT);
        }
    }

    if (~state != h->crc_payload) {
        uart_puts("CRC ERR\n");
        led_set(LED_ERR);
        led_clr(LED_RX);
        return -1;
    }

    uart_puts("OK\nUART: segment ");
    uart_putdec(seg);
    uart_puts(": ");
    uart_puthex(h->load_addr);
    uart_puts(" + ");
    uart_putdec(size);
    uart_puts(" B, crc ");
    uart_puthex(h->crc_payload);
    uart_puts(h->entry == IMAGE_ENTRY_CONTINUE ? ", more follow\n" : ", last\n");
    return 0;
}

static void receive_image(void)
{
    struct image_hdr h;

    led_set(LED_RX);
    led_clr(LED_ERR);

    for (uint32_t seg = 1u; ; seg++) {
        if (receive_frame(seg, &h) != 0)
            return;
        if (h.entry != IMAGE_ENTRY_CONTINUE)
            break;

        /* The next frame must follow at once: its magic is the next
         * four bytes, each within LOADER_TIMEOUT */
        uint32_t window = 0;
        for (uint32_t i = 0; i < 4u; i++) {
            int c = uart_getc_timeout(LOADER_TIMEOUT);
            if (c < 0) {
                reject(rx_error_reason(c));
                return;
            }
            window = (window >> 8) | ((uint32_t)c << 24);
        }
        if (window != LOADER_MAGIC) {
            reject("magic");
            return;
        }
    }

    led_clr(LED_RX | LED_ACT);
    boot_image(h.entry);
}

/* ------------------------------------------------------------------ */
/* Main                                                                */
/* ------------------------------------------------------------------ */
int main(void)
{
    led_state = 0;
    led_write();                /* LEDs off, soft reset request cleared */

    uart_init();
    crc32_init();
    print_banner();

    if (memtest_run(DDR_BASE, MEMTEST_SIZE) != 0)
        led_set(LED_ERR);

    /* Boot source: sw[0] = 1 -> QSPI flash first, UART on failure */
    if (PIO_IN_DATA & SW_BOOT_QSPI) {
        uart_puts("sw[0]=1: boot from QSPI flash\n");
        boot_from_flash();
    }

    print_prompt();

    uint32_t window = 0;
    for (;;) {
        uint8_t b = uart_getc();

        window = (window >> 8) | ((uint32_t)b << 24);
        if (window == LOADER_MAGIC) {
            window = 0;
            receive_image();
            /* failed: drop leftovers of the frame, then prompt again */
            uart_drain_rx(LOADER_DRAIN_QUIET);
            print_prompt();
            continue;
        }
        /* RX errors only matter while a magic is being matched; forget
         * errors caused by noise/garbage while idle */
        if (magic_prefix_len(window) == 0)
            uart_clear_errors();

        switch (b) {
        case 'm':
            if (memtest_full() != 0)
                led_set(LED_ERR);
            else
                led_clr(LED_ERR);
            break;
        case 'r':
            soc_reset();
        case 'h':
            print_help();
            break;
        case 'f':
            boot_from_flash();
            print_prompt();
            break;
        case 'q':
            flash_diag();
            print_prompt();
            break;
        case '?':
            print_prompt();
            break;
        default:
            break;
        }
    }
}
