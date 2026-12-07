# vexiiriscv-atum-linux: stage 5b snapshot

Linux-capable VexiiRiscv SoC on the Terasic Atum A3 Nano (Altera Agilex 3),
built in stages. This commit is the state after **stage 5b: 133.33 MHz
system clock with a 125 MHz fallback build**.

The whole SoC moves to 133.33 MHz (50 MHz * 8 / 3) with a DRAM_CLK phase of
-6950 ps, the clock being one make variable for the bitstream (SYS_HZ), the
boot ROM, OpenSBI and Yocto (ATUM_SYS_HZ); the 125 MHz build stays
available as a fallback (bootrom-125 image, kas overlay sys-hz-125.yml, own
project directory); DRAM_CLK phase sweep script and timing group reports.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
The Altera SDR SDRAM controller IP is not part of this repository: see
hw/ip/altera_avalon_new_sdram_controller/README.md.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
