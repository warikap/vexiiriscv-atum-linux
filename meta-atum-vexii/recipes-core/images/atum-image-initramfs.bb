# SPDX-License-Identifier: MIT
SUMMARY = "Minimal initramfs for VexiiRiscv on the Terasic Atum A3 Nano"
DESCRIPTION = "BusyBox (init, mdev, getty/login, shell) and base-files, \
bundled into the linux-yocto kernel as its initramfs. Root logs in \
without a password on the altera_16550_uart console ttyS0. No network."
LICENSE = "MIT"

# Explicit list instead of packagegroup-core-boot, which pulls in
# VIRTUAL-RUNTIME_dev_manager (eudev + kmod + openssl unless overridden):
# BusyBox (shell, init, getty/login, mdev) with its inittab, base-files,
# base-passwd and netbase (/etc/hosts, /etc/services, /etc/protocols: a
# few KB, kept so that "localhost" and service names resolve for tools
# that ask); atum-volatile (rcS.d/S01: /var/volatile/{log,tmp} and
# /run/lock on the tmpfs mounts, in place of initscripts'
# populate-volatile.sh); atum-console (rcS.d/S02: RX FIFO trigger level
# of the console UART, ATUM_CONSOLE_RX_TRIG). No network packages (v1 has no Ethernet): no
# busybox-udhcpc, no network or SSH scripts, no dropbear.
PACKAGE_INSTALL = "base-files base-passwd netbase busybox busybox-mdev busybox-inittab atum-volatile atum-console ${ROOTFS_BOOTSTRAP_INSTALL}"

# Only the features requested in atum-vexii.yml (empty-root-password).
# bitbake.conf adds EXTRA_IMAGE_FEATURES with "+=" before the recipe is
# parsed, so a plain assignment here must include it again; otherwise
# zap_empty_root_password locks root ("root:*" in /etc/passwd).
IMAGE_FEATURES = "${EXTRA_IMAGE_FEATURES}"

IMAGE_LINGUAS = ""
# Keep busybox' recommended extras (syslog, udhcpc, ...) out of the image
NO_RECOMMENDATIONS = "1"

# The initramfs is bundled into the kernel: no kernel inside it
PACKAGE_EXCLUDE = "kernel-image-*"

IMAGE_FSTYPES = "${INITRAMFS_FSTYPES}"
IMAGE_NAME_SUFFIX ?= ""

# The machine adds opensbi to EXTRA_IMAGEDEPENDS, but opensbi embeds the
# kernel, which bundles this image: building it from here would be a
# circular dependency (opensbi -> kernel:do_deploy -> this image)
EXTRA_IMAGEDEPENDS:remove = "opensbi"

inherit core-image

IMAGE_ROOTFS_SIZE = "8192"
IMAGE_ROOTFS_EXTRA_SPACE = "0"

# image_types.bbclass adds /init -> /sbin/init (BusyBox init, which reads
# /etc/inittab: mounts, rcS, getty on ttyS0). The kernel opens /dev/console
# for /init before devtmpfs is mounted, so the node must be in the cpio.
ROOTFS_POSTPROCESS_COMMAND += "atum_initramfs_dev_console"
atum_initramfs_dev_console() {
    install -d -m 0755 ${IMAGE_ROOTFS}/dev
    [ -e ${IMAGE_ROOTFS}/dev/console ] || mknod -m 0600 ${IMAGE_ROOTFS}/dev/console c 5 1
}

# No network in v1: fail if a network/SSH program slipped in (through
# EXTRA_IMAGE_FEATURES, IMAGE_INSTALL in local.conf, a dependency, ...).
# Files, not the package database: the image has no package management.
ROOTFS_POSTPROCESS_COMMAND:append = " atum_no_network_check"
atum_no_network_check() {
    for f in ${sbindir}/dropbear ${sbindir}/sshd ${sysconfdir}/init.d/dropbear \
             ${sysconfdir}/udhcpc.d ${datadir}/udhcpc; do
        [ ! -e ${IMAGE_ROOTFS}$f ] || bbfatal "atum-image-initramfs: $f present (network/SSH)"
    done
}
