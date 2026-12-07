#!/usr/bin/env bash
# Simulation tests of the VexiiRiscv component top (vexii_axi) with the
# Atum A3 Nano boot ROM on the C++ SoC model tb/tb_soc.cpp (step E2.3).
# Structure taken from the reference vexiiriscv-arty-linux/hw/sim/tests/run.sh.
#
# Usage: tests/run.sh <test>      (normally 'make -C hw/sim test-<test>')
#
# Tests:
#   rom-banner       tracked ROM image (ROM_IMG, default hw/bootrom/
#                    bootrom.mem): banner "Atum A3 Nano VexiiRiscv boot ROM
#                    src-<8 hex>", "CPU <ROM_HZ> Hz, UART <ROM_BAUD> bd
#                    (divisor <D>, actual <A> bd)" with D / A computed here
#                    from ROM_HZ / ROM_BAUD (see rom_params), misa/mhartid,
#                    quick SDRAM test PASS, prompt; UART16550 programmed with
#                    divisor D / 8N1, every TX character 16 x D x 10 cycles;
#                    the tracked image equals a rebuild of the sources with
#                    the same CPU_HZ / UART_BAUD; no write into the ROM image
#                    area
#   rom-hello        uart_load.py --dry-run frame of examples/hello: K, OK,
#                    segment line, Jumping to 0x80000000, Hello from SDRAM,
#                    SDRAM content at the first fetch from SDRAM, TX drained
#   rom-neg          header CRC, range (below the SDRAM, ending above
#                    0x83FFF000, starting at 0x83FFF000), size 0, entry,
#                    payload CRC, RX overrun, bad magic after a non-last
#                    frame; then a frame ending exactly at 0x83FFF000
#                    (accepted) + hello; uart_load.py refuses the same
#                    out-of-range images on the host side
#   rom-load         3-frame image from uart_load.py --dry-run of an ELF with
#                    3 PT_LOAD segments (entry 0xFFFFFFFF on the first two,
#                    unaligned load address, odd sizes): segment lines, one
#                    jump, SDRAM per segment, neighbour bytes untouched; a
#                    70 KB frame flow controlled ('.' after 64 KB, receive
#                    loop cost)
#   rom-reset        commands h, ? and r: help, prompt, "Resetting the SoC"
#                    fully sent, PIO_OUT bit 3 -> SoC reset model -> banner,
#                    SDRAM test and prompt again (exactly one reset)
#   rom-variants     ROM rebuilt for each <Hz>:<bd> of ROM_VARIANTS
#                    (default: the variants.mk 125 MHz image + the former
#                    115200 bd images at 133.33 / 125 MHz, divisors 17, 72,
#                    68): banner, divisor programmed, TX line rate, then a
#                    hello load (host RX at the same rate); the variants.mk
#                    rebuild must equal the tracked bootrom-125.mem
#                    (not in TESTS)
#   axi-w-before-aw  ROM + hello with random AXI jitter and slaves that accept
#                    W before AW (mBus mode 1/2, pBus), W only with AW, and
#                    whole-burst out-of-order read data (+m_r_ooo)
#   timer            CLINT test program (tests/timer/timer.S)
#   plic             PLIC + UART16550 level irq (tests/plic/plic.S)
#   mtopi            Smaia mtopi CSR (tests/mtopi/mtopi.S)
#   opensbi          E4-VS: fw_payload.bin (OSBI_FW) preloaded into the
#                    SDRAM model, stub ROM (a0 = 0, a1 = 0, jump to
#                    0x80000000): banner values (v1.4, aclint-mtimer @
#                    <timebase-frequency of the DTB>Hz, uart8250,
#                    syscon-reboot), divisor round(clock-frequency / 16 /
#                    current-speed) of the DTB UART / LCR 0x03 programmed by
#                    OpenSBI (the DTB must be the one embedded in the
#                    fw_payload.bin), PAYLOAD RESULT: PASS,
#                    no UNEXPECTED S-MODE TRAP, SRST shutdown refused and no
#                    PIO_OUT access; bus variants OSBI_VARIANTS (default
#                    base jitter ooo jitter-ooo) in parallel; SKIP (rc 0)
#                    without OSBI_FW
#   opensbi-reboot   E4-VS: OpenSBI with PAYLOAD_SRST=reboot built from a
#                    copy of sw/opensbi (make opensbi-variants; the default
#                    build of the copy must equal OSBI_FW), stub ROM that
#                    leaves LED 0x5: syscon-reboot reads 0x5 and writes 0xd,
#                    SoC reset, restart from the reset vector, second
#                    OpenSBI boot (+srst_reload_ddr); variants base jitter
#
# Environment: BUILD, MAKE, JITTER=1 (+jitter on all runs), TRACE=1 (FST per
# run), ROM_IMG (ROM image, default tracked hw/bootrom/bootrom.mem),
# ROM_CPU_HZ / ROM_UART_BAUD (clock and console rate ROM_IMG was built for;
# default: CPU_HZ / UART_BAUD of 'make -C hw/bootrom info', for
# bootrom-125.mem VARIANT_125_HZ / VARIANT_125_BAUD of variants.mk),
# ROM_VARIANTS ("<Hz>:<bd> ...", rom-variants), OSBI_DTB (default
# <OpenSBI build>/atum-vexii.dtb next to OSBI_FW), OSBI_FW, OSBI_ELF,
# OSBI_VARIANTS, OSBI_MAX_CYCLES (default 200000000), OSBI_TX_CYCLES (fast
# console: fixed cycles per UART character).
# Exit code 0 = PASS.

set -u
SIM_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TOP=$(cd "$SIM_DIR/../.." && pwd)
BUILD=${BUILD:-$SIM_DIR/build}
MAKE=${MAKE:-make}
JITTER=${JITTER:-0}
TRACE=${TRACE:-0}
CROSS=${CROSS:-riscv64-unknown-elf-}
ROM=${ROM_IMG:-$TOP/hw/bootrom/bootrom.mem}
OSBI_FW=${OSBI_FW:-$TOP/sw/opensbi/build/platform/generic/firmware/fw_payload.bin}
LOGS=$BUILD/logs
FRAMES=$BUILD/frames
MODEL=$BUILD/model_soc/Vvexii_axi
mkdir -p "$LOGS" "$FRAMES"

TEST=${1:?usage: run.sh <test>}
FAILS=0
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; FAILS=$((FAILS + 1)); }
info() { echo "INFO: $*"; }

# rom_params <Hz> <bd>: the values the boot ROM derives from CPU_HZ /
# UART_BAUD (hw/bootrom/platform.h): divisor round(Hz / 16 / bd), actual
# rate Hz / (16 x divisor) (integer), the banner clock line, and the 8N1
# character time in cycles
rom_params() {
    ROM_HZ=$1; ROM_BAUD=$2
    UART_DIV=$(((ROM_HZ + 8 * ROM_BAUD) / (16 * ROM_BAUD)))
    UART_ACT=$((ROM_HZ / (16 * UART_DIV)))
    UART_CHAR=$((16 * UART_DIV * 10))
    ROM_CLK_LINE="CPU $ROM_HZ Hz, UART $ROM_BAUD bd (divisor $UART_DIV, actual $UART_ACT bd)"
}
mkvar() { sed -nE "s/^$1 *:?= *([0-9]+).*/\1/p" "$TOP/hw/bootrom/variants.mk"; }

# Clock / console rate of ROM_IMG: explicit ROM_CPU_HZ / ROM_UART_BAUD, else
# variants.mk for bootrom-125.mem, else the bootrom Makefile defaults
if [ -n "${ROM_CPU_HZ:-}" ] && [ -n "${ROM_UART_BAUD:-}" ]; then
    ROM_SRC_OF="ROM_CPU_HZ / ROM_UART_BAUD"
elif [ "$(basename "$ROM")" = bootrom-125.mem ]; then
    ROM_CPU_HZ=$(mkvar VARIANT_125_HZ); ROM_UART_BAUD=$(mkvar VARIANT_125_BAUD)
    ROM_SRC_OF="hw/bootrom/variants.mk VARIANT_125_*"
