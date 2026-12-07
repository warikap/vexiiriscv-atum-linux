#!/usr/bin/env python3
"""Convert a flat little-endian binary into on-chip memory init files.

  --hex FILE   Intel HEX for intel_onchip_memory with a 32-bit data width:
               one record of 4 data bytes per word, record address = word
               address (not byte address), data bytes most significant
               first, ":00000001FF" end record. 8192 words fit in the
               16-bit record address; the only extended address record is
               the leading ":020000020000FC". The output is identical to
               'niosv/bin/elf2hex -b 0 -e 0x7fff -w 32 -r 4' of Quartus Pro
               26.3 (checked for E2.1).
  --mem FILE   one 32-bit hex word per line, preceded by "@00000000"
               (accepted by $readmemh)

The image is zero padded to --words 32-bit words (default 8192 = 32 KiB).
Word N holds bytes 4N..4N+3, byte 4N in bits [7:0] (Avalon byte lane 0,
RISC-V little-endian). --max-image fails when the binary itself (code +
rodata) is larger than the given number of bytes.
"""
import argparse
import struct
import sys


def ihex_record(addr, rtype, data):
    rec = bytes([len(data), (addr >> 8) & 0xff, addr & 0xff, rtype]) + data
    csum = (-sum(rec)) & 0xff
    return ":" + rec.hex().upper() + f"{csum:02X}\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("bin")
    ap.add_argument("--words", type=int, default=8192)
    ap.add_argument("--max-image", type=int,
                    help="maximum binary size in bytes")
    ap.add_argument("--hex")
    ap.add_argument("--mem")
    args = ap.parse_args()

    if args.words > 0x10000:
        sys.exit("error: more than 65536 words need extended address records")
    data = open(args.bin, "rb").read()
    limit = args.words * 4
    if args.max_image is not None and len(data) > args.max_image:
        sys.exit(f"error: {args.bin} is {len(data)} bytes, limit {args.max_image}")
    if len(data) > limit:
        sys.exit(f"error: {args.bin} is {len(data)} bytes, memory holds {limit}")
    data += b"\0" * (limit - len(data))
    words = struct.unpack(f"<{args.words}I", data)

    if args.hex:
        with open(args.hex, "w") as f:
            # Extended segment address 0, as written by the Nios V elf2hex
            f.write(ihex_record(0, 0x02, b"\0\0"))
            for addr, w in enumerate(words):
                f.write(ihex_record(addr, 0x00, struct.pack(">I", w)))
            f.write(ihex_record(0, 0x01, b""))

    if args.mem:
        with open(args.mem, "w") as f:
            f.write("@00000000\n")
            for w in words:
                f.write(f"{w:08x}\n")


if __name__ == "__main__":
    main()
