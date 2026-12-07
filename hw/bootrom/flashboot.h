/*
 * Boot from the QSPI configuration flash through the SDM mailbox
 * (mbox.h), and the flash diagnostic of the ROM menu.
 *
 * Flash layout (MT25QU128, 16 MB): FPGA configuration bitstream from
 * 0x00200000 (about 1.1 MB), the boot image from FLASH_IMG_OFFSET =
 * 0x00400000 to the end of the flash (12 MB). The boot image is the
 * sequence of UART loader frames (image.h: 24-byte header + payload,
 * each frame starting at the next 4-byte boundary), written by
 * tools/mk_flash_img.py (= tools/uart_load.py --dry-run) and put into the
 * .jic by 'make -C hw/AtumVexii jic FLASH_IMG=... FLASH_IMG_OFFSET=...'.
 */
#ifndef FLASHBOOT_H
#define FLASHBOOT_H

#include <stdint.h>

#define FLASH_SIZE          (16u * 1024u * 1024u)
#define FLASH_IMG_OFFSET    0x00400000u
#define FLASH_BITSTREAM     0x00200000u     /* start of the FPGA bitstream */

/*
 * Load the image from the flash into the SDRAM: probe the mailbox,
 * QSPI_OPEN, QSPI_SET_CS(0), every frame (header checked like a UART
 * header, payload read in QSPI_CHUNK_WORDS commands straight to its load
 * address with the crc32 computed on the fly, crc verified; when the
 * first READ larger than QSPI_FALLBACK_WORDS fails, once more and from
 * then on with QSPI_FALLBACK_WORDS per READ), and
 * QSPI_CLOSE in every case once OPEN has been sent. Prints the progress,
 * the OPEN result, magic, sizes, load time and throughput.
 * Returns NULL with *entry set (last frame), else a short reason (the
 * details have already been printed).
 */
const char *flash_boot_load(uint32_t *entry);

/* ROM menu 'q': OPEN/SET_CS, flash ID registers, hexdump of the first
 * 64 B at FLASH_IMG_OFFSET and at FLASH_BITSTREAM, a 256 KB read
 * throughput test into the SDRAM (at DDR_BASE) with 128, 256, 512 and
 * 1024 words per READ (KB/s, us per READ, crc; a refused size is
 * reported and the next one tried), CLOSE */
void flash_diag(void);

/* Provided by main.c: called every FLASH_PROGRESS bytes of payload */
#define FLASH_PROGRESS      (256u * 1024u)
void flash_progress(void);

#endif /* FLASHBOOT_H */