else
    ROM_INFO=$($MAKE --no-print-directory -s -C "$TOP/hw/bootrom" info)
    ROM_CPU_HZ=$(echo "$ROM_INFO" | sed -nE 's/^CPU_HZ +([0-9]+) Hz.*/\1/p')
    ROM_UART_BAUD=$(echo "$ROM_INFO" | sed -nE 's/^UART_BAUD +([0-9]+) bd.*/\1/p')
    ROM_SRC_OF="make -C hw/bootrom info (Makefile defaults)"
fi
case "${ROM_CPU_HZ:-}:${ROM_UART_BAUD:-}" in
    *[!0-9:]*|:*|*:) echo "FAIL: ROM clock / baud not found (ROM_CPU_HZ='${ROM_CPU_HZ:-}' ROM_UART_BAUD='${ROM_UART_BAUD:-}')"; exit 1 ;;
esac
rom_params "$ROM_CPU_HZ" "$ROM_UART_BAUD"
ROM_DEF_HZ=$ROM_HZ; ROM_DEF_BAUD=$ROM_BAUD

mk() { $MAKE --no-print-directory -s -C "$SIM_DIR" "$@" >/dev/null || { echo "FAIL: make $*"; exit 1; }; }

# run <name> <plusargs...>; sets RC, LOG and TX
run() {
    local name=$1; shift
    LOG=$LOGS/$name.log
    TX=$LOGS/$name.tx
    local extra=()
    [ "$JITTER" = 1 ] && extra+=("+jitter=11")
    [ "$TRACE" = 1 ] && extra+=("+trace=$LOGS/$name.fst")
    local t0=$SECONDS
    "$MODEL" "$@" "${extra[@]}" +txlog="$TX" +quiet >"$LOG" 2>&1
    RC=$?
    info "$name: rc=$RC, $(grep -ao 'cycles=[0-9]* wall=[0-9.]* s ([0-9]* kHz)' "$LOG" | tail -1), $((SECONDS - t0)) s, log $LOG"
}

has() { grep -aqF -- "$2" "$1"; }
txt() { tr -d '\r' <"$1"; }
no_overrun() { grep -aqE "UART16550: tx=[0-9]+ rx_pops=[0-9]+ rx_overruns=0 " "$1"; }

# line_rate <log> [rx]: every TX character (and with 'rx' every host RX byte)
# took exactly UART_CHAR cycles
line_rate() {
    local t r
    t=$(sed -nE 's/.*UART16550 line: TX ([0-9]+) chars at ([0-9]+)\.\.([0-9]+) cycles\/char.*/\1 \2 \3/p' "$1")
    set -- "$1" "${2:-}" $t
    [ "${4:-x}" = "$UART_CHAR" ] && [ "${5:-x}" = "$UART_CHAR" ] &&
        pass "UART TX line rate: ${3} chars, each $UART_CHAR cycles (16 x $UART_DIV x 10)" || fail "UART TX line rate: '${t}' (expected $UART_CHAR)"
    if [ "$2" = rx ]; then
        r=$(sed -nE 's/.*UART host RX: ([0-9]+) bytes sent at ([0-9]+)\.\.([0-9]+) cycles\/byte.*/\1 \2 \3/p' "$1")
        set -- $r
        [ "${2:-x}" = "$UART_CHAR" ] && [ "${3:-x}" = "$UART_CHAR" ] &&
            pass "UART host RX line rate: $1 bytes, each $UART_CHAR cycles" || fail "UART host RX line rate: '$r' (expected $UART_CHAR)"
    fi
}

common_checks() {   # $1 = log
    has "$1" "AXI protocol violations by the masters: 0" && pass "no AXI protocol violations (VALID/payload hold, W count, AxSIZE/BURST, 4 KB, len <= 15, ID, constants)" ||
        { fail "AXI protocol violations"; grep -a "VIOLATION" "$1" | head -5; }
    if [ -n "${TX:-}" ] && [ -f "$TX" ] && grep -aq "TRAP" "$TX"; then fail "TRAP on the console: $(grep -a TRAP "$TX" | head -1)"; fi
    if grep -aqE "ROM guard 0x[0-9a-f]+: writes below it=[1-9]" "$1"; then fail "write into the ROM image area"; fi
}

# ROM rebuilt from the sources (build/rom) and the end of its image area
rom_info() {
    mk rom ROM_CPU_HZ="$ROM_DEF_HZ" ROM_UART_BAUD="$ROM_DEF_BAUD"
    BSS_START=0x$(${CROSS}nm "$BUILD/rom/bootrom.elf" | awk '$3 == "_bss_start" { print $1 }')
    TEXT_END=$(${CROSS}objdump -h "$BUILD/rom/bootrom.elf" | awk '$2 == ".text" { printf "0x%x", strtonum("0x" $4) + strtonum("0x" $3) }')
    GUARD=(+rom_guard="$BSS_START")
}

hx() { printf 0x%08x "$1"; }
crc_of() { python3 -c 'import sys,zlib; print("0x%08x" % zlib.crc32(open(sys.argv[1],"rb").read()))' "$1"; }

# uart_stream <flash layout image> <out>: drop the 4-byte alignment padding
# between frames of uart_load.py --dry-run (on the UART the frames follow each
# other without padding, as uart_load.py sends them)
uart_stream() {
    python3 - "$1" "$2" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read()
out, off, n = bytearray(), 0, 0
while off + 24 <= len(d):
    magic, addr, size, entry, crc, hcrc = struct.unpack_from("<6I", d, off)
    assert magic == 0x4C565242, "bad magic at 0x%x" % off
    out += d[off:off + 24 + size]
    off += 24 + size
    off += -off % 4
    n += 1
open(sys.argv[2], "wb").write(out)
print(n)
PY
}

hello_frame() {
    mk hello
    python3 "$TOP/tools/uart_load.py" "$BUILD/hello/hello.elf" --dry-run "$FRAMES/hello.img" \
        >"$FRAMES/hello.uart_load.txt" 2>&1 || { echo "FAIL: uart_load.py --dry-run"; cat "$FRAMES/hello.uart_load.txt"; exit 1; }
    n=$(uart_stream "$FRAMES/hello.img" "$FRAMES/hello.frm")
    [ "$n" = 1 ] || { echo "FAIL: hello image has $n frames"; exit 1; }
    tail -c +25 "$FRAMES/hello.frm" >"$FRAMES/hello.payload"
    HELLO_SIZE=$(stat -c %s "$FRAMES/hello.payload")
}

ROM_EXP=(+expect="Atum A3 Nano VexiiRiscv boot ROM src-" +expect="$ROM_CLK_LINE"
         +expect="misa=0x40141101 mhartid=0x00000000" +expect="DDR test" +expect="PASS" +expect="Waiting for image")
HELLO_EXP=(+expect="Waiting for image" +expect="K" +expect="OK" +expect="Jumping to 0x80000000"
           +expect="Hello from SDRAM (Atum A3 Nano VexiiRiscv)" +expect="hart=0 a1=0x00000000 pc=0x8" +expect="blink 0")
MAXC_ROM=80000000

check_hello_log() {   # $1 = log
    has "$1" "RESULT: PASS" && pass "K, OK, Jumping to 0x80000000, Hello from SDRAM, hart=0 a1=0x00000000, blink 0" ||
        fail "hello run ($(grep -a 'RESULT\|missing' "$1" | head -2 | tr '\n' ' '))"
    has "$1" "check_mem: SDRAM model holds the image" && pass "SDRAM holds the payload at the first instruction fetch from SDRAM (fence; fence.i done)" ||
        fail "SDRAM content at the jump"
    no_overrun "$1" && pass "no UART RX overrun" || fail "UART RX overrun"
    common_checks "$1"
}

