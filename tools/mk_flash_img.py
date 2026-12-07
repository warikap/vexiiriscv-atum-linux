#!/usr/bin/env python3
"""Build the boot image for the QSPI configuration flash of the Atum A3 Nano.

The flash image is the sequence of UART loader frames (24-byte header +
payload each, every frame starting at a 4-byte boundary; hw/bootrom/image.h),
byte-identical to 'tools/uart_load.py --dry-run OUT IMAGE' with the same
options. The boot ROM reads it from flash offset 0x00400000 when sw[0] = 1
(or with the menu command 'f'), through the SDM mailbox (hw/bootrom/
flashboot.c), loads every frame to its load address, checks the CRCs and
jumps to the entry of the last frame. On any error it falls back to the
UART loader.

Flash layout (MT25QU128, 16 MB): FPGA bitstream from 0x00200000 (about
1.1 MB), boot image from 0x00400000 to the end (12 MB).

Usage:
  tools/mk_flash_img.py [-o OUT] [IMAGE] [--addr A] [--entry E]
                        [--gap N] [--single] [--include-bss]
  IMAGE  ELF or raw binary (default: the Yocto OpenSBI fw_payload.elf,
         build/tmp/deploy/images/atum-vexii/fw_payload.elf: one frame for
         OpenSBI at 0x80000000 and one for the Linux payload at 0x80400000,
         entry 0x80000000). The options are those of uart_load.py.
  OUT    default build/flash/flash-img.bin in the repository

Additionally to the uart_load.py checks every load address must be word
aligned (the ROM reads the flash in 32-bit words straight to the SDRAM)
and the image must fit in the 12 MB above 0x00400000. The written file is
read back and walked like the ROM does (magic, header crc, payload crc,
last frame) before success is reported.

Then put bitstream + image into a .jic and program the flash (targets of
hw/common/quartus.mk; FLASH_IMG must be an absolute path):
  make -C hw/AtumVexii jic   FLASH_IMG=<abs OUT> FLASH_IMG_OFFSET=0x00400000
  make -C hw/AtumVexii flash FLASH_IMG=<abs OUT> FLASH_IMG_OFFSET=0x00400000
"""
import argparse
import os
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
TOP = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import uart_load as ul  # noqa: E402  (same directory, frame format)

FLASH_SIZE = 16 * 1024 * 1024
FLASH_IMG_OFFSET = 0x00400000
DEFAULT_IMAGE = os.path.join(TOP, "build/tmp/deploy/images/atum-vexii/fw_payload.elf")
DEFAULT_OUT = os.path.join(TOP, "build/flash/flash-img.bin")


def build(data, args):
    """Return (frames, kind) exactly like uart_load.py main()."""
    if data[:4] == b"\x7fELF":
        segs, entry = ul.parse_elf(data, args.include_bss)
        gap = (1 << 32) if args.single else args.gap
        segs = ul.merge_segments(segs, gap)
        kind = "ELF"
    else:
        segs, entry = [(args.addr, data)], args.addr
        kind = "bin"
    if args.entry is not None:
        entry = args.entry
    frames = ul.make_frames(segs, entry)
    ul.check_frames(frames)
    for addr, _p, _e in frames:
        if addr & 3:
            raise ul.LoadError(f"load address 0x{addr:08x} is not word "
                               f"aligned (the QSPI boot path needs it)")
    return frames, kind


