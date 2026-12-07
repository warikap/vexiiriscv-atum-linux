#!/bin/bash
# DRAM_CLK phase sweep: one .sof per phase, for the memtest of the boot ROM
# on the board.
#
# Usage (from hw/AtumVexii):
#   scripts/phase_sweep.sh <out dir> <phase ps> [<phase ps> ...]
# Environment:
#   SYS_HZ       system clock in Hz (default: the Makefile default)
#   BOOTROM_HEX  boot ROM image (default: the Makefile default)
#   PARALLEL     number of builds run at the same time (default 3)
#   JOBS         processors per build (default: nproc / PARALLEL)
#
# Every phase is built in its own project directory build/<tag>/p<phase>
# (<tag> = base name of <out dir>): asm, rom-check, then sta. The .sof is
# copied to <out dir>/atum_vexii_p<phase>.sof when the timing analysis
# passed and to <out dir>/atum_vexii_p<phase>_stafail.sof when it reported
# a negative slack (diagnostic bitstream: the analysis model is
# conservative, the board decides). Each .sof gets an .md5 file and a
# .sta.txt file with the worst slacks. A build without a .sof or with a
# failed rom-check is reported and copied nowhere.
set -u
cd "$(dirname "$0")/.." || exit 1

if [ $# -lt 2 ]; then
    echo "usage: $0 <out dir> <phase ps> [<phase ps> ...]"
    exit 1
fi
out="$1"
shift
tag=$(basename "$out")
PARALLEL=${PARALLEL:-3}
JOBS=${JOBS:-$(( $(nproc) / PARALLEL ))}
mkdir -p "$out" "build/$tag"

vars=()
[ -n "${SYS_HZ:-}" ] && vars+=("SYS_HZ=$SYS_HZ")
[ -n "${BOOTROM_HEX:-}" ] && vars+=("BOOTROM_HEX=$BOOTROM_HEX")

one() {
    p="$1"
    dir="build/$tag/p$p"
    log="build/$tag/p$p.log"
    name="atum_vexii_p$p"
    if ! make PROJ_DIR="$dir" DRAM_PHASE_PS="$p" JOBS="$JOBS" "${vars[@]}" asm rom-check > "$log" 2>&1; then
        echo "p$p: build or rom-check FAILED (see $log)"
        return 1
    fi
    if make PROJ_DIR="$dir" DRAM_PHASE_PS="$p" JOBS="$JOBS" "${vars[@]}" sta >> "$log" 2>&1; then
        sfx=""
    else
        sfx="_stafail"
    fi
    rm -f "$out/$name.sof" "$out/$name.sof.md5" "$out/${name}_stafail.sof" "$out/${name}_stafail.sof.md5"
    cp "$dir/output_files/atum_vexii.sof" "$out/$name$sfx.sof"
    ( cd "$out" && md5sum "$name$sfx.sof" > "$name$sfx.sof.md5" )
    grep -E '^(STA |atum_soc: )' "$log" > "$out/$name$sfx.sta.txt"
    echo "p$p: $out/$name$sfx.sof"
    cat "$out/$name$sfx.sta.txt"
}

export -f one
export out tag JOBS
export vars_str="${vars[*]}"
# arrays do not cross export: rebuild them in the child shell
printf '%s\n' "$@" | xargs -P "$PARALLEL" -I{} bash -c 'vars=($vars_str); one "$1"' _ {}