case $TEST in
rom-banner)
    mk model-soc; rom_info
    run rom-banner +rom="$ROM" "${ROM_EXP[@]}" "${GUARD[@]}" +fail_on=TRAP +fail_on=FAIL +max_cycles=$MAXC_ROM +post_cycles=20000
    info "ROM $ROM: $ROM_HZ Hz, $ROM_BAUD bd (from $ROM_SRC_OF) -> expected '$ROM_CLK_LINE', $UART_CHAR cycles/char"
    has "$LOG" "RESULT: PASS" && pass "banner, '$ROM_CLK_LINE', misa=0x40141101 (RV32IMA+S+U), mhartid=0, SDRAM test PASS, prompt" ||
        fail "banner run ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
    common_checks "$LOG"
    banner=$(txt "$TX" | grep -m1 "^Atum A3 Nano VexiiRiscv boot ROM")
    echo "$banner" | grep -qxE "Atum A3 Nano VexiiRiscv boot ROM src-[0-9a-f]{8}" && pass "banner '$banner'" || fail "banner format: '$banner'"
    txt "$TX" | grep -a "CPU \|misa\|DDR test\|Waiting" | sed 's/^/INFO:   ROM: /'
    tracked=$(python3 -c 'import sys,re; b=b"".join(int(l,16).to_bytes(4,"little") for l in open(sys.argv[1]) if re.match(r"^[0-9a-fA-F]{8}$",l.strip())); m=re.search(rb"src-[0-9a-f]{8}",b); print(m.group().decode() if m else "")' "$ROM")
    [ -n "$tracked" ] && [ "${banner##* }" = "$tracked" ] && pass "banner version = version in $ROM ($tracked)" || fail "banner '${banner##* }' vs image '$tracked'"
    if cmp -s <(grep -v '^@' "$BUILD/rom/bootrom.mem") <(grep -v '^@' "$ROM"); then
        pass "$ROM == ROM rebuilt from the current sources with CPU_HZ=$ROM_HZ UART_BAUD=$ROM_BAUD ($BUILD/rom/bootrom.mem)"
    else
        fail "$ROM differs from a rebuild of the current sources with CPU_HZ=$ROM_HZ UART_BAUD=$ROM_BAUD"
    fi
    clk=$(txt "$TX" | grep -m1 "^CPU [0-9]* Hz, UART")
    [ "$clk" = "$ROM_CLK_LINE" ] && pass "banner clock line == values computed from CPU_HZ/UART_BAUD: '$clk'" || fail "banner clock line '$clk' (expected '$ROM_CLK_LINE')"
    nw=$(sed -nE 's/.*ROM\/RAM writes=([0-9]+).*/\1/p' "$LOG")
    [ "${nw:-0}" -gt 0 ] && pass "pBus writes to the on-chip RAM at 0x0 (.bss, stack): $nw, all at or above _bss_start $BSS_START" || fail "no pBus writes at 0x0"
    has "$LOG" "UART16550: divisor $UART_DIV, LCR 0x03, $UART_CHAR cycles/char" &&
        pass "UART16550 init: divisor $UART_DIV, LCR 0x03 (8N1) -> 16 x $UART_DIV x 10 = $UART_CHAR cycles/char ($((ROM_HZ / (16 * UART_DIV))) bd)" ||
        fail "UART16550 divisor/LCR ($(grep -a 'divisor' "$LOG" | head -2))"
    grep -aqE "UART16550: .* IER=0x00 LCR=0x03 FCR=0x01" "$LOG" && pass "UART left polled: IER=0, LCR=0x03, FIFOs on (FCR 0x07 written, flush bits self-clearing)" ||
        fail "UART state at the end: $(grep -a 'UART16550: tx=' "$LOG")"
    line_rate "$LOG"
    grep -aqE "pBus: .* DECERR=0$" "$LOG" && grep -aqE "mBus: .* DECERR=0 " "$LOG" && pass "no DECERR on pBus/mBus" || fail "DECERR"
    grep -aqE "PIO: LED\[3:1\]=0x0, out bit 3=0" "$LOG" && pass "PIO_OUT: LEDs off, soft reset bit 0 (SDRAM test passed)" || fail "PIO_OUT: $(grep -a 'PIO: ' "$LOG")"
    grep -a "pBus: reads=\|mBus: AR=\|UART16550: tx=" "$LOG" | sed 's/^.*: \(.Bus\|UART16550\)/INFO:   \1/'
    ;;
rom-variants)
    # each <Hz>:<bd>: ROM rebuilt with CPU_HZ / UART_BAUD (build/rom-<Hz>-<bd>),
    # banner + prompt + divisor + TX line rate, then a hello load at the
    # same rate (host RX line rate); the variants.mk image must equal the
    # tracked bootrom-125.mem
    mk model-soc hello; hello_frame
    V125="$(mkvar VARIANT_125_HZ):$(mkvar VARIANT_125_BAUD)"
    for hb in ${ROM_VARIANTS:-$V125 133333333:115200 125000000:115200}; do
        rom_params "${hb%%:*}" "${hb##*:}"
        mk rom-var VAR_HZ="$ROM_HZ" VAR_BAUD="$ROM_BAUD"
        VDIR=$BUILD/rom-$ROM_HZ-$ROM_BAUD; tag=$ROM_HZ-$ROM_BAUD
        info "variant $tag: expected '$ROM_CLK_LINE', $UART_CHAR cycles/char"
        if [ "$hb" = "$V125" ]; then
            cmp -s <(grep -v '^@' "$VDIR/bootrom.mem") <(grep -v '^@' "$TOP/hw/bootrom/bootrom-125.mem") &&
                pass "[$tag] tracked hw/bootrom/bootrom-125.mem == rebuild with the variants.mk parameters" ||
                fail "[$tag] tracked hw/bootrom/bootrom-125.mem differs from a rebuild with CPU_HZ=$ROM_HZ UART_BAUD=$ROM_BAUD"
        fi
        run "rom-var-$tag" +rom="$VDIR/bootrom.mem" +expect="Atum A3 Nano VexiiRiscv boot ROM src-" \
            +expect="$ROM_CLK_LINE" +expect="DDR test" +expect="PASS" +expect="Waiting for image" \
            +fail_on=TRAP +fail_on=FAIL +max_cycles=$MAXC_ROM +post_cycles=20000
        has "$LOG" "RESULT: PASS" && pass "[$tag] banner '$ROM_CLK_LINE', SDRAM test PASS, prompt" ||
            fail "[$tag] banner run ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
        has "$LOG" "UART16550: divisor $UART_DIV, LCR 0x03, $UART_CHAR cycles/char" &&
            pass "[$tag] UART16550 programmed with divisor $UART_DIV ($UART_CHAR cycles/char)" || fail "[$tag] divisor $UART_DIV not programmed: $(grep -a 'UART16550: divisor' "$LOG" | head -2)"
        line_rate "$LOG"
        common_checks "$LOG"
        run "rom-var-hello-$tag" +rom="$VDIR/bootrom.mem" +rx="$FRAMES/hello.frm" +rx_proto "${HELLO_EXP[@]}" \
            +check_mem=0x80000000:"$FRAMES/hello.payload" +fail_on=TRAP +fail_on="CRC ERR" +fail_on="E " \
            +tx_end='Jumping to 0x80000000\r\n' +max_cycles=$MAXC_ROM +post_cycles=2000
        check_hello_log "$LOG"
        line_rate "$LOG" rx
    done
    ;;
rom-hello)
    mk model-soc hello; rom_info; hello_frame
    info "uart_load.py: $(tr '\n' ' ' <"$FRAMES/hello.uart_load.txt")"
    run rom-hello +rom="$ROM" +rx="$FRAMES/hello.frm" +rx_proto "${HELLO_EXP[@]}" "${GUARD[@]}" \
        +check_mem=0x80000000:"$FRAMES/hello.payload" +fail_on=TRAP +fail_on="CRC ERR" +fail_on="E " \
        +tx_end='Jumping to 0x80000000\r\n' +max_cycles=$MAXC_ROM +post_cycles=2000
    check_hello_log "$LOG"
    line_rate "$LOG" rx
    has "$LOG" "tx_end: last character left the UART before the jump" &&
        pass "TEMT before the jump: 'Jumping to 0x80000000\\r\\n' completely sent before the first fetch from SDRAM" ||
        fail "UART TX not drained at the jump ($(grep -a 'first instruction fetch from SDRAM' "$LOG"))"
    sl="UART: segment 1: 0x80000000 + $HELLO_SIZE B, crc $(crc_of "$FRAMES/hello.payload"), last"
    txt "$TX" | grep -aqxF "$sl" && pass "one-frame image: '$sl' after OK" || fail "no line '$sl'"
    [ "$(txt "$TX" | grep -ac 'Jumping to')" = 1 ] && pass "exactly one 'Jumping'" || fail "jump count"
    grep -aq "PIO_OUT write 0x0000000[124] " "$LOG" && pass "hello writes LED[3:1] through PIO_OUT (bit 3 never set: $(grep -ac 'soft reset bit 3=1' "$LOG") writes with bit 3)" || fail "no LED write by hello"
    grep -aq "soft reset bit 3=1" "$LOG" && fail "PIO_OUT bit 3 written during rom-hello" || true
    txt "$TX" | grep -a "Hello\|hart=\|blink" | sed 's/^/INFO:   console: /'
    grep -a "mBus: AR=\|pBus: reads=" "$LOG" | sed 's/^.*: \(.Bus\)/INFO:   \1/'
    ;;
