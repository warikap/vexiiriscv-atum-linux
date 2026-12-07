# SPDX-License-Identifier: MIT
# busybox for VexiiRiscv (atum-vexii): config fragments merged by
# busybox.inc (merge_config.sh) on top of the poky defconfig. No network
# fragment and no udhcpc changes: the board has no network in v1.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

# line-editing.cfg: longer ash command lines (pasting over the console)
# devmem.cfg: devmem applet (register access for diagnostics)
SRC_URI:append:atum-vexii = " file://line-editing.cfg file://devmem.cfg"
