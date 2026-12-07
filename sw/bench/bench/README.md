# Bare-metal benchmarks: Dhrystone 2.1 and CoreMark

Bare-metal Dhrystone and CoreMark images for RISC-V soft cores, linked for
cached memory at 0x80000000, loaded by the boot ROM of the SoC over the
UART and run in M-mode with interrupts disabled. The board and core
specific part is a small platform description in `boards/<board>/<core>/`
(see [../boards/README.md](../boards/README.md)):

| PLATFORM | Directory | Core | CPU clock | Console | Cycle counter |
|---|---|---|---|---|---|
| `vexii` | `boards/arty-a7-35/vexiiriscv` | VexiiRiscv | 81 250 000 Hz | AXI UART16550 @ 0x92001000 (divisor set by the ROM) | `mcycle`/`mcycleh` |
| `brisv` | `boards/arty-a7-35/biriscv` | biRISC-V | 40 625 000 Hz | AXI UART-Lite @ 0x92000000 (fixed rate) | `cycle` (0xC00) + 0xC81 |

Both Arty A7-35 platforms run their console at 500000 bd (507812 bd
actual on VexiiRiscv).

## Build

    make -C bench both                            # both Arty platforms
    make -C bench PLATFORM=brisv                  # one platform (default vexii)
    make -C bench PLATFORM=arty-a7-35/vexiiriscv  # same as PLATFORM=vexii

Requires `riscv64-unknown-elf-gcc` 13.2 (multilib `rv32im/ilp32`, e.g. the
Debian/Ubuntu package `gcc-riscv64-unknown-elf`), git, curl and python3.
The first build fetches the pinned upstream sources into
`bench/upstream/` (ignored by git); nothing of the benchmarks themselves
is stored in this repository:

- CoreMark: `github.com/eembc/coremark` at
  `9d07b05523c16754a214a40224018a4ee908e091` (the last commit whose
  `coremark.md5` matches the core files; checked by the fetch). Core files
  are not modified; the port is `coremark/core_portme.{c,h}` plus
  `patches/coremark/0001-*.patch` (only `barebones/ee_printf.c`: its stub
  `uart_send_char()` with `#error` becomes a declaration). Licence: Apache
  2.0 for the code, plus the EEMBC CoreMark acceptable use agreement for
  the CoreMark name (`upstream/coremark/LICENSE.md`).
- Dhrystone 2.1 (C), Reinhold P. Weicker: the netlib shell archive
  `https://www.netlib.org/benchmark/dhry-c` (sha256 checked), unpacked by
  `scripts/unshar_dhry.py` without running it. Public distribution without
  an explicit licence (the usual source of Dhrystone 2.1). `dhry_1.c`,
  `dhry_2.c` and `dhry.h` are used unmodified; the glue is
  `dhrystone/dhry_port.c` plus replacement `<stdio.h>`, `<sys/types.h>`,
  `<sys/times.h>` in `dhrystone/include/`.

## Images (`build/<platform>/`)

| Image | Benchmark flags | Notes |
|---|---|---|
| `dhrystone.elf` | `-O2 -fno-inline -march=rv32im_zicsr -mabi=ilp32` | standard: Weicker's ground rules forbid procedure merging; `dhry_1.c` and `dhry_2.c` are compiled separately, no LTO |
| `dhrystone_inline.elf` | `-O2 -march=rv32im_zicsr -mabi=ilp32` | GCC inlines `Proc_*`/`Func_*` inside each file (not rule compliant, for comparison) |
| `dhrystone_o3.elf` | `-O3 -fno-inline ...` | optional |
| `coremark.elf` | `-O2 -march=rv32im_zicsr -mabi=ilp32` | standard |
| `coremark_o3.elf` | `-O3 -march=rv32im_zicsr -mabi=ilp32` | optional |

Plus `.bin` (raw image for 0x80000000), `.map` and `.frame` (the UART
frame from `tools/uart_load.py --dry-run`; every image is one frame). The
HAL and the small C library (`common/`: `memcpy`, `strcpy`, `strcmp`,
bump `malloc`, `printf`) are always built with `-O2 -ffreestanding
-fno-builtin`; `strcpy`/`strcmp` run inside the measured Dhrystone loop
(plain byte loops, the same code on every core). `make check-isa` verifies
that no ELF contains C, F/D or A instructions.

Run lengths (`DHRY_RUNS`, `CM_ITERATIONS` in `platform.mk`, overridable on
the make command line): vexii 3 000 000 runs / 3000 iterations, brisv
1 500 000 / 1500, i.e. at least 10 s up to 2.0 DMIPS/MHz and 3.5
CoreMark/MHz.

CoreMark settings: `TOTAL_DATA_SIZE=2000` (performance run), `SEED_METHOD
SEED_VOLATILE`, `MEM_METHOD MEM_STACK`, `HAS_FLOAT 0`, `ITERATIONS` fixed.
With `HAS_FLOAT 0` core_main.c prints no score; `portable_fini()` prints
it from the exact cycle count (and the `CoreMark 1.0 : ...` line when the
run is valid). The run is valid when core_main.c printed `Correct operation
validated` and no error line (it also flags runs below 10 s).

## Load and run

The boot ROM must be waiting on the UART (Arty A7-35: sw[0] = 0, i.e. no
QSPI boot).

VexiiRiscv ([vexiiriscv-arty-linux](https://github.com/warikap/vexiiriscv-arty-linux)):

    tools/uart_load.py --term bench/build/vexii/coremark.elf

biRISC-V ([biriscv-arty-linux](https://github.com/warikap/biriscv-arty-linux)): the same tool works; its ROM has
the same frame format, sync (`?`, prompt), `K`, 64 KB `.` flow control and
`OK`, but no segments, and the images are a single frame anyway
(`--single` makes that explicit):

    tools/uart_load.py --single --term bench/build/brisv/coremark.elf

The port is `$ARTY_UART` or `--port` (default `/dev/ttyUSB1`). Loading
takes about 0.6 s (25-35 KB at 500000 bd). Every program ends with one
line, then waits in a `wfi` loop (reset or reload to run again):

    BENCH: name=dhrystone platform=vexii variant=O2-noinline cycles=<n> iters=<runs> hz=81250000 secs=<s> result=<Dhrystones/s> dmips=<x> dmips_mhz=<x> valid=1 time_ok=1 flags="..."
    BENCH: name=coremark platform=brisv variant=O2 cycles=<n> iters=<n> hz=40625000 secs=<s> result=<CoreMark> cm_mhz=<x> valid=1 time_ok=1 flags="..."

`DMIPS = Dhrystones/s / 1757`, `DMIPS/MHz = runs * 1e6 / (cycles * 1757)`,
`CoreMark = iterations * hz / cycles`, `CoreMark/MHz = iterations * 1e6 /
cycles`. `valid=0` means wrong final values (Dhrystone) or a CoreMark
verdict other than "Correct operation validated"; `time_ok=0` means a run
shorter than 10 s. An unexpected trap prints `TRAP mcause=...` and
`BENCH: name=trap ... valid=0`.

The automated board run with all checks (3 runs, cycle spread, host
stopwatch) is `tools/bench_run.py`, see [METHODOLOGY.md](https://github.com/warikap/riscv-softcore-bench/blob/main/METHODOLOGY.md).