rom-neg)
    mk model-soc hello; rom_info; hello_frame
    P=$FRAMES/hello.payload
    python3 -c 'import random,sys; r=random.Random(9); open(sys.argv[1],"wb").write(bytes(r.getrandbits(8) for _ in range(64)))' "$FRAMES/p64.bin"
    MF="python3 $SIM_DIR/scripts/mkframe.py"
    E=$((0x83FFF000))
    $MF "$FRAMES/n1.frm" --payload "$FRAMES/p64.bin" --bad-hdr-crc                          # E hdr-crc
    $MF "$FRAMES/n2.frm" --payload "$FRAMES/p64.bin" --addr 0x70000000                      # E range (below)
    $MF "$FRAMES/n3.frm" --payload "$FRAMES/p64.bin" --addr $((E - 63)) --entry 0xffffffff  # E range (ends 0x83FFF001)
    $MF "$FRAMES/n4.frm" --payload "$FRAMES/p64.bin" --addr $E --entry 0xffffffff           # E range (starts at 0x83FFF000)
    $MF "$FRAMES/n5.frm" --allow-empty --addr 0x80000000                                    # E size
    $MF "$FRAMES/n6.frm" --payload "$FRAMES/p64.bin" --entry $((0x80000000 + 0x100))        # E entry (outside)
    $MF "$FRAMES/n7.frm" --payload "$FRAMES/p64.bin" --entry 0x80000002                     # E entry (misaligned)
    $MF "$FRAMES/n8.frm" --payload "$FRAMES/p64.bin" --bad-data-crc                         # CRC ERR
    $MF "$FRAMES/n9.frm" --payload "$FRAMES/p64.bin"                                        # E overrun (injected)
    $MF "$FRAMES/c1.frm" --payload "$FRAMES/p64.bin" --addr 0x80100000 --entry 0xffffffff   # OK, more follow
    $MF "$FRAMES/bm.frm" --payload "$FRAMES/p64.bin" --bad-magic                            # -> E magic
    $MF "$FRAMES/edge.frm" --payload "$FRAMES/p64.bin" --addr $((E - 64)) --entry 0xffffffff  # ends exactly at 0x83FFF000: OK
    $MF "$FRAMES/hello2.frm" --payload "$P"
    cmp -s "$FRAMES/hello2.frm" "$FRAMES/hello.frm" && pass "mkframe.py frame == uart_load.py --dry-run frame (hello)" || fail "mkframe.py and uart_load.py frames differ"
    # host side: uart_load.py refuses the out-of-range images, accepts the edge
    for a in $((E - 63)) $E 0x70000000; do
        python3 "$TOP/tools/uart_load.py" "$FRAMES/p64.bin" --addr $a --dry-run "$FRAMES/ul-neg.img" >"$FRAMES/ul-neg.txt" 2>&1 &&
            fail "uart_load.py accepted load $(hx $a) + 64 B" || pass "uart_load.py refuses load $(hx $a) + 64 B: $(tail -1 "$FRAMES/ul-neg.txt")"
    done
    python3 "$TOP/tools/uart_load.py" "$FRAMES/p64.bin" --addr $((E - 64)) --dry-run "$FRAMES/ul-edge.img" >"$FRAMES/ul-edge.txt" 2>&1 &&
        pass "uart_load.py accepts load $(hx $((E - 64))) + 64 B (ends at 0x83fff000)" || fail "uart_load.py refuses the edge frame: $(tail -1 "$FRAMES/ul-edge.txt")"
    # frame 8 (0-based) gets a line overrun after payload byte 10
    python3 "$SIM_DIR/scripts/mkframe.py" --cat "$FRAMES/neg.frm" "$FRAMES"/n{1,2,3,4,5,6,7,8,9}.frm \
        "$FRAMES/c1.frm" "$FRAMES/bm.frm" "$FRAMES/edge.frm" "$FRAMES/hello.frm"
    python3 -c 'import sys; open(sys.argv[1],"wb").write(open(sys.argv[2],"rb").read()[24:])' "$FRAMES/edge.payload" "$FRAMES/edge.frm"
    run rom-neg +rom="$ROM" +rx="$FRAMES/neg.frm" +rx_proto +rx_send_rest +rx_oe_at=8:10 "${GUARD[@]}" \
        +expect="E hdr-crc" +expect="E range" +expect="E range" +expect="E range" +expect="E size" +expect="E entry" +expect="E entry" \
        +expect="CRC ERR" +expect="E overrun" +expect="more follow" +expect="E magic" \
        +expect="UART: segment 1: 0x83ffefc0 + 64 B" +expect="UART: segment 2: 0x80000000 + $HELLO_SIZE B" \
        +expect="Jumping to 0x80000000" +expect="Hello from SDRAM" +expect="hart=0 a1=0x00000000" \
        +check_mem=0x80000000:"$P" +check_mem=$((E - 64)):"$FRAMES/edge.payload" +fail_on=TRAP \
        +max_cycles=250000000 +post_cycles=2000
    has "$LOG" "RESULT: PASS" && pass "error sequence, then the edge frame + hello: Jumping, Hello from SDRAM" || fail "negative sequence ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
    for r in "E hdr-crc:bad header CRC" "E range:range (3x)" "E size:size 0" "E entry:entry outside / misaligned (2x)" "E magic:bad magic after a non-last frame"; do
        pat=${r%%:*}; what=${r#*:}
        n=$(grep -ac "host: header rejected: $pat\$" "$LOG")
        info "  '$pat' rejections: $n ($what)"
    done
    [ "$(grep -ac 'host: header rejected: E range$' "$LOG")" = 3 ] && pass "E range for load 0x70000000, for 0x83ffefc1+64 (ends 1 B above 0x83FFF000) and for 0x83fff000+64" || fail "E range count"
    [ "$(grep -ac 'host: header rejected: E entry$' "$LOG")" = 2 ] && pass "E entry for an entry outside the image and a misaligned one" || fail "E entry count"
    has "$LOG" "host: header rejected: E hdr-crc" && pass "bad header CRC -> 'E hdr-crc' before the payload" || fail "E hdr-crc"
    has "$LOG" "host: header rejected: E size" && pass "size 0 -> 'E size'" || fail "E size"
    has "$LOG" "host: CRC ERR" && pass "corrupted payload CRC -> 'CRC ERR'" || fail "CRC ERR"
    has "$LOG" "host: aborted: E overrun" && pass "line overrun (LSR.OE) injected during the payload -> 'E overrun'" || fail "E overrun"
    has "$LOG" "host: header rejected: E magic" && pass "non-last frame OK, then a bad magic -> 'E magic' (segments discarded)" || fail "E magic"
    has "$LOG" "check_mem: SDRAM model holds the image (all 2 regions)" && pass "SDRAM: hello and the 64 B frame ending exactly at 0x83FFF000" || fail "SDRAM content"
    [ "$(txt "$TX" | grep -ac 'Jumping to')" = 1 ] && pass "exactly one jump" || fail "jump count"
    nrest=$(grep -ac "keeps sending the rest" "$LOG")
    [ "$nrest" -ge 7 ] && pass "rest of each rejected frame sent ($nrest x) and drained by the ROM" || fail "rest of rejected frames: $nrest"
    txt "$TX" >"$LOGS/rom-neg.txt"
    bad=$(awk '/^K?(E |CRC ERR)/ { getline nxt; if (nxt != "Waiting for image on UART (h = help)") print "after [" $0 "]: [" nxt "]" }' "$LOGS/rom-neg.txt")
    [ -z "$bad" ] && pass "after every error the next console line is the prompt" || fail "unexpected output after an error: $bad"
    QUIET=$((ROM_HZ / 20)); nq=0
    while read -r q; do
        nq=$((nq + 1))
        [ "$q" -ge "$QUIET" ] || fail "prompt after only $q cycles of RX silence (< $QUIET = 50 ms)"
    done < <(sed -nE 's/.*prompt ([0-9]+) cycles after the last RX byte.*/\1/p' "$LOG")
    pass "prompt after >= 50 ms of RX silence ($nq prompts checked)"
    grep -aq "LED\[3:1\]=0x4" "$LOG" && pass "LED3 (error) set on a rejection (PIO_OUT 0x4 seen)" || info "no PIO_OUT write with only LED3"
    common_checks "$LOG"
    ;;
rom-load)
    mk model-soc hello; rom_info
    # (a) 3-segment ELF: hello + two blobs (odd sizes, the second at an
    #     unaligned address) linked at 0x80100000 / 0x80200003
    python3 - "$FRAMES" <<'PY'
