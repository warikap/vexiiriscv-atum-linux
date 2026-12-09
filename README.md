# VexiiRiscv + Linux on the Terasic Atum A3 Nano (Agilex 3)

A minimal Linux-capable RISC-V SoC on the Terasic Atum A3 Nano board
(Altera Agilex 3 `A3CZ135BB18AE7S`, 45 800 ALM, 64 MB SDR SDRAM, 16 MB
QSPI configuration flash), built with Quartus Prime Pro and Platform
Designer:

- **CPU:** [VexiiRiscv](https://github.com/SpinalHDL/VexiiRiscv) RV32IMA +
  Zicsr/Zifencei + S/U modes + MMU Sv32 (no C, F, D), generated to Verilog
  with `vexiiriscv.soc.litex.SocGen` (CLINT and PLIC inside) at a pinned
  SHA and wrapped as a Platform Designer component. Same core options as
  the Arty A7-35 project [vexiiriscv-arty-linux](https://github.com/warikap/vexiiriscv-arty-linux): 2-way 8 KiB L1 caches,
  BTB + gshare + RAS, 1.437 DMIPS/MHz and 2.862 CoreMark/MHz on the board.
- **Own SDR SDRAM controller:** [`sdr_ctrl`](hw/ip/sdr_ctrl/sdr_ctrl.v),
  one portable Verilog-2001 file without vendor primitives (command
  engine with an open row per bank and an Avalon-MM slave with pipelined
  linear bursts of up to 16 words), packaged as a Platform Designer
  component.
- **One clock domain:** the CPU, the buses, the SDR SDRAM controller and
  the peripherals all run on one IOPLL clock of **133.33 MHz**
  (50 MHz * 8 / 3); a second IOPLL output of the same frequency, phase
  shifted, only drives the SDRAM clock pin. A **125 MHz** build is kept
  as a fallback. The only other clock is the internal oscillator of the
  SDM mailbox fabric that Quartus adds for the flash access.
- **Boot chain:** on-chip boot ROM (QSPI flash or UART loader) ->
  upstream OpenSBI 1.4 (`generic` platform, `fw_payload` with a built-in
  device tree) -> Linux 6.6 with a bundled BusyBox initramfs (Yocto
  scarthgap, built with kas).
- **Boot from flash:** the boot ROM reads the Linux image from the QSPI
  configuration flash through the SDM mailbox (`intel_mailbox_client`) at
  about 1.6 MB/s.
- **Console:** `ttyS0` on `altera_16550_uart` at **921600 baud**, one
  rate from the first boot ROM line to the Linux login (460800 baud in
  the 125 MHz fallback).
- **No network** (the board has Ethernet, this version does not use it).

From power-on with `SW[0] = 1` to the login prompt takes about 7 s:
the FPGA configures itself from the flash, the boot ROM loads the 5.8 MB
image in 3.5 s, and Linux reaches the login prompt 3.1 s after the jump
to OpenSBI. Measured results (boot times, FPGA resources, timing,
benchmarks) are in [RESULTS.md](RESULTS.md). The comparison of CPU
performance with other soft cores and boards is in
[riscv-softcore-bench](https://github.com/warikap/riscv-softcore-bench).

## Block diagram

```
  CLOCK0_50 -> IOPLL -+- outclk0 133.33 MHz: CPU, buses, SDRAM controller, peripherals
                      +- outclk1 133.33 MHz, -6950 ps -> DDIO output -> DRAM_CLK pin

  +--------------------------------------+  AXI4 32-bit (mBus)
  | VexiiRiscv (vexii_axi)               |-----> PD interconnect (AXI4 -> Avalon)
  |  RV32IMA S/U Sv32, L1 I$/D$ 8 KiB    |         |
  |  CLINT 0xF001_0000, PLIC 0xF0C0_0000 |       SDR SDRAM controller
  +--------------------------------------+       (sdr_ctrl, Avalon-MM, bursts <= 16)
                  | AXI4-Lite (pBus)               |
                  |                              IS42VM32160G-6, 64 MB, x32
         PD interconnect (Avalon)
      +-----------+-----------+-----------+--------------+
      |           |           |           |              |
   boot ROM   16550 UART   PIO in      PIO out      Mailbox Client
   32 KiB     ttyS0        SW[1:0]     LED[3:1],    SDM -> QSPI flash
   (on-chip   PLIC 1       KEY[1]      bit 3 = SoC  MT25QU128, PLIC 3
    memory)   (level)                  soft reset   (SDM fabric, own clock)
```

`KEY[0]` resets the SoC, `LED[0]` blinks while the IOPLL runs. The soft
reset (bit 3 of the output PIO) resets the whole SoC (CPU, caches, SDRAM
controller, UART); Linux `reboot` uses it through OpenSBI `syscon-reboot`,
and the boot ROM command `r` too.

## Memory map

| Address | Size | Device | Bus | Interrupt |
|---|---|---|---|---|
| 0x0000_0000 | 32 KiB | Boot ROM (`intel_onchip_memory`, initialised from `hw/bootrom/bootrom.hex`, executable, not cached) | pBus | |
| 0x8000_0000 | 64 MiB | SDR SDRAM (ISSI IS42VM32160G-6, CL3, refresh 7.8 us), cached | mBus | |
| 0x9200_0000 | 64 KiB | `altera_16550_uart` (16550 registers from +0, 4 bytes apart) | pBus | PLIC 1, level |
| 0x9400_0000 | 64 KiB | `altera_avalon_pio` input: `SW[1:0]`, `KEY[1]` | pBus | |
| 0x9401_0000 | 64 KiB | `altera_avalon_pio` output: `LED[3:1]`, bit 3 = SoC soft reset | pBus | |
| 0x9600_0000 | 64 B | `intel_mailbox_client` (SDM: QSPI flash) | pBus | PLIC 3 |
| 0xF001_0000 | | CLINT (`mtime` at the system clock) | in the CPU | |
| 0xF0C0_0000 | | PLIC | in the CPU | |

Platform Designer interrupt n is PLIC source n + 1. The boot image places
OpenSBI at 0x8000_0000 and Linux at 0x8040_0000; the last 4 KiB of the
SDRAM (0x83FF_F000) hold the CRC tables of the boot ROM while it loads.

Boot ROM: `SW[0] = 1` at reset boots from the QSPI flash (image at flash
offset 0x400000), `SW[0] = 0` waits for an image on the UART. Commands at
the prompt: `f` boot from the flash, `q` flash diagnostic, `m` full SDRAM
test, `r` SoC reset, `h` help. Every flash error falls back to the UART
loader. The boot image format is described in `tools/README.md`.

## Requirements

- Quartus Prime Pro 26.3 with Agilex 3 support (no paid licence is needed
  for the `A3CZ135BB18AE7S`). The Makefiles look for it in
  `$HOME/altera_pro/26.3/quartus`; set `QUARTUS_ROOTDIR` for another
  location.
- JDK 21 and sbt, only to regenerate the CPU netlist (`make -C hw/ip/vexii
  fetch gen`); the generated netlist is committed.
- `riscv64-unknown-elf-gcc` (e.g. the Debian/Ubuntu package
  `gcc-riscv64-unknown-elf`) for the boot ROM, the standalone OpenSBI and
  the benchmarks.
- `dtc` (device-tree-compiler), Python 3 with pyserial, Verilator >= 5.0
  for the simulation.
- [kas](https://kas.readthedocs.io/) and the usual Yocto host packages for
  Linux (on Ubuntu 24.04 also
  `sudo sysctl kernel.apparmor_restrict_unprivileged_userns=0`).
- A serial terminal: the console is the second FT2232H interface of the
  on-board USB-Blaster III (the same USB-C cable as JTAG), e.g.
  `/dev/serial/by-id/usb-TERASIC_Atum_A3_Nano_<serial>-if01-port0`
  (often `/dev/ttyUSB1`):
  `picocom -b 921600 /dev/serial/by-id/usb-TERASIC_Atum_A3_Nano_<serial>-if01-port0`.

## Build

```
# Boot ROM (bootrom.hex is committed; rebuild after changes)
make -C hw/bootrom all check-isa install

# Bitstream: hw/AtumVexii/atum_vexii/atum_vexii.sof, copied to rev/ with
# its md5 (several minutes)
make -C hw/AtumVexii fpga

# Linux: build/tmp/deploy/images/atum-vexii/fw_payload.{elf,bin}
kas build atum-vexii.yml

# Flash image for the QSPI boot: build/flash/flash-img.bin
tools/mk_flash_img.py
```

The Quartus flow is a batch flow (`hw/common/quartus.mk`, the board
Makefile only sets variables). The Platform Designer system is created
from the `qsys-script` `hw/AtumVexii/src/qsys/system.tcl`; `.qpf`, `.qsf`
and `.qsys` are generated, nothing is edited in the GUI. The build stops
on negative slack, checks the synthesis of the CPU register file
(`synth-check`) and the boot ROM contents of the built design
(`rom-check`). `make -C hw/AtumVexii util-report` writes the resource and
timing tables of `hw/AtumVexii/reports/`.

Clock settings are make variables: `SYS_HZ` (default 133333333) and
`DRAM_PHASE_PS` (default -6950) for the bitstream, `CPU_HZ` / `UART_BAUD`
for the boot ROM, `SYS_HZ` / `CONSOLE_BAUD` for the standalone OpenSBI,
`ATUM_SYS_HZ` / `ATUM_CONSOLE_BAUD` for Yocto. The 125 MHz fallback:

```
make -C hw/bootrom -f variants.mk hex125
make -C hw/AtumVexii PROJ_DIR=build/125 SYS_HZ=125000000 DRAM_PHASE_PS=-6800 \
    BOOTROM_HEX=../bootrom/bootrom-125.hex fpga
kas build atum-vexii.yml:meta-atum-vexii/kas/sys-hz-125.yml   # build/tmp-125, 460800 baud
```

Optional settings of the Yocto build (mirrors, thread counts) go into
`build/conf/site.conf`, which kas does not overwrite.

## Program and boot

Over JTAG (volatile) and the UART, `SW[0] = 0`:

```
make -C hw/AtumVexii program
tools/uart_load.py build/tmp/deploy/images/atum-vexii/fw_payload.elf --term
```

Loading Linux over the UART takes about 64 s (5.8 MB at 921600 baud).
`tools/uart_load.py` and `sw/bench/tools/bench_run.py` use `$ATUM_UART`
(else the `/dev/serial/by-id/` entry of the board's UART interface) and
`$ATUM_BAUD` / `-b` (default 921600).

Into the configuration flash (persistent): one `.jic` with the bitstream
and the Linux image at flash offset 0x400000 (this overwrites the factory
contents of the flash):

```
make -C hw/AtumVexii jic   FLASH_IMG=$PWD/build/flash/flash-img.bin FLASH_IMG_OFFSET=0x00400000
make -C hw/AtumVexii flash FLASH_IMG=$PWD/build/flash/flash-img.bin FLASH_IMG_OFFSET=0x00400000
# SW[0] = 1, then power cycle the board
```

Flash layout: SDM boot area 0x000000-0x1FFFFF, bitstream from 0x200000,
boot image from 0x400000 (up to 12 MB). A new Linux image is written
with a new `.jic`.

Expected console output (abridged):

```
Atum A3 Nano VexiiRiscv boot ROM src-<hash>
CPU 133333333 Hz, UART 921600 bd (divisor 9, actual 925925 bd)
misa=0x40141101 mhartid=0x00000000
DDR test 0x80000000 +1024 KB: .... PASS (83 ms)
sw[0]=1: boot from QSPI flash
QSPI: boot image at flash offset 0x00400000, 1024 words per READ
...
QSPI: 5781400 B in 3536 ms (1596 KB/s), 2 segments, 1024 words per READ
Jumping to 0x80000000
OpenSBI v1.4
Platform Name             : Terasic Atum A3 Nano VexiiRiscv
...
Linux version 6.6...
...
atum-vexii login: root
```

The root login has no password (development image). The root file system
is the initramfs in RAM: changes on the board are lost at the next boot.
`reboot` resets the SoC and boots again (from the flash with
`SW[0] = 1`); the board cannot switch its power off, so `poweroff` stops
Linux and the CPU waits for a reset.

## Benchmarks

```
make -C sw/bench                       # Dhrystone and CoreMark images
python3 sw/bench/tools/bench_run.py --extra --log bench-board.log \
    --json runs.json --csv board_runs.csv --rows-json board_runs.json
```

`sw/bench` is the benchmark set of [riscv-softcore-bench](https://github.com/warikap/riscv-softcore-bench) with the
platform `atum-a3-nano/vexiiriscv`; the runner resets the SoC through the
boot ROM before every run (see `sw/bench/README.md`). Results in
[RESULTS.md](RESULTS.md).

## Simulation

```
make -C hw/sim test          # boot ROM, UART loader, timer, PLIC, OpenSBI, reboot
make -C hw/sim test-qspi     # QSPI boot through the mailbox model
make -C hw/sim/sdrc test     # sdr_ctrl with the SDRAM model at 133.33 and 166.67 MHz
make -C hw/sim/sdram e24-soc # whole Platform Designer system with the boot ROM
make -C hw/ip/sdr_ctrl lint  # lint of the controller (Verilator, iverilog)
```

The SoC model (`hw/sim/tb/tb_soc.cpp`) runs the CPU netlist and wrapper
in Verilator with C++ models of the boot memory, the 16550 UART, the PIOs,
the SDRAM and the SDM mailbox with a flash. The SDRAM simulations use a
model of the IS42VM32160G-6 with a monitor of its datasheet timing:
`hw/sim/sdrc` drives `sdr_ctrl` directly through its Avalon-MM slave (no
Quartus needed), `e24-soc` runs the RTL that Platform Designer generates
for the whole system (needs Quartus). The header of `hw/sim/Makefile`
lists all tests.

## Repository layout

| Path | Contents |
|---|---|
| `hw/common/quartus.mk` | shared Quartus Prime Pro batch flow: project, qsys, syn, fit, sta, asm, fpga, program, jic, flash; `examples/blinky` |
| `hw/ip/vexii/` | VexiiRiscv generation (`make fetch gen`, options in `gen.args`), committed netlist `rtl/VexiiAtum.v`, wrapper and Platform Designer component `vexii_axi_hw.tcl` |
| `hw/ip/sdr_ctrl/` | SDR SDRAM controller `sdr_ctrl.v` (operation, address mapping and I/O timing in its header), Platform Designer component `sdr_ctrl_hw.tcl`, lint, component check and out-of-context build (`make lint pd-check ooc`) |
| `hw/AtumVexii/` | board project: Platform Designer system script, top level, pins, SDC, checks, phase sweep, resource reports |
| `hw/bootrom/` | boot ROM: UART loader, QSPI boot through the SDM mailbox, SDRAM test |
| `hw/sim/` | Verilator SoC model and tests, SDRAM controller and system simulation (`sdrc/`, `sdram/`) |
| `sw/opensbi/` | standalone OpenSBI build with an S-mode test payload, upstream patches |
| `sw/dts/` | device tree of the SoC (used by both OpenSBI builds) |
| `sw/bench/` | Dhrystone and CoreMark (benchmark HAL of riscv-softcore-bench) and the board runner |
| `meta-atum-vexii/` | Yocto layer: machine, OpenSBI, kernel configuration, initramfs image, console setup |
| `atum-vexii.yml` | kas configuration (poky scarthgap at a pinned commit) |
| `tools/` | host tools: `uart_load.py` (UART loader), `mk_flash_img.py` (flash image) |

Comments and notes refer to the development steps as `E<stage>.<step>`
(for example E6.4) and to bitstreams as `revNNN`; RESULTS.md maps them to
the stages. The history of this repository has one commit per stage. The
project is a port of [vexiiriscv-arty-linux](https://github.com/warikap/vexiiriscv-arty-linux) (Digilent Arty A7-35,
Vivado); the boot ROM, the frame protocol of the loaders, the SoC model,
OpenSBI and the Yocto layer come from there.

## Licence

This project is released under the BSD 3-Clause License, see
[LICENSE](LICENSE). Files under another licence say so in an
`SPDX-License-Identifier` line (and, for the Yocto recipes, in their
`LICENSE` field); files without such a line are BSD-3-Clause. The licence
texts are in [LICENSES/](LICENSES) (REUSE layout).

Files of this repository under another licence:

| Files | Origin | Licence |
|---|---|---|
| `sw/dts/atum-vexii.dts` | own device tree of the board, used by Linux and built into OpenSBI | GPL-2.0-only OR BSD-3-Clause |
| `meta-atum-vexii/recipes-kernel/linux/files/atum-vexii.cfg`, `defconfig` | Linux kernel configuration | GPL-2.0-only, as Linux |
| `meta-atum-vexii/` (recipes, bbappends, `conf/`, `kas/`, init scripts, BusyBox configuration fragments, `README.md`), `atum-vexii.yml` | Yocto layer and kas configuration | MIT, as poky/OpenEmbedded; the `LICENSE` field of `atum-vexii-dtb.bb` describes the DTB it deploys (`GPL-2.0-only \| BSD-3-Clause`, as the DTS) |
| `hw/common/quartus.mk` | own Quartus flow of this project; structure and target names as in the `vivado.mk` of [vexiiriscv-arty-linux](https://github.com/warikap/vexiiriscv-arty-linux) | MIT (licence text in the file) |
| `sw/opensbi/patches/*.patch` | backports of upstream [OpenSBI](https://github.com/riscv-software-src/opensbi) commits | BSD-2-Clause, as OpenSBI |
| `sw/bench/bench/coremark/core_portme.{c,h}`, `sw/bench/bench/patches/coremark/` | port of [EEMBC CoreMark](https://github.com/eembc/coremark) | Apache-2.0 (texts also in `sw/bench/LICENSES/`) |

Generated files (no licence header; origin and licence here):

| Files | Generated by | Licence |
|---|---|---|
| `hw/ip/vexii/rtl/VexiiAtum.v` | SpinalHDL from [VexiiRiscv](https://github.com/SpinalHDL/VexiiRiscv) (SHA and command in `VexiiAtum.gen.txt`); the netlist consists of VexiiRiscv and SpinalHDL library code | MIT, as VexiiRiscv and the SpinalHDL library (the LGPL of the SpinalHDL compiler does not extend to its output) |
| `hw/ip/vexii/rtl/VexiiAtum.gen.txt` | the Makefile of `hw/ip/vexii` (provenance) | BSD-3-Clause |
| `hw/bootrom/bootrom.hex`, `bootrom.mem`, `bootrom-125.hex`, `bootrom-125.mem` | the boot ROM build of `hw/bootrom` | BSD-3-Clause |
| `hw/AtumVexii/reports/*.csv` | `make util-report` from the Quartus reports of a build | BSD-3-Clause |

The Platform Designer system instantiates Altera IP of Quartus Prime Pro
(IOPLL, 16550 UART, PIO, on-chip memory, Mailbox Client, Reset Release,
GPIO, interconnect), licensed by Altera with Quartus; the generated
system is not part of the repository.

The SDR SDRAM controller `hw/ip/sdr_ctrl/` is own code of this project,
written from the SDRAM datasheet and the Avalon-MM specification; it is
BSD-3-Clause like the rest, and its files carry the SPDX line and the
copyright notice so that the controller can be reused on its own. Not included, fetched at build time: VexiiRiscv,
SpinalHDL, OpenSBI, Linux, poky/Yocto, BusyBox, Dhrystone, CoreMark, each
under its own licence.

Board facts (pins, I/O standards, memory parts) were taken from the
Terasic documentation of the Atum A3 Nano and written down in own files;
no Terasic files are part of this repository.
