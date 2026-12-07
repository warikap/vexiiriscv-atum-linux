/*
 * Terasic Atum A3 Nano (Agilex 3) VexiiRiscv SoC: memory map, peripheral
 * registers and cache maintenance helpers.
 */
#ifndef PLATFORM_H
#define PLATFORM_H

#include <stdint.h>

/* ------------------------------------------------------------------ */
/* Memory map                                                          */
/* ------------------------------------------------------------------ */
/* Boot ROM: intel_onchip_memory (Avalon-MM, 32-bit) on pBus, uncached,
 * executable. It must be configured as a WRITABLE RAM initialised from
 * bootrom.hex: besides code and rodata it holds .bss and the stack (last
 * 4 KiB), see bootrom.ld. */
#define BOOTROM_BASE        0x00000000u
#define BOOTROM_SIZE        (32u * 1024u)

/* SDR SDRAM IS42VM32160G-6 (altera_avalon_new_sdram_controller) on mBus,
 * cached by the write-back L1 D-cache */
#define DDR_BASE            0x80000000u
#define DDR_SIZE            (64u * 1024u * 1024u)
#define DDR_END             (DDR_BASE + DDR_SIZE)      /* exclusive: 0x84000000 */

/* The last 4 KiB of the SDRAM hold the ROM CRC-32 tables (crc32.c). Data
 * accesses to the on-chip ROM/RAM go over the uncached pBus (one bus
 * round trip per load), while the SDRAM is cached by the D$, so the
 * tables are much faster there. Images must end below ROM_DDR_TABLES
 * (checked by image_parse_header and tools/uart_load.py); the area is
 * free for the loaded program after the jump. */
#define ROM_DDR_RESERVE     (4u * 1024u)
#define ROM_DDR_TABLES      (DDR_END - ROM_DDR_RESERVE)    /* 0x83FFF000 */
#define IMAGE_DDR_END       ROM_DDR_TABLES                 /* exclusive */

#define UART_BASE           0x92000000u     /* altera_16550_uart */
#define PIO_IN_BASE         0x94000000u     /* altera_avalon_pio, input  */
#define PIO_OUT_BASE        0x94010000u     /* altera_avalon_pio, output */
#define MBOX_CLIENT_BASE    0x96000000u     /* intel_mailbox_client (SDM) */

/* Inside the VexiiRiscv IP (not used by the ROM, listed for reference) */
#define CLINT_BASE          0xF0010000u
#define PLIC_BASE           0xF0C00000u

/* System clock: CPU, buses, SDRAM controller and peripherals share one
 * clock (also the mcycle and mtime rate and the UART baud clock). Set by
 * the Makefile (CPU_HZ): 133.33 MHz by default, 125 MHz fallback variant,
 * later 166.67 MHz. */
#ifndef CPU_HZ
#define CPU_HZ              133333333u
#endif

/* ------------------------------------------------------------------ */
/* altera_16550_uart                                                   */
/*   The 16550 registers start at UART_BASE (no extra offset) and are  */
/*   spaced 4 bytes apart (Avalon-MM 32-bit, byte addressing, data in  */
/*   bits [7:0]); reg-shift = 2, reg-io-width = 4 in the Linux DTS.    */
/*   The baud generator runs from the Avalon clock = CPU_HZ.           */
/* ------------------------------------------------------------------ */
#define UART_REG_OFFSET     0x0u
#define UART_REG_SHIFT      2u
#define UART_REGS           (UART_BASE + UART_REG_OFFSET)

#ifndef UART_BAUD
#define UART_BAUD           921600u
#endif

/* Divisor latch = round(CPU_HZ / (16 * UART_BAUD)):
 *   133.33 MHz, 921600 bd -> 9,  925926 bd (+0.47 %)  default
 *   125.00 MHz, 460800 bd -> 17, 459559 bd (-0.27 %)  fallback image
 *   166.67 MHz, 921600 bd -> 11, 946970 bd (+2.75 %)  rejected below:
 *                           166.67 MHz needs another rate or clock
 *   (115200 bd: 72 / 68 / 90) */
#define UART_DIVISOR        ((CPU_HZ + 8u * UART_BAUD) / (16u * UART_BAUD))
#define UART_BAUD_ACTUAL    (CPU_HZ / (16u * UART_DIVISOR))

_Static_assert(UART_DIVISOR >= 1u && UART_DIVISOR <= 0xffffu,
               "UART divisor out of the 16-bit range");
