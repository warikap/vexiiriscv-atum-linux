#!/bin/sh
# Check that a benchmark ELF contains only RV32IM + Zicsr instructions (the
# common subset of VexiiRiscv RV32IMA and biRISC-V RV32IM):
#   - no C extension (every instruction word is 32 bits wide)
#   - no F/D (no floating-point instructions or float CSR accessors)
#   - no A (lr.w, sc.w, amo*.w)
#   - no undecodable words in code sections
# Usage: check_isa.sh OBJDUMP file.elf...
# Returns 0 when all files are clean, 1 otherwise.
set -eu

OBJDUMP=${1:?objdump}
shift
OBJCOPY=$(echo "$OBJDUMP" | sed 's/objdump$/objcopy/')

TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

rc=0
for ELF in "$@"; do
    frc=0
    # Without .riscv.attributes objdump decodes with all of G + C, so
    # nothing is hidden as .2byte/.4byte
    $OBJCOPY --remove-section=.riscv.attributes "$ELF" "$TMP"
    insns=$($OBJDUMP -d -M no-aliases "$TMP" |
            grep -E '^[[:space:]]*[0-9a-f]+:[[:space:]]' || true)

    short=$(printf '%s\n' "$insns" |
            awk -F'\t' '{ gsub(/ /, "", $2); if (length($2) == 4) print }')
    if [ -n "$short" ]; then
        echo "check-isa: $ELF: 16-bit (C extension) instructions:" >&2
        printf '%s\n' "$short" | head -20 >&2
        frc=1
    fi

    fp=$(printf '%s\n' "$insns" | awk -F'\t' '$3 ~ /^(f[a-z]+\.[sdqh]|flw|fsw|fld|fsd|fmv\.|fcvt\.|fsgnj|fmadd|fmsub|fnm|fclass|feq|flt|fle|fmin|fmax|fsqrt|fdiv|fmul|fadd|fsub|frcsr|fscsr|frrm|fsrm|frflags|fsflags)/')
    if [ -n "$fp" ]; then
        echo "check-isa: $ELF: F/D extension instructions:" >&2
        printf '%s\n' "$fp" | head -20 >&2
        frc=1
    fi

    # Float CSRs fflags/frm/fcsr (0x001-0x003) through csr* instructions
    fcsr=$(printf '%s\n' "$insns" |
           awk -F'\t' '$3 ~ /^csrr[swc]i?$/ && $4 ~ /(^|,)(fflags|frm|fcsr)(,|$)/')
    if [ -n "$fcsr" ]; then
        echo "check-isa: $ELF: float CSR accesses:" >&2
        printf '%s\n' "$fcsr" | head -20 >&2
        frc=1
    fi

    amo=$(printf '%s\n' "$insns" | awk -F'\t' '$3 ~ /^(lr\.|sc\.|amo)/')
    if [ -n "$amo" ]; then
        echo "check-isa: $ELF: A extension instructions:" >&2
        printf '%s\n' "$amo" | head -20 >&2
        frc=1
    fi

    unk=$(printf '%s\n' "$insns" | awk -F'\t' '$3 ~ /^\.(2byte|4byte|insn|word|short)/')
    if [ -n "$unk" ]; then
        echo "check-isa: $ELF: undecodable words in code:" >&2
        printf '%s\n' "$unk" | head -20 >&2
        frc=1
    fi

    n=$(printf '%s\n' "$insns" | grep -c . || true)
    nm=$(printf '%s\n' "$insns" | awk -F'\t' '$3 ~ /^(mul|mulh|mulhsu|mulhu|div|divu|rem|remu)$/' | grep -c . || true)
    if [ $frc -eq 0 ]; then
        echo "check-isa: $ELF OK ($n instructions, $nm M-extension, all 32-bit, no C/F/D/A)"
    else
        rc=1
    fi
done
exit $rc