def walk(img, base=FLASH_IMG_OFFSET):
    """Walk the image like hw/bootrom/flashboot.c (flash_boot_load) with
    the image placed at flash offset 'base'. Returns [(flash offset, load,
    size, entry)] or raises LoadError."""
    out = []
    off = 0
    while True:
        if base + off > FLASH_SIZE - ul.HDR_SIZE or off + ul.HDR_SIZE > len(img):
            raise ul.LoadError(f"no last segment (image end at 0x{off:x})")
        hdr = img[off:off + ul.HDR_SIZE]
        magic, load, size, entry, crc_pl, crc_hdr = struct.unpack(ul.HDR_FMT, hdr)
        if magic != ul.MAGIC:
            raise ul.LoadError(f"bad magic 0x{magic:08x} at 0x{off:x}")
        if zlib.crc32(hdr[:20]) & 0xFFFFFFFF != crc_hdr:
            raise ul.LoadError(f"header crc at 0x{off:x}")
        ul.check_range(load, size, entry)
        if load & 3:
            raise ul.LoadError(f"load 0x{load:08x} not word aligned")
        if size > FLASH_SIZE - ul.HDR_SIZE - (base + off):
            raise ul.LoadError("size beyond the flash end")
        body = img[off + ul.HDR_SIZE:off + ul.HDR_SIZE + size]
        if len(body) != size or zlib.crc32(body) & 0xFFFFFFFF != crc_pl:
            raise ul.LoadError(f"payload crc of the frame at 0x{off:x}")
        out.append((base + off, load, size, entry))
        if entry != ul.ENTRY_CONTINUE:
            return out
        off = (off + ul.HDR_SIZE + size + ul.FLASH_ALIGN - 1) & ~(ul.FLASH_ALIGN - 1)


def main(argv=None):
    ap = argparse.ArgumentParser(
        description="Build the QSPI flash boot image (UART loader frames).")
    ap.add_argument("file", nargs="?", default=DEFAULT_IMAGE,
                    help="ELF or raw binary (default: Yocto fw_payload.elf)")
    ap.add_argument("-o", "--out", default=DEFAULT_OUT,
                    help="output file (default: build/flash/flash-img.bin)")
    ap.add_argument("--addr", type=ul.auto_int, default=ul.DDR_BASE,
                    help="load address of a raw binary (default 0x80000000)")
    ap.add_argument("--entry", type=ul.auto_int,
                    help="entry point (default: ELF entry / --addr)")
    ap.add_argument("--include-bss", action="store_true",
                    help="also store the zero-filled tail of PT_LOAD segments")
    ap.add_argument("--gap", type=ul.auto_int, default=ul.GAP_DEFAULT,
                    help="merge ELF segments closer than this (default 64 KB)")
    ap.add_argument("--single", action="store_true",
                    help="merge everything into one frame")
    args = ap.parse_args(argv)

    try:
        data = open(args.file, "rb").read()
    except OSError as e:
        sys.exit(f"mk_flash_img: {e}")
    try:
        frames, kind = build(data, args)
        img, _offs = ul.flash_image(frames)
        room = FLASH_SIZE - FLASH_IMG_OFFSET
        if len(img) > room:
            raise ul.LoadError(f"image {len(img)} B does not fit in the "
                               f"{room} B between 0x{FLASH_IMG_OFFSET:08x} "
                               f"and the end of the 16 MB flash")
        out = os.path.abspath(args.out)
        os.makedirs(os.path.dirname(out), exist_ok=True)
        with open(out, "wb") as f:
            f.write(img)
        segs = walk(open(out, "rb").read())
    except ul.LoadError as e:
        sys.exit(f"mk_flash_img: {e}")

    total = sum(s for _o, _l, s, _e in segs)
    print(f"mk_flash_img: {args.file} ({kind}), {len(segs)} segment(s), "
          f"{total} B payload, entry 0x{segs[-1][3]:08x}")
    for i, (off, load, size, entry) in enumerate(segs):
        what = "more follow" if entry == ul.ENTRY_CONTINUE else "last"
        print(f"mk_flash_img:   segment {i + 1}: flash 0x{off:08x} "
              f"load 0x{load:08x} size {size} ({what})")
    end = FLASH_IMG_OFFSET + len(img)
    print(f"mk_flash_img: {out}: {len(img)} B ({len(img) / 1048576:.2f} MB), "
          f"flash 0x{FLASH_IMG_OFFSET:08x}..0x{end - 1:08x}, "
          f"{room_pct(len(img)):.1f} % of the 12 MB area")
    print("program it with:")
    print(f"  make -C {TOP}/hw/AtumVexii jic flash FLASH_IMG={out} "
          f"FLASH_IMG_OFFSET=0x{FLASH_IMG_OFFSET:08x}")
    return 0


def room_pct(n):
    return 100.0 * n / (FLASH_SIZE - FLASH_IMG_OFFSET)


if __name__ == "__main__":
    sys.exit(main())
