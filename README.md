# vexiiriscv-atum-linux: stage 1-5 snapshot

Linux-capable VexiiRiscv SoC on the Terasic Atum A3 Nano (Altera Agilex 3),
built in stages. This commit is the state after **stage 1-5: VexiiRiscv SoC
in Platform Designer, boot ROM, OpenSBI and Linux 6.6 at 125 MHz**.

Shared Quartus Prime Pro batch flow (hw/common/quartus.mk) with a blinky
example; VexiiRiscv RV32IMA + S/U + Sv32 generated with SocGen at a pinned
SHA and wrapped as a Platform Designer component; the SoC as a qsys-script
(IOPLL, SDR SDRAM controller with two local output enable patches,
altera_16550_uart, PIO, on-chip boot memory, Reset Release), top level with
the forwarded DRAM_CLK and SDRAM I/O timing constraints for one 125 MHz
clock domain; boot ROM with UART loader and SDRAM test; Verilator models of
the SoC and of the SDRAM controller with an SDRAM timing monitor; upstream
OpenSBI 1.4 and the device tree; Yocto scarthgap layer meta-atum-vexii and
kas configuration for Linux 6.6 with a BusyBox initramfs; console 115200
baud, no network.

The complete documentation (README.md with build, flash and boot
instructions, RESULTS.md) is in the latest commit of this repository.
The Altera SDR SDRAM controller IP is not part of this repository: see
hw/ip/altera_avalon_new_sdram_controller/README.md.
License: BSD-3-Clause (see LICENSE) unless a file states otherwise in its
SPDX-License-Identifier line or LICENSE field; the licence texts are in
LICENSES/, third-party parts are listed in the README.md of the latest
commit.