import random, sys
r = random.Random(17)
open(sys.argv[1] + "/s1.payload", "wb").write(r.randbytes(1001))
open(sys.argv[1] + "/s2.payload", "wb").write(r.randbytes(2050))
open(sys.argv[1] + "/guard3.bin", "wb").write(b"\xcc" * 3)
PY
    cat >"$FRAMES/blobs.S" <<EOF
    .section .blob1, "a"
    .incbin "$FRAMES/s1.payload"
    .section .blob2, "a"
    .incbin "$FRAMES/s2.payload"
EOF
    ${CROSS}gcc -march=rv32ima_zicsr_zifencei -mabi=ilp32 -c "$FRAMES/blobs.S" -o "$FRAMES/blobs.o"
    ${CROSS}gcc -march=rv32ima_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles -static \
        -T "$TOP/hw/bootrom/examples/hello/hello.ld" -Wl,--no-warn-rwx-segments \
        -Wl,--section-start=.blob1=0x80100000 -Wl,--section-start=.blob2=0x80200003 \
        "$BUILD"/hello/{start,main,uart,string}.o "$FRAMES/blobs.o" -lgcc -o "$FRAMES/seg3.elf" \
        2>"$FRAMES/seg3.ld.txt" || { echo "FAIL: link seg3.elf: $(cat "$FRAMES/seg3.ld.txt")"; exit 1; }
    python3 "$TOP/tools/uart_load.py" "$FRAMES/seg3.elf" --dry-run "$FRAMES/seg3.img" >"$FRAMES/seg3.uart_load.txt" 2>&1 ||
        { echo "FAIL: uart_load.py seg3"; cat "$FRAMES/seg3.uart_load.txt"; exit 1; }
    sed 's/^/INFO:   /' "$FRAMES/seg3.uart_load.txt"
    n=$(uart_stream "$FRAMES/seg3.img" "$FRAMES/seg3.frm")
    [ "$n" = 3 ] && pass "uart_load.py --dry-run: 3 frames (2 x entry 0xFFFFFFFF, last with entry 0x80000000)" || fail "seg3 image has $n frames"
    python3 - "$FRAMES" <<'PY'
import struct, sys
d = open(sys.argv[1] + "/seg3.frm", "rb").read()
off = 0
while off < len(d):
    m, a, s, e, c, h = struct.unpack_from("<6I", d, off)
    if e != 0xFFFFFFFF:
        open(sys.argv[1] + "/seg3-last.payload", "wb").write(d[off + 24:off + 24 + s])
    off += 24 + s
PY
    run load-seg +rom="$ROM" +rx="$FRAMES/seg3.frm" +rx_proto "${GUARD[@]}" \
        +expect="OK" +expect="UART: segment 1: 0x80100000 + 1001 B, crc $(crc_of "$FRAMES/s1.payload"), more follow" \
        +expect="OK" +expect="UART: segment 2: 0x80200003 + 2050 B, crc $(crc_of "$FRAMES/s2.payload"), more follow" \
        +expect="OK" +expect="UART: segment 3: 0x80000000 + " +expect=", last" +expect="Jumping to 0x80000000" \
        +expect="Hello from SDRAM" +expect="blink 0" \
        +check_mem=0x80100000:"$FRAMES/s1.payload" +check_mem=0x80200003:"$FRAMES/s2.payload" \
        +check_mem=0x80000000:"$FRAMES/seg3-last.payload" +check_mem=0x801003e9:"$FRAMES/guard3.bin" \
        +check_mem=0x80200000:"$FRAMES/guard3.bin" +check_mem=0x80200805:"$FRAMES/guard3.bin" \
        +fail_on=TRAP +fail_on="E " +fail_on="CRC ERR" +max_cycles=$((MAXC_ROM + 5000 * UART_CHAR)) +post_cycles=2000
    has "$LOG" "RESULT: PASS" && pass "3 frames: K/OK/segment line x3, one jump, Hello from SDRAM" || fail "load-seg ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
    has "$LOG" "check_mem: SDRAM model holds the image (all 6 regions)" && pass "SDRAM: every segment equals its payload, 3 B after s1 and 3 B before/after s2 still 0xCC" ||
        { fail "SDRAM content"; grep -a "check_mem" "$LOG" | sed 's/^/  /'; }
    [ "$(txt "$TX" | grep -ac 'Jumping to')" = 1 ] && pass "exactly one jump (after the last frame)" || fail "jump count"
    no_overrun "$LOG" && pass "no RX overrun" || fail "RX overrun"
    line_rate "$LOG" rx
    common_checks "$LOG"
    # (b) 70 KB frame, flow controlled: the '.' block handshake and the
    #     receive loop cost of the ROM
    B=$BUILD/hello/hello.bin
    [ -f "$FRAMES/load70k.frm" ] || python3 "$SIM_DIR/scripts/mkframe.py" "$FRAMES/load70k.frm" --payload "$B" \
        --pad-to 71680 --seed 3 --payload-out "$FRAMES/load70k.payload"
    run load-flow +rom="$ROM" +rx_cycles=0 +rom_text_end="$TEXT_END" "${GUARD[@]}" \
        +rx="$FRAMES/load70k.frm" +rx_proto "${HELLO_EXP[@]}" +check_mem=0x80000000:"$FRAMES/load70k.payload" \
        +fail_on=TRAP +fail_on="E " +fail_on="CRC ERR" +max_cycles=200000000 +post_cycles=2000
    has "$LOG" "RESULT: PASS" && pass "70 KB frame flow controlled: '.', OK, jump, hello" || fail "load-flow ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
    has "$LOG" "check_mem: SDRAM model holds the image" && pass "load-flow: SDRAM content (71680 B)" || fail "load-flow: SDRAM content"
    grep -aqE "UART host: frames=1 OK=1 rejected=0 dots=1" "$LOG" && pass "one '.' after the first 64 KB block, host waited for it" || fail "dots: $(grep -a 'UART host:' "$LOG")"
    no_overrun "$LOG" && pass "load-flow: no RX overrun" || fail "load-flow: RX overrun"
    common_checks "$LOG"
    grep -a "UART payload RX\|pBus per payload byte" "$LOG" | sed 's/^.*: \(UART payload RX\|pBus per payload byte\)/INFO:   \1/'
    avg=$(sed -nE 's/.*UART payload RX: [0-9]+ bytes, ([0-9.]+) cycles\/byte avg.*/\1/p' "$LOG")
    awk -v a="${avg:-99999}" -v b="$UART_CHAR" 'BEGIN { exit !(a < b / 4) }' &&
        pass "receive loop $avg cycles/byte < 1/4 of the character time $UART_CHAR cycles" || fail "receive loop ${avg:-?} cycles/byte"
    ;;
