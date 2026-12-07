# SPDX-License-Identifier: MIT
SUMMARY = "Console UART settings for the VexiiRiscv Atum A3 Nano initramfs"
DESCRIPTION = "BusyBox init script that sets the RX FIFO trigger level \
(sysfs rx_trig_bytes) of the altera_16550_uart console before the getty \
starts, from ATUM_CONSOLE_RX_TRIG of the machine configuration."
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://atum-console"
S = "${WORKDIR}"

# The values come from the machine configuration
PACKAGE_ARCH = "${MACHINE_ARCH}"

# Console tty and its RX FIFO trigger level in bytes (see atum-vexii.conf)
ATUM_CONSOLE_TTY ?= "ttyS0"
ATUM_CONSOLE_RX_TRIG ?= "8"

do_configure[noexec] = "1"
do_compile[noexec] = "1"

# Started by /etc/init.d/rcS (BusyBox init, no update-rc.d in this image)
# as /etc/rcS.d/S02atum-console: after S01atum-volatile, and like all of
# rcS before the respawned getty in /etc/inittab
do_install() {
    install -d ${D}${sysconfdir}/init.d ${D}${sysconfdir}/rcS.d
    sed -e 's|@ATUM_CONSOLE_TTY@|${ATUM_CONSOLE_TTY}|' \
        -e 's|@ATUM_CONSOLE_RX_TRIG@|${ATUM_CONSOLE_RX_TRIG}|' \
        ${S}/atum-console > ${D}${sysconfdir}/init.d/atum-console
    chmod 0755 ${D}${sysconfdir}/init.d/atum-console
    ln -sf ../init.d/atum-console ${D}${sysconfdir}/rcS.d/S02atum-console
}

RDEPENDS:${PN} = "busybox"
