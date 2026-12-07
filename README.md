# vexiiriscv-atum-linux: stage 6 snapshot

Linux-capable VexiiRiscv SoC on the Terasic Atum A3 Nano (Altera Agilex 3),
built in stages. This commit is the state after **stage 6: Boot from the
QSPI configuration flash through the SDM mailbox**.

Mailbox Client IP (intel_mailbox_client) at 0x9600_0000, the only path to
the configuration flash behind the SDM; the boot ROM loads a framed image
from flash offset 0x400000 (SW[0] = 1 at reset or the command f), prints a
flash diagnostic (command q) and falls back to the UART loader on every
error; tools/mk_flash_img.py and jic/flash targets in quartus.mk; mailbox,
SDM and flash model in the Verilator SoC model with QSPI boot tests.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
The Altera SDR SDRAM controller IP is not part of this repository: see
hw/ip/altera_avalon_new_sdram_controller/README.md.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