rom-reset)
    mk model-soc; rom_info
    printf 'h?r' >"$FRAMES/cmd-hr.bin"
    run rom-reset +rom="$ROM" +rx="$FRAMES/cmd-hr.bin" +rx_after="Waiting for image on UART (h = help)"$'\r\n' "${GUARD[@]}" \
        "${ROM_EXP[@]}" +expect="Commands:" +expect="  r  reset the SoC" +expect="Waiting for image" +expect="Resetting the SoC"$'\r\n' \
        "${ROM_EXP[@]}" +expect_n="Atum A3 Nano VexiiRiscv boot ROM src-:2" +expect_n="Resetting the SoC:1" \
        +srst_max=1 +fail_on=TRAP +fail_on=FAIL +max_cycles=$((MAXC_ROM * 2)) +post_cycles=20000
    has "$LOG" "RESULT: PASS" && pass "h (help), ? (prompt), r: 'Resetting the SoC', banner + SDRAM test + prompt again" ||
        fail "rom-reset ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
    grep -aqE "PIO_OUT write 0x0000000[89a-f] .*soft reset bit 3=1" "$LOG" && pass "ROM writes PIO_OUT bit 3: $(grep -a 'soft reset bit 3=1' "$LOG" | head -1 | sed 's/^.*PIO_OUT/PIO_OUT/')" || fail "no PIO_OUT bit 3 write"
    grep -aqE "SoC reset #1: .*UART TX characters lost: 0;" "$LOG" && pass "'Resetting the SoC' fully sent before the reset (uart_flush_tx: 0 characters lost)" ||
        fail "characters lost at the reset: $(grep -a 'SoC reset #1:' "$LOG")"
    grep -aqE "SoC reset #1: .*\(0 of the [0-9]+ image bytes below 0x[0-9a-f]+ differ" "$LOG" && pass "on-chip ROM image unchanged at the reset (no write below _bss_start; warm boot from the same image)" ||
        fail "ROM image modified before the reset: $(grep -a 'SoC reset #1:' "$LOG")"
    grep -aqE "PIO: .*SoC resets=1$" "$LOG" && pass "exactly one SoC reset" || fail "SoC resets: $(grep -a 'PIO: ' "$LOG")"
    [ "$(txt "$TX" | grep -ac '^DDR test .*PASS')" = 2 ] && pass "SDRAM test PASS in both boots" || fail "SDRAM test count"
    grep -a "SoC reset\|PIO_OUT write" "$LOG" | sed 's/^\[TB\] */INFO:   /' | head -8
    common_checks "$LOG"
    ;;
axi-w-before-aw)
    mk model-soc hello; rom_info; hello_frame
    for v in "wbaw-m1:+jitter=3 +m_aw_mode=1 +p_aw_mode=1" \
             "wbaw-m2:+jitter=5 +m_aw_mode=2 +p_aw_mode=1" \
             "wbaw-ooo:+jitter=7 +m_aw_mode=1 +m_r_ooo +mem_lat=30" \
             "wbaw-wnaw:+jitter=9 +m_w_needs_aw"; do
        name=${v%%:*}; args=${v#*:}
        # shellcheck disable=SC2086
        run "$name" +rom="$ROM" +rx="$FRAMES/hello.frm" +rx_proto "${ROM_EXP[@]}" "${GUARD[@]}" \
            +expect="K" +expect="OK" +expect="Jumping to 0x80000000" +expect="Hello from SDRAM" +expect="hart=0 a1=0x00000000" \
            +check_mem=0x80000000:"$FRAMES/hello.payload" +fail_on=TRAP +fail_on="E " +fail_on="CRC ERR" +fail_on=FAIL \
            +max_cycles=$((MAXC_ROM * 2)) +post_cycles=2000 $args
        has "$LOG" "RESULT: PASS" && pass "$name ($args): ROM banner + SDRAM test + hello" ||
            { fail "$name ($args): $(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' ')"; grep -a "state:" "$LOG" | sed 's/^/  /'; }
        has "$LOG" "check_mem: SDRAM model holds the image" && pass "$name: SDRAM content at the jump" || fail "$name: SDRAM content"
        common_checks "$LOG"
        grep -a "mBus: AR=\|pBus: reads=" "$LOG" | sed 's/^.*: \(.Bus\)/INFO:   \1/'
    done
    n1=$(sed -nE 's/.*mBus: .*W-before-AW bursts=([0-9]+).*/\1/p' "$LOGS/wbaw-m1.log")
    n2=$(sed -nE 's/.*AW-after-WLAST=([0-9]+).*/\1/p' "$LOGS/wbaw-m2.log")
    np=$(sed -nE 's/.*pBus: .*W-before-AW=([0-9]+).*/\1/p' "$LOGS/wbaw-m1.log")
    no=$(sed -nE 's/.*out-of-order R bursts=([0-9]+).*/\1/p' "$LOGS/wbaw-ooo.log")
    mi=$(sed -nE 's/.*cycles with >=2 read IDs outstanding=([0-9]+).*/\1/p' "$LOGS/wbaw-ooo.log")
    [ "${n1:-0}" -gt 0 ] && pass "mode 1 exercised: $n1 mBus write bursts started with W before AW" || fail "mode 1: no W-before-AW burst"
    [ "${n2:-0}" -gt 0 ] && pass "mode 2 exercised: $n2 mBus AWs accepted only after WLAST" || fail "mode 2: no AW after WLAST"
    [ "${np:-0}" -gt 0 ] && pass "pBus: $np writes with W accepted before AW" || fail "pBus: no W-before-AW write"
    if [ "${no:-0}" -gt 0 ]; then pass "out-of-order mBus read bursts exercised ($no bursts, $mi cycles with 2 read IDs outstanding)"
    else info "out-of-order mode not exercised: cycles with >= 2 read IDs outstanding = ${mi:-?}"; fi
    ;;
timer)
    mk model-soc soc-progs
    run timer +rom="$BUILD/prog/timer.bin" +max_cycles=5000000
    [ "$RC" = 0 ] && has "$TX" "TIMER PASS" && pass "timer program: all subtests TA..TG PASS" || fail "timer program"
    txt "$TX" | grep -a "^T[A-G]\|^reset" | sed 's/^/INFO:   /'
    common_checks "$LOG"
    ;;
plic)
    mk model-soc soc-progs
    run plic +rom="$BUILD/prog/plic.bin" +max_cycles=5000000
    [ "$RC" = 0 ] && has "$TX" "PLIC PASS" && pass "PLIC program on the altera_16550_uart model (level irq, PLIC #1): all subtests PA..PH PASS" || fail "PLIC program"
    txt "$TX" | grep -a "^P[A-H]\|^priority\|^UART irq" | sed 's/^/INFO:   /'
    common_checks "$LOG"
    ;;
mtopi)
    mk model-soc soc-progs
    run mtopi +rom="$BUILD/prog/mtopi.bin" +max_cycles=2000000
    [ "$RC" = 0 ] && has "$TX" "MTOPI PASS" && pass "mtopi program: all subtests MA..MG PASS" || fail "mtopi program"
    txt "$TX" | grep -a "^M[A-G] " | sed 's/^/INFO:   /'
    common_checks "$LOG"
    ;;
