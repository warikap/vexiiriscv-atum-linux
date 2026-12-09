# Host tools

| Tool | Purpose |
|---|---|
| `uart_load.py` | Load an image (ELF or raw) into the SDRAM through the boot ROM UART loader; `--dry-run OUT` writes the frames to a file instead |
| `mk_flash_img.py` | Build the QSPI flash boot image (the same frames as `uart_load.py --dry-run`) and check it |

## Boot image format (UART and QSPI flash)

An image is a sequence of frames (`hw/bootrom/image.h`), every word
little-endian:

| Offset | Field | Meaning |
|---|---|---|
| 0 | magic | `0x4C565242` (`BRVL` in memory) |
| 4 | load_addr | destination in the SDRAM, `0x80000000` ... below `0x83FFF000` (the last 4 KB hold the ROM CRC tables); word aligned for the flash |
| 8 | size | payload bytes (> 0) |
| 12 | entry | jump address (last frame), `0xFFFFFFFF` = more frames follow |
| 16 | crc_payload | zlib crc32 of the payload |
| 20 | crc_header | zlib crc32 of the 20 bytes above |
| 24 | payload | `size` bytes |

In the flash every frame starts at the next 4-byte boundary after the
previous payload (zero padding). For the Yocto `fw_payload.elf` there are
two frames: the Linux payload at `0x80400000` (about 5.5 MB) and OpenSBI at
`0x80000000` (last, entry `0x80000000`).

## QSPI flash boot

Flash (MT25QU128, 16 MB, reachable only through the SDM): FPGA bitstream
from `0x00200000`, boot image from `0x00400000` (12 MB available). The ROM
talks to the SDM through the Mailbox Client IP at `0x9600_0000`
(`hw/bootrom/mbox.{h,c}`): `QSPI_OPEN` (0x32), `QSPI_SET_CS` (0x34, arg 0),
`QSPI_READ` (0x3A, byte offset + word count, 1024 words per command by
default, `QSPI_CHUNK_WORDS`; once 256 words per command when the first
large read fails), `QSPI_CLOSE` (0x33). Each command has a 2 s timeout;
`QSPI_CLOSE` is always sent once `QSPI_OPEN` was. Every error
(no mailbox, SDM error code, timeout, bad magic or crc) is printed and the
ROM falls back to the UART loader.

Boot source: `SW[0] = 1` at reset boots from the flash, `SW[0] = 0` waits
for the UART. ROM menu: `f` boots from the flash now, `q` runs the flash
diagnostic (mailbox status, OPEN/SET_CS, `READ_DEVICE_REG` 0x9F / 0xAF,
hexdump of the first 64 B at `0x00400000` and at `0x00200000`, 256 KB read
throughput, CLOSE).

Steps:

```sh
kas build atum-vexii.yml                       # fw_payload.elf
tools/mk_flash_img.py                          # -> build/flash/flash-img.bin
make -C hw/AtumVexii jic   FLASH_IMG=$PWD/build/flash/flash-img.bin FLASH_IMG_OFFSET=0x00400000
make -C hw/AtumVexii flash FLASH_IMG=$PWD/build/flash/flash-img.bin FLASH_IMG_OFFSET=0x00400000
```

`FLASH_IMG_OFFSET` defaults to `0x00400000` in `hw/common/quartus.mk`; the
ROM reads only that offset (`FLASH_IMG_OFFSET` in
`hw/bootrom/flashboot.h`). Another image (e.g. a bare-metal test program):
`tools/mk_flash_img.py -o OUT prog.elf` or `tools/mk_flash_img.py -o OUT
--addr 0x80000000 prog.bin`.

Expected console output with `SW[0] = 1` (numbers depend on the image and
the SDM):

```
sw[0]=1: boot from QSPI flash
QSPI: boot image at flash offset 0x00400000, 1024 words per READ
QSPI: OPEN response 0x09000000, code 0x00000000
QSPI: OPEN + SET_CS in 0 ms
QSPI: segment 1 at 0x00400000: magic 0x4c565242
QSPI:   load 0x80400000 size 5514008 entry 0xffffffff (more follow)
.....................
QSPI: segment 1 crc 0x6442f2b6 OK
QSPI: segment 2 at 0x00942330: magic 0x4c565242
QSPI:   load 0x80000000 size 267392 entry 0x80000000 (last)
.
QSPI: segment 2 crc 0xa3179409 OK
QSPI: 5781400 B in <ms> ms (<KB/s> KB/s), 2 segments, 1024 words per READ
Jumping to 0x80000000
```

A magic of `0x326a4a42` (bit-reversed bytes) or `0x4252564c` (byte-swapped
words) is reported as such: the flash data was written with another bit or
byte order than the ROM reads.
