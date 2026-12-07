# vexiiriscv-atum-linux: stage 6.4 snapshot

Linux-capable VexiiRiscv SoC on the Terasic Atum A3 Nano (Altera Agilex 3),
built in stages. This commit is the state after **stage 6.4: QSPI reads of
1024 words per mailbox command**.

The boot ROM reads 1024 words per QSPI_READ command (about 1.6 MB/s instead
of 0.67 MB/s, the Linux image in 3.5 s) and falls back once to 256 words
per command when the first large read fails; simulation tests of both paths.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
The Altera SDR SDRAM controller IP is not part of this repository: see
hw/ip/altera_avalon_new_sdram_controller/README.md.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
