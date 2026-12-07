#!/bin/sh
# Synthesis gate for the VexiiRiscv netlist memories (Quartus counterpart of
# the reference defect D-E8.4-1 check).
#
# Usage: synth_check.sh <synthesis report (.syn.rpt)> <marker file>
#
# Every Ram_1w_1ra instance (asynchronous read, RTL object 'ram_1ra' in
# hw/ip/vexii/src/vexii_rams.v, ramstyle "MLAB") ends up in one of:
# - MLAB: a row of the 'Synthesis RAM Summary' table with type MLAB;
# - bit-blasted into registers and multiplexers (warning 24257 'Cannot
#   infer MLABs for RAM node ...|ram_1ra ... Memory is bit-blasted'):
#   functionally exact, costs logic;
# - anything else in the RAM summary (M20K / AUTO): an inferred block RAM
#   has a synchronous read, i.e. an absorbed read address register, which
#   is the read/write collision hazard of D-E8.4-1 -> error.
# Checks:
# - no ram_1ra row with a type other than MLAB (error);
# - at least one ram_1ra MLAB row (the table was found and parsed);
# - MLAB + bit-blasted = RAM_1RA_EXPECTED (all instances accounted for);
# - with SYNTH_CHECK_STRICT=1, bit-blasted instances are an error too
#   (off by default: 5 of the 11 instances bit-blasted to logic is the
#   accepted state since E1.4-F, only block RAM is a defect).
# The marker is deleted first and written only on success.
set -u
rpt="$1"
marker="$2"
expected="${RAM_1RA_EXPECTED:-11}"
strict="${SYNTH_CHECK_STRICT:-0}"
rm -f "$marker"

if [ ! -f "$rpt" ]; then
    echo "ERROR: synth_check: $rpt not found"
    exit 1
fi

# rows of the RAM summary table: '; <name> ; <type> ; ...'
ramsum=$(awk '
    /^; Synthesis RAM Summary for Partition/ { s = 1; next }
    s && /^Note: / { s = 0 }
    s && /^; / && /ram_1ra/ { print }
' "$rpt")

nmlab=$(printf '%s\n' "$ramsum" | awk -F';' 'NF > 3 { t = $3; gsub(/ /, "", t); if (t == "MLAB") n++ } END { print n + 0 }')
other=$(printf '%s\n' "$ramsum" | awk -F';' 'NF > 3 { t = $3; gsub(/ /, "", t); if (t != "MLAB") print }')

# bit-blasted instances: unique node names of warning 24257
blasted=$(grep -o 'Cannot infer MLABs for RAM node "[^"]*ram_1ra"[^.]*\. Memory is bit-blasted' "$rpt" \
    | sed 's/.*RAM node "\([^"]*\)".*/\1/' | sort -u)
nblast=$(printf '%s' "$blasted" | grep -c . || true)

echo "synth_check: Ram_1w_1ra: $nmlab in MLAB, $nblast bit-blasted to logic, expected $expected in total ($rpt)"
if [ "$nblast" -ne 0 ]; then
    echo "synth_check: bit-blasted (read-during-write 'DELAYED NEW DATA' not supported in MLAB):"
    printf '%s\n' "$blasted" | sed 's/^/  /'
fi

fail=0
if [ -n "$other" ]; then
    echo "ERROR: synth_check: Ram_1w_1ra memories in a RAM type other than MLAB (block RAM read register hazard):"
    printf '%s\n' "$other" | cut -c1-200
    fail=1
fi
if [ "$nmlab" -eq 0 ]; then
    echo "ERROR: synth_check: no Ram_1w_1ra memory in MLAB in the Synthesis RAM Summary of $rpt"
    fail=1
fi
if [ $((nmlab + nblast)) -ne "$expected" ]; then
    echo "ERROR: synth_check: $((nmlab + nblast)) Ram_1w_1ra instances found, $expected expected"
    fail=1
fi
if [ "$strict" = "1" ] && [ "$nblast" -ne 0 ]; then
    echo "ERROR: synth_check: SYNTH_CHECK_STRICT=1 and $nblast Ram_1w_1ra instances are not in MLAB"
    fail=1
fi

if [ "$fail" -ne 0 ]; then
    exit 1
fi
echo "OK: Ram_1w_1ra $nmlab MLAB, $nblast bit-blasted, 0 block RAM" > "$marker"
echo "synth_check: OK"
