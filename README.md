# vexiiriscv-atum-linux: stage 5.6 snapshot

Linux-capable VexiiRiscv SoC on the Terasic Atum A3 Nano (Altera Agilex 3),
built in stages. This commit is the state after **stage 5.6: Console at
921600 baud with an 8 byte RX FIFO threshold**.

One console rate from the boot ROM to the Linux login: 921600 baud at
133.33 MHz (divisor 9), 460800 baud in the 125 MHz fallback; an init script
sets the receive FIFO threshold of the 16550 to 8 bytes so that fast pastes
are not lost; simulation tests and SDRAM testbenches derive their
expectations from the clock and the rate.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
The Altera SDR SDRAM controller IP is not part of this repository: see
hw/ip/altera_avalon_new_sdram_controller/README.md.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