opensbi|opensbi-reboot)
    # E4-VS: OpenSBI generic fw_payload preloaded into the SDRAM model at
    # 0x80000000, stub ROM with the hand-over state of the real ROM (M-mode,
    # a0 = 0, a1 = 0). The bus variants run in parallel (one model process
    # each). The console runs at the line rate of the divisor OpenSBI
    # programs (16 x divisor x 10 cycles/char) unless OSBI_TX_CYCLES is set.
    # Timer and console expectations come from the DTB embedded in the
    # firmware (see osbi_params below), not from the boot ROM.
    MAXC_OSBI=${OSBI_MAX_CYCLES:-200000000}
    if [ "$TEST" = opensbi ]; then
        if [ ! -f "$OSBI_FW" ]; then
            echo "SKIP: opensbi: $OSBI_FW not found (OpenSBI is built in E4; set OSBI_FW=<fw_payload.bin>)"
            exit 0
        fi
        FW=$OSBI_FW
        FW_ELF=${OSBI_ELF:-$(dirname "$OSBI_FW")/../../../fw_payload.elf}
        STUB=$BUILD/prog/opensbi_stub.bin
        VARIANTS=${OSBI_VARIANTS:-base jitter ooo jitter-ooo}
        mk model-soc opensbi-stub
    else
        $MAKE --no-print-directory -s -C "$SIM_DIR" opensbi-variants >"$LOGS/opensbi-variants-build.txt" 2>&1 ||
            { echo "FAIL: make opensbi-variants"; tail -20 "$LOGS/opensbi-variants-build.txt"; exit 1; }
        CP=$BUILD/osbi-copy
        if [ -f "$OSBI_FW" ]; then
            cmp -s "$CP/build-shutdown/fw_payload.bin" "$OSBI_FW" &&
                pass "copy of sw/opensbi rebuilt with default options = OSBI_FW byte for byte (md5 $(md5sum <"$OSBI_FW" | cut -c1-8))" ||
                fail "rebuild of the sw/opensbi copy differs from OSBI_FW ($(md5sum <"$CP/build-shutdown/fw_payload.bin" | cut -c1-8) vs $(md5sum <"$OSBI_FW" | cut -c1-8))"
        fi
        grep -a "PAYLOAD_SRST\|Payload end" "$LOGS/opensbi-variants-build.txt" | head -2 | sed 's/^/INFO:   /'
        FW=$CP/build-reboot/fw_payload.bin
        FW_ELF=$CP/build-reboot/fw_payload.elf
        STUB=$BUILD/prog/opensbi_stub_led.bin
        VARIANTS=${OSBI_VARIANTS:-base jitter}
        mk model-soc opensbi-stub
    fi
    # osbi_params: timebase-frequency, UART clock-frequency / current-speed
    # of the DTB built with the firmware; the DTB must be embedded in FW
    if [ "$TEST" = opensbi ]; then DTB=${OSBI_DTB:-$(dirname "$OSBI_FW")/../../../atum-vexii.dtb}
    else DTB=$CP/build-reboot/atum-vexii.dtb; fi
    [ -f "$DTB" ] || { echo "FAIL: DTB $DTB not found (set OSBI_DTB)"; exit 1; }
    python3 -c 'import sys; d=open(sys.argv[1],"rb").read(); sys.exit(0 if len(d) > 64 and d in open(sys.argv[2],"rb").read() else 1)' "$DTB" "$FW" &&
        pass "DTB $DTB ($(stat -c %s "$DTB") B) is embedded byte for byte in $(basename "$FW")" ||
        fail "DTB $DTB is not embedded in $FW: expectations would not describe the firmware"
    SER=$(fdtget "$DTB" /aliases serial0)
    OSBI_TB=$(fdtget "$DTB" /cpus timebase-frequency)
    OSBI_UCLK=$(fdtget "$DTB" "$SER" clock-frequency)
    OSBI_BAUD=$(fdtget "$DTB" "$SER" current-speed)
    case "$OSBI_TB:$OSBI_UCLK:$OSBI_BAUD" in
        *[!0-9:]*|:*|*::*|*:) echo "FAIL: DTB values: timebase '$OSBI_TB', $SER clock-frequency '$OSBI_UCLK' current-speed '$OSBI_BAUD'"; exit 1 ;;
    esac
    # lib/utils/serial/uart8250.c: bdiv = (in_freq + 8 * baud) / (16 * baud)
    UART_DIV=$(((OSBI_UCLK + 8 * OSBI_BAUD) / (16 * OSBI_BAUD)))
    UART_CHAR=$((16 * UART_DIV * 10))
    info "DTB: timebase-frequency $OSBI_TB, $SER clock-frequency $OSBI_UCLK, current-speed $OSBI_BAUD -> divisor $UART_DIV ($((OSBI_UCLK / (16 * UART_DIV))) bd), $UART_CHAR cycles/char"
    [ "$OSBI_UCLK" = "$OSBI_TB" ] && pass "DTB: UART clock-frequency == timebase-frequency ($OSBI_TB, one clock domain)" ||
        fail "DTB: UART clock-frequency $OSBI_UCLK != timebase-frequency $OSBI_TB"
    stdout=$(fdtget "$DTB" /chosen stdout-path 2>/dev/null)
    bootargs=$(fdtget "$DTB" /chosen bootargs 2>/dev/null)
    case "$stdout" in *:${OSBI_BAUD}n8) pass "DTB stdout-path '$stdout' matches current-speed $OSBI_BAUD" ;; *) fail "DTB stdout-path '$stdout' vs current-speed $OSBI_BAUD" ;; esac
    case " $bootargs " in *" console=ttyS0,$OSBI_BAUD "*) pass "DTB bootargs '$bootargs' matches current-speed $OSBI_BAUD" ;;
        *) fail "DTB bootargs '$bootargs' vs current-speed $OSBI_BAUD" ;; esac
    OSBI_CH=$UART_CHAR; OSBI_UART=(); OSBI_DIVMSG="UART16550: divisor $UART_DIV, LCR 0x03, $UART_CHAR cycles/char"
    if [ -n "${OSBI_TX_CYCLES:-}" ]; then
        OSBI_CH=$OSBI_TX_CYCLES; OSBI_UART=(+tx_cycles="$OSBI_TX_CYCLES")
        OSBI_DIVMSG="UART16550: divisor $UART_DIV, LCR 0x03, $OSBI_TX_CYCLES cycles/char (fixed by +tx_cycles)"
        info "fast console: +tx_cycles=$OSBI_TX_CYCLES (the divisor written by OpenSBI is checked, the line rate is not $UART_CHAR)"
    fi
    PL=0x80400000
    if [ -f "$FW_ELF" ]; then
        pl=$(${CROSS}nm "$FW_ELF" | awk '$3 == "payload_bin" { print $1 }')
        fe=$(${CROSS}nm "$FW_ELF" | awk '$3 == "_fw_end" { print $1 }')
        [ -n "$pl" ] && PL=0x$pl
        info "$(basename "$FW") $(stat -c %s "$FW") B md5 $(md5sum <"$FW" | cut -c1-8); ELF $FW_ELF: _fw_end 0x$fe, payload_bin $PL"
    else
        info "$(basename "$FW") $(stat -c %s "$FW") B md5 $(md5sum <"$FW" | cut -c1-8); no ELF, payload expected at $PL"
    fi

    declare -A PIDS
    for v in $VARIANTS; do
        case $v in
        base)       vargs=() ;;
        jitter)     vargs=(+jitter=11) ;;
        ooo)        vargs=(+m_r_ooo +mem_lat=30) ;;
        jitter-ooo) vargs=(+jitter=23 +m_r_ooo +mem_lat=30) ;;
        *) echo "unknown variant $v"; exit 2 ;;
        esac
        name=$TEST-$v; [ -n "${OSBI_TX_CYCLES:-}" ] && name=$name-fast
        [ "$TRACE" = 1 ] && vargs+=(+trace="$LOGS/$name.fst")
        if [ "$TEST" = opensbi ]; then
            # default payload: SRST shutdown -> not supported, returns
            targs=(+expect="OpenSBI v1.4" +expect="Platform Timer Device" +expect="PAYLOAD RESULT: " +expect="SRST returned" +expect=$'\n'
                   +post_cycles=20000 +srst_max=0)
        else
            # PAYLOAD_SRST=reboot: syscon-reboot sets PIO_OUT bit 3, the SoC
            # resets, the image is loaded again (+srst_reload_ddr, as the boot
            # ROM does over the UART on the board), OpenSBI boots a second time
            targs=(+expect="PAYLOAD RESULT: PASS" +expect="SRST: system_reset(cold reboot)" +expect="OpenSBI v1.4"
                   +expect="Platform Reboot Device" +expect=$'\n' +expect_n="OpenSBI v1.4:2"
                   +srst_reload_ddr +srst_max=1 +post_cycles=1000 +fail_on="SRST returned")
        fi
        "$MODEL" +rom="$STUB" +ddr_load=0x80000000:"$FW" "${OSBI_UART[@]}" "${targs[@]}" \
            +fail_on="unhandled local interrupt" +fail_on="UNEXPECTED S-MODE TRAP" +fail_on="[FAIL]" \
            +max_cycles="$MAXC_OSBI" +txlog="$LOGS/$name.tx" +quiet "${vargs[@]}" >"$LOGS/$name.log" 2>&1 &
        PIDS[$v]=$!
        info "$name started: ${vargs[*]:-(no bus options)}"
    done
    t0=$SECONDS
    for v in $VARIANTS; do
        wait "${PIDS[$v]}"; RCV=$?
        name=$TEST-$v; [ -n "${OSBI_TX_CYCLES:-}" ] && name=$name-fast
        LOG=$LOGS/$name.log; TX=$LOGS/$name.tx
        info "$name: rc=$RCV, $(grep -ao 'cycles=[0-9]* wall=[0-9.]* s ([0-9]* kHz)' "$LOG" | tail -1), log $LOG"
        T=$(tr -d '\r' <"$TX")
        line() { echo "$T" | grep -a -m1 "^$1" ; }
        val() { line "$1" | sed 's/^[^:]*: *//'; }
        chk() {   # chk <label> <expected value>
            local got; got=$(val "$1")
            [ "$got" = "$2" ] && pass "[$v] $1: $got" || fail "[$v] $1: '$got' (expected '$2')"
        }
        [ "$RCV" = 0 ] && pass "[$v] run rc=0 (expects seen, no fail_on text, no AXI violation)" ||
            fail "[$v] run rc=$RCV ($(grep -a 'RESULT\|missing\|why' "$LOG" | head -2 | tr '\n' ' '))"
        # the stub ROM leaves the UART alone: divisor and LCR come from
        # OpenSBI's uart8250 driver (clock-frequency / current-speed of the DTB)
        dl=$(grep -a "UART16550: divisor" "$LOG")
        ndl=1; [ "$TEST" = opensbi-reboot ] && ndl=2
        [ "$(echo "$dl" | grep -c .)" = $ndl ] && [ "$(echo "$dl" | grep -cF "$OSBI_DIVMSG")" = $ndl ] &&
            pass "[$v] OpenSBI programs the UART16550 ($ndl boot(s)): '$OSBI_DIVMSG'" ||
            fail "[$v] UART16550 programming by OpenSBI: '$(echo $dl)'"
        UART_CHAR=$OSBI_CH line_rate "$LOG"
        line "OpenSBI v1.4" >/dev/null && pass "[$v] banner '$(line "OpenSBI v")'" || fail "[$v] no OpenSBI v1.4 banner"
        chk "Platform Name" "Terasic Atum A3 Nano VexiiRiscv"
        chk "Platform HART Count" "1"
        chk "Platform IPI Device" "aclint-mswi"
        chk "Platform Timer Device" "aclint-mtimer @ ${OSBI_TB}Hz"
        chk "Platform Console Device" "uart8250"
        chk "Platform Reboot Device" "syscon-reboot"
        chk "Platform Shutdown Device" "---"
        chk "Domain0 Next Address" "$PL"
        chk "Domain0 Next Arg1" "0x82200000"
        chk "Domain0 Next Mode" "S-mode"
        # OpenSBI 1.4 misa_string() prints only "iemafdqclbjtpvnhkorwxyzg"
        chk "Boot HART Base ISA" "rv32ima"
        chk "Boot HART PMP Count" "0"
        echo "$T" | grep -a "ISA Extensions" | grep -q "smaia" && pass "[$v] Smaia detected: '$(val "Boot HART ISA Extensions")'" || fail "[$v] Smaia not detected"
        for k in "Boot HART Priv Version" "Boot HART ISA Extensions" "Boot HART MIDELEG" "Boot HART MEDELEG" "Platform Features" "Firmware Size" "Firmware RW Size"; do
            info "[$v]   $k: $(val "$k")"
        done
        echo "$T" | grep -aq "UNEXPECTED S-MODE TRAP" && fail "[$v] UNEXPECTED S-MODE TRAP" || pass "[$v] no 'UNEXPECTED S-MODE TRAP'"
        echo "$T" | grep -aq "unhandled local interrupt" && fail "[$v] unhandled local interrupt" || pass "[$v] no 'unhandled local interrupt'"
        np=$(echo "$T" | grep -ac '^  \[PASS\]'); nf=$(echo "$T" | grep -ac '^  \[FAIL\]')
        [ "$(echo "$T" | grep -a -m1 '^PAYLOAD RESULT')" = "PAYLOAD RESULT: PASS" ] && [ "$nf" = 0 ] &&
            pass "[$v] PAYLOAD RESULT: PASS ($np checks [PASS], $nf [FAIL])" || fail "[$v] payload: '$(line 'PAYLOAD RESULT')', $nf [FAIL]"
        echo "$T" | grep -a "^  round\|^Timer:" | sed "s/^/INFO: [$v]   /"
        mi=$(sed -nE 's/.*cycles with >=2 read IDs outstanding=([0-9]+).*/\1/p' "$LOG" | tail -1)
        no=$(sed -nE 's/.*out-of-order R bursts=([0-9]+).*/\1/p' "$LOG" | tail -1)
        case $v in *ooo)
            [ "${no:-0}" -gt 0 ] && pass "[$v] whole read bursts returned out of order: $no (cycles with 2 read IDs outstanding: $mi)" ||
                fail "[$v] out-of-order mode not exercised (cycles with 2 IDs: ${mi:-?})" ;;
        esac
        if [ "$TEST" = opensbi ]; then
            sl=$(line "SRST returned")
            [ -n "$sl" ] && line "SRST: system_reset(shutdown)" >/dev/null &&
                pass "[$v] SRST shutdown (no shutdown device): '$sl', payload continues" || fail "[$v] SRST shutdown: '$sl'"
            grep -aqE "PIO: .*PIO_OUT reads=0 writes=0, .*SoC resets=0$" "$LOG" &&
                pass "[$v] no PIO_OUT access and no SoC reset (shutdown does not touch the reboot register)" ||
                fail "[$v] PIO: $(grep -a 'PIO: ' "$LOG")"
        else
            # PIO_OUT sequence: stub LEDs 0x5, OpenSBI read 0x5, write 0xd (RMW,
            # bit 3 set, LEDs kept), SoC reset, stub writes 0x5 again
            seq=$(grep -aE "PIO_OUT (read|write)|SoC reset #|PIO_OUT bit 3" "$LOG" | sed -E 's/^\[TB\] *[0-9]+: //' | head -8)
            echo "$seq" | sed "s/^/INFO: [$v]   /"
            exp_seq=$'PIO_OUT write 0x00000005 (LED[3:1]=0x5, soft reset bit 3=0)\nPIO_OUT read -> 0x5\nPIO_OUT write 0x0000000d (LED[3:1]=0x5, soft reset bit 3=1)'
            [ "$(echo "$seq" | head -3)" = "$exp_seq" ] &&
                pass "[$v] syscon-reboot: read 0x5, write 0xd (read-modify-write, LED bits kept, bit 3 set)" ||
                fail "[$v] PIO_OUT sequence differs from: $(echo "$exp_seq" | tr '\n' '|')"
            echo "$seq" | sed -n 4p | grep -q "^PIO_OUT bit 3 rising edge: SoC reset request" &&
            echo "$seq" | grep -q "^SoC reset #1: aresetn=0 for 65536 cycles" &&
                pass "[$v] bit 3 rising edge -> SoC reset #1 (aresetn low for 65536 cycles)" || fail "[$v] no SoC reset after the PIO_OUT write"
            echo "$seq" | grep -q "^SoC reset #1 released: CPU restarts from the reset vector" &&
            [ "$(echo "$seq" | grep -c '^PIO_OUT write 0x00000005')" = 2 ] &&
                pass "[$v] CPU restarted from the reset vector (stub ROM ran again, PIO_OUT reset to 0 and written 0x5)" || fail "[$v] no restart after the reset"
            grep -aqE "PIO: .*SoC resets=1$" "$LOG" && pass "[$v] exactly one SoC reset" || fail "[$v] SoC resets: $(grep -a 'PIO: ' "$LOG")"
            lost=$(sed -nE 's/.*SoC reset #1: .*UART TX characters lost: ([0-9]+);.*/\1/p' "$LOG")
            info "[$v] UART TX characters not yet sent at the reset (lost): ${lost:-?}; console before the reset: '$(echo "$T" | grep -a 'SRST: system_reset' | head -1)'"
            [ "$(echo "$T" | grep -ac '^OpenSBI v1.4')" = 2 ] && [ "$(echo "$T" | grep -ac '^Platform Reboot Device *: syscon-reboot')" = 2 ] &&
                pass "[$v] second boot after the reboot: OpenSBI banner + 'Platform Reboot Device : syscon-reboot' again" || fail "[$v] no second OpenSBI boot"
        fi
        common_checks "$LOG"
        grep -a "mBus: AR=\|pBus: reads=" "$LOG" | tail -2 | sed "s/^.*: \(.Bus\)/INFO: [$v]   \1/"
    done
    info "$TEST: variants '$VARIANTS' finished in $((SECONDS - t0)) s (parallel)"
    ;;
mbx-model|qspi-*)
    # E6.2: mailbox model self-test and QSPI boot tests
    . "$SIM_DIR/tests/qspi.sh"
    ;;
*)
    echo "unknown test $TEST"; exit 2 ;;
esac

if [ "$FAILS" = 0 ]; then echo "TEST $TEST: PASS"; exit 0; fi
echo "TEST $TEST: FAIL ($FAILS)"; exit 1
