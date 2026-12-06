# vexiiriscv-atum-linux: stage 0 snapshot

Linux-capable VexiiRiscv SoC on the Terasic Atum A3 Nano (Altera Agilex 3),
built in stages. This commit is the state after **stage 0: Project skeleton
and the SDR SDRAM controller IP**.

Repository skeleton and the Altera SDR SDRAM controller IP
(altera_avalon_new_sdram_controller 22.1), copied unchanged from an older
Quartus Prime release because Quartus Prime Pro 26.3 no longer ships it.
The IP is not redistributed here:
hw/ip/altera_avalon_new_sdram_controller/README.md explains where to copy
it from, original.md5 next to it lists the md5 sums of the expected files.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
The Altera SDR SDRAM controller IP is not part of this repository: see
hw/ip/altera_avalon_new_sdram_controller/README.md.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
