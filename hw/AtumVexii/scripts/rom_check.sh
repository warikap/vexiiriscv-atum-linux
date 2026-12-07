#!/bin/sh
# Boot ROM check of the built design (counterpart of the reference rom_check).
#
# Usage: rom_check.sh <synthesis report> <syn stamp> <project copy> <source image> <marker>
#
# The boot memory (intel_onchip_memory u_soc|rom) is initialised by synthesis
# from the private copy bootrom.hex in the project directory (written from
# ../bootrom/bootrom.hex only when its content differs). The .sof holds the
# right image when:
# - the Synthesis RAM Summary lists u_soc|rom with MIF bootrom.hex (the
#   memory really is initialised from the copy);
# - the copy is not newer than the syn stamp (synthesis has read this copy;
#   a later rewrite means a new image after synthesis started);
# - the copy is byte-identical to the source image now (the image was not
#   rebuilt while the FPGA build was running).
# The marker is deleted first and written only on success.
set -u
rpt="$1"
syn_stamp="$2"
copy="$3"
src="$4"
marker="$5"
rm -f "$marker"

fail=0
for f in "$rpt" "$syn_stamp" "$copy" "$src"; do
    if [ ! -f "$f" ]; then
        echo "ERROR: rom_check: $f not found"
        fail=1
    fi
done
[ "$fail" -ne 0 ] && exit 1

mif=$(awk -F';' '
    /^; Synthesis RAM Summary for Partition/ { s = 1; next }
    s && /^Note: / { s = 0 }
    s && /^; u_soc\|rom\|/ { m = $(NF - 1); gsub(/ /, "", m); print m }
' "$rpt" | sort -u)
if [ "$mif" != "$(basename "$copy")" ]; then
    echo "ERROR: rom_check: boot ROM init file in $rpt is '$mif', expected '$(basename "$copy")'"
    fail=1
fi

if [ "$copy" -nt "$syn_stamp" ]; then
    echo "ERROR: rom_check: $copy is newer than the synthesis ($syn_stamp), rerun make"
    fail=1
fi

if ! cmp -s "$copy" "$src"; then
    echo "ERROR: rom_check: $copy differs from $src (image changed during the build), rerun make"
    fail=1
fi

[ "$fail" -ne 0 ] && exit 1
sum=$(md5sum "$copy" | cut -d' ' -f1)
echo "rom_check: OK, boot ROM initialised from $(basename "$copy") (md5 $sum) = $src"
echo "OK: boot ROM image md5 $sum" > "$marker"
