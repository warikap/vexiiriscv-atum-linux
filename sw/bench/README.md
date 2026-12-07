# Dhrystone 2.1 and CoreMark on the Atum A3 Nano (VexiiRiscv)

Bare-metal benchmarks of the VexiiRiscv SoC of this repository, measured
with the methodology of riscv-softcore-bench (`METHODOLOGY.md` there:
GCC 13.2, `-O2 -march=rv32im_zicsr -mabi=ilp32`, Dhrystone `-fno-inline`,
3 runs after a reset, host stopwatch, cycle spread < 1 %).

## Source

Copied from [riscv-softcore-bench](https://github.com/warikap/riscv-softcore-bench) (published tree,
"Initial release" commit):

| Path here | Origin | Changed |
|---|---|---|
| `bench/` | `bench/` (Makefile, HAL, ports, patch, scripts) | no, byte-identical |
| `boards/README.md`, `boards/arty-a7-35/vexiiriscv/` | same paths | no (Arty reference platform, for comparison builds) |
| `LICENSE`, `LICENSES/` | same paths | no |
| `tools/bench_run.py` | `tools/bench_run.py` | adapted: Atum port and reset, CSV/JSON rows |
| `tools/uart_load.py` | symlink to `../../../tools/uart_load.py` (loader of this repository, same frame protocol) | - |
| `boards/atum-a3-nano/` | new | platform of this board |

Licence: BSD-3-Clause (`LICENSE`), except `bench/coremark/core_portme.*`
and `bench/patches/coremark/*` (Apache-2.0, SPDX lines in the files,
texts in `LICENSES/`). Dhrystone 2.1 and CoreMark are not stored here: the
first build fetches them at pinned versions into `bench/upstream/` (see
`bench/README.md`). CoreMark scores are not certified EEMBC results.

## Platform `atum-a3-nano/vexiiriscv` (name `atum`)

Differences from the Arty A7-35 VexiiRiscv platform (`vexii`), the only
ones in the images (same code size, the disassembly differs only in these
constants):

| | Arty A7-35 (`vexii`) | Atum A3 Nano (`atum`) |
|---|---|---|
| CPU clock, `CPU_HZ` | 81 250 000 | 133 333 336 (clock 50 MHz * 8 / 3 = 133 333 333.3 Hz; the HAL requires a multiple of 8, error 2e-8) |
| Console | AXI UART16550 at 0x92001000 | `altera_16550_uart` at 0x92000000, registers from +0, 4 bytes apart |
| Rate | 500000 bd (divisor 10) | 921600 bd (divisor 9, 925926 bd), set by the boot ROM |
| `DHRY_RUNS` / `CM_ITERATIONS` | 3 000 000 / 3000 | 5 000 000 / 5000 (>= 10 s up to 2.13 DMIPS/MHz and 3.75 CoreMark/MHz; about 14.9 s and 13.1 s at the Arty E2 scores 1.437 / 2.862) |
| Memory at 0x80000000 | DDR3 (MIG) | SDR SDRAM 64 MB |

Same: cycle counter `mcycle`/`mcycleh`, link address 0x80000000 (cached),
64 KiB heap and stack after the image, entry in M-mode from the boot ROM.

## Build

    make -C sw/bench            # Atum images: fetch, build, check-isa, frames, sizes
    make -C sw/bench both       # plus the Arty reference images (build/vexii/)
    make -C sw/bench sha256

Images in `sw/bench/bench/build/atum/`: `dhrystone`, `dhrystone_inline`,
`dhrystone_o3`, `coremark`, `coremark_o3` (`.elf`, `.bin`, `.map`,
`.frame`). The Arty images built here are byte-identical to the images
measured on the Arty A7-35 for riscv-softcore-bench.

## Run on the board

The FPGA must be configured with the SoC and the boot ROM must wait on the
UART (sw[0] = 0). One image by hand:

    tools/uart_load.py --term sw/bench/bench/build/atum/dhrystone.elf

All runs with checks (3 x standard, `--extra`: the informative variants
once):

    python3 sw/bench/tools/bench_run.py --extra --log bench-board.log \
        --json runs.json --csv board_runs.csv --rows-json board_runs.json

Port `$ATUM_UART`, else the second FT2232H interface of the on-board
USB-Blaster III, `/dev/serial/by-id/usb-TERASIC_Atum_A3_Nano_<serial>-if01-port0`
(often `/dev/ttyUSB1`; the `$ARTY_UART` default in `bench/README.md` is
the one of the Arty A7-35),
921600 bd. Opening the port does not reset this board (no DTR reset as on
the Arty), so every run starts with a SoC soft reset through the ROM
command `r`. After a run the program waits in `wfi` and the ROM no longer
answers; the next run then first reconfigures the FPGA over JTAG
(`--fallback pgm`, default `make -C hw/AtumVexii program`; `--sof FILE`
or `--pgm-cmd CMD` to choose) or asks for KEY[0] (`--fallback key`). After
every reset the ROM tests 1 MiB of SDRAM at 0x80000000 before its prompt;
the image is loaded after that test, so the test only overwrites the
previous image. Checks and output formats as in the reference
(`data/board_runs.csv` columns).