/* Keep the actual rate within 2 % of UART_BAUD */
_Static_assert((unsigned long long)UART_BAUD * 16u * UART_DIVISOR * 50u
                   <= (unsigned long long)CPU_HZ * 51u &&
               (unsigned long long)UART_BAUD * 16u * UART_DIVISOR * 50u
                   >= (unsigned long long)CPU_HZ * 49u,
               "UART baud error above 2 % for this CPU_HZ / UART_BAUD");

/* ------------------------------------------------------------------ */
/* altera_avalon_pio (two instances, data register at +0x0)            */
/*   PIO_IN  (input only):  bit 0..1 = SW[1:0], bit 2 = KEY[1]         */
/*           (KEY is active low on the board; the value is passed as   */
/*           wired by the top level)                                   */
/*   PIO_OUT (output only): bits [2:0] = LED[3:1], positive logic (the  */
/*           top level inverts for the active-low LEDs);               */
/*           bit 3 = SoC soft reset request (1 = reset)                */
/* The output PIO data register is write-only in practice (an output-  */
/* only altera_avalon_pio has no defined read value), so the ROM keeps */
/* a shadow copy. LED0 is driven by hardware.                          */
/* ------------------------------------------------------------------ */
#define PIO_IN_DATA         (*(volatile uint32_t *)(PIO_IN_BASE + 0x0))
#define PIO_OUT_DATA        (*(volatile uint32_t *)(PIO_OUT_BASE + 0x0))

#define PIO_IN_SW0          (1u << 0)
#define PIO_IN_SW1          (1u << 1)
#define PIO_IN_KEY1         (1u << 2)

#define LED_RX              (1u << 0)   /* LED1: image reception active  */
#define LED_ACT             (1u << 1)   /* LED2: toggles per block       */
#define LED_ERR             (1u << 2)   /* LED3: error                   */
#define LED_MASK            (LED_RX | LED_ACT | LED_ERR)
#define PIO_OUT_SOFT_RESET  (1u << 3)   /* SoC soft reset (syscon-reboot) */

/* sw[0] = 1: boot from the QSPI configuration flash (through the SDM
 * mailbox, flashboot.c); on any error, or with sw[0] = 0, the ROM waits
 * for an image on the UART */
#define SW_BOOT_QSPI        PIO_IN_SW0

/* start.S: guarded 32-bit load. Returns 0 and stores the word in *val,
 * or -1 when the load raised an access fault (AXI SLVERR/DECERR) */
int probe_read32(uint32_t addr, uint32_t *val);

/* ------------------------------------------------------------------ */
/* CSR access                                                          */
/* ------------------------------------------------------------------ */
#define csr_read(csr)                                            \
    ({ uint32_t __v;                                             \
       __asm__ volatile ("csrr %0, " #csr : "=r"(__v));          \
       __v; })

#define csr_write(csr, val)                                      \
    __asm__ volatile ("csrw " #csr ", %0" :: "r"((uint32_t)(val)) : "memory")

/* Cycle counter (low 32 bits of mcycle, CPU_HZ rate) */
static inline uint32_t rdcycle(void)
{
    uint32_t v;
    __asm__ volatile ("rdcycle %0" : "=r"(v));
    return v;
}

/* Full 64-bit mcycle (the low half wraps after 32.2 s at 133.33 MHz) */
static inline uint64_t rdcycle64(void)
{
    uint32_t hi, lo, hi2;

    do {
        hi  = csr_read(mcycleh);
        lo  = csr_read(mcycle);
        hi2 = csr_read(mcycleh);
    } while (hi != hi2);
    return ((uint64_t)hi << 32) | lo;
}

/* ------------------------------------------------------------------ */
/* Cache maintenance                                                   */
/*                                                                     */
/* VexiiRiscv L1 (hw/ip/vexii/gen.args): I$ and D$ 8 KiB each, 2 ways  */
/* x 64 sets x 64 B lines, PLRU replacement (true LRU for 2 ways), D$  */
/* write-back, no coherency, no L2. Without coherency fence.i writes   */
/* back the whole D$ and then invalidates the I$, so 'fence; fence.i'  */
/* is both necessary and sufficient before executing code that was     */
/* written through the D$. fence.i does NOT invalidate the D$: lines   */
/* stay valid (clean).                                                 */
/* ------------------------------------------------------------------ */
#define DCACHE_SIZE         (8u * 1024u)
#define DCACHE_WAYS         2u
#define DCACHE_LINE         64u

/* Write back the D$ and invalidate the I$ */
static inline void sync_icache(void)
{
    __asm__ volatile ("fence\n\tfence.i" ::: "memory");
}

#endif /* PLATFORM_H */
