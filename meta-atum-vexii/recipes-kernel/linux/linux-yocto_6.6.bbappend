# SPDX-License-Identifier: MIT
# linux-yocto 6.6 for VexiiRiscv (atum-vexii): rv32ima, no C/F/D, !SMP,
# OpenSBI (SBI 2.0), altera_16550_uart console ttyS0 (rate from the DTB:
# ATUM_CONSOLE_BAUD, 921 600 bd), no network devices, Image with the
# bundled initramfs (OpenSBI fw_payload payload).
#
# There is no BSP description for this machine in yocto-kernel-cache, so
# the configuration is the defconfig below (expanded with alldefconfig)
# plus the fragment atum-vexii.cfg (kernel-yocto audits that every option
# of the fragment ends up in the final .config). No kernel patches.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

COMPATIBLE_MACHINE:atum-vexii = "atum-vexii"
KMACHINE:atum-vexii = "atum-vexii"
KBRANCH:atum-vexii = "v6.6/standard/base"
KCONFIG_MODE:atum-vexii = "alldefconfig"
# No netfilter etc. from the standard kernel type
KERNEL_EXTRA_FEATURES:atum-vexii = ""

SRC_URI:append:atum-vexii = " \
    file://defconfig \
    file://atum-vexii.cfg \
"

# poky.conf appends features/debug/debug-kernel.scc (DEBUG_INFO etc.)
KERNEL_FEATURES:remove:atum-vexii = "features/debug/debug-kernel.scc"

# Compress the bundled initramfs with gzip. CONFIG_INITRAMFS_COMPRESSION_*
# only exists while CONFIG_INITRAMFS_SOURCE is set in .config, but
# kernel.bbclass passes the source on the make command line; usr/Makefile
# reads the compression symbol the same way.
KERNEL_EXTRA_ARGS:append:atum-vexii = " CONFIG_INITRAMFS_COMPRESSION_GZIP=y"
