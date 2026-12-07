# SPDX-License-Identifier: MIT
SUMMARY = "Device tree blob of the VexiiRiscv Atum A3 Nano board"
DESCRIPTION = "Compiles sw/dts/atum-vexii.dts of this repository (the same \
source as the standalone OpenSBI build in sw/opensbi) with the system clock \
ATUM_SYS_HZ and the console rate ATUM_CONSOLE_BAUD applied, and deploys atum-vexii.dtb, which OpenSBI embeds as \
FW_FDT_PATH."
# LICENSE describes the deployed DTB, i.e. the licence of the DTS (dual
# licensed, see its SPDX line, which LIC_FILES_CHKSUM tracks); this recipe
# file itself is MIT like the rest of the layer
LICENSE = "GPL-2.0-only | BSD-3-Clause"
LIC_FILES_CHKSUM = "file://atum-vexii.dts;beginline=1;endline=1;md5=04e7fcfa563b66dfa8c4981f29382dd8"

COMPATIBLE_MACHINE = "atum-vexii"
PACKAGE_ARCH = "${MACHINE_ARCH}"

# Single source of the DTS: sw/dts in this repository
FILESEXTRAPATHS:prepend := "${ATUM_VEXII_REPO}/sw/dts:"
SRC_URI = "file://atum-vexii.dts"

S = "${WORKDIR}"
B = "${WORKDIR}/build"

DEPENDS = "dtc-native"

inherit deploy nopackages

# System clock and console rate from the machine configuration; part of the
# task signature, so changing them rebuilds the DTB (and OpenSBI)
ATUM_SYS_HZ ??= "133333333"
ATUM_CONSOLE_BAUD ??= "921600"
# Number of "<value>; /* SYS_HZ */" lines expected in the DTS (timebase,
# CPU clock, UART clock), as DTS_SYS_HZ_N in sw/opensbi/Makefile
ATUM_DTS_SYS_HZ_N = "3"
# Number of "... /* CONSOLE_BAUD */" lines expected in the DTS
# (stdout-path, bootargs, current-speed), as DTS_BAUD_N in sw/opensbi/Makefile
ATUM_DTS_BAUD_N = "3"

do_configure[noexec] = "1"
do_compile[cleandirs] = "${B}"
do_compile[vardeps] += "ATUM_SYS_HZ ATUM_DTS_SYS_HZ_N ATUM_CONSOLE_BAUD ATUM_DTS_BAUD_N"

# Same rewrite as sw/opensbi/Makefile: every "<number>; /* SYS_HZ */"
# becomes "<${ATUM_SYS_HZ}>; /* SYS_HZ */"; on every line ending in
# "/* CONSOLE_BAUD */" the number after the first ':', ',' or '<' becomes
# ${ATUM_CONSOLE_BAUD}. The number of such lines is checked, so a
# reformatted DTS cannot silently keep a stale clock or rate.
# Warnings of dtc are errors, as in sw/opensbi/Makefile.
do_compile() {
    case "${ATUM_SYS_HZ}" in
    ''|*[!0-9]*) bbfatal "ATUM_SYS_HZ=${ATUM_SYS_HZ} is not a number" ;;
    esac
    case "${ATUM_CONSOLE_BAUD}" in
    ''|*[!0-9]*) bbfatal "ATUM_CONSOLE_BAUD=${ATUM_CONSOLE_BAUD} is not a number" ;;
    esac
    sed -E -e 's|<[0-9]+>; /\* SYS_HZ \*/|<${ATUM_SYS_HZ}>; /* SYS_HZ */|' \
        -e '/\/\* CONSOLE_BAUD \*\/$/ s/([:,<])[0-9]+/\1${ATUM_CONSOLE_BAUD}/' \
        ${S}/atum-vexii.dts > ${B}/atum-vexii.dts
    n=$(grep -c 'SYS_HZ \*/' ${B}/atum-vexii.dts || true)
    m=$(grep -cE '<${ATUM_SYS_HZ}>; /\* SYS_HZ \*/' ${B}/atum-vexii.dts || true)
    [ "$n" = "${ATUM_DTS_SYS_HZ_N}" -a "$m" = "${ATUM_DTS_SYS_HZ_N}" ] || \
        bbfatal "$m of $n SYS_HZ markers in atum-vexii.dts applied, expected ${ATUM_DTS_SYS_HZ_N}"
    n=$(grep -c 'CONSOLE_BAUD \*/$' ${B}/atum-vexii.dts || true)
    m=$(grep -cE '[:,<]${ATUM_CONSOLE_BAUD}[^0-9].*/\* CONSOLE_BAUD \*/$' ${B}/atum-vexii.dts || true)
    [ "$n" = "${ATUM_DTS_BAUD_N}" -a "$m" = "${ATUM_DTS_BAUD_N}" ] || \
        bbfatal "$m of $n CONSOLE_BAUD markers in atum-vexii.dts applied, expected ${ATUM_DTS_BAUD_N}"

    dtc -I dts -O dtb -o ${B}/atum-vexii.dtb ${B}/atum-vexii.dts 2> ${B}/dtc.log || {
        cat ${B}/dtc.log; bbfatal "dtc failed"; }
    if [ -s ${B}/dtc.log ]; then
        cat ${B}/dtc.log
        bbfatal "dtc warnings in atum-vexii.dts"
    fi
    bbnote "atum-vexii.dtb: SYS_HZ = ${ATUM_SYS_HZ}, CONSOLE_BAUD = ${ATUM_CONSOLE_BAUD}"
}

do_install[noexec] = "1"

do_deploy() {
    install -m 0644 ${B}/atum-vexii.dtb ${DEPLOYDIR}/atum-vexii.dtb
}
addtask deploy after do_compile before do_build
