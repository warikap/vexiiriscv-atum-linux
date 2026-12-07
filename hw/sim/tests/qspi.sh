# QSPI boot tests (step E6.2), sourced by tests/run.sh for the tests
# mbx-model and qspi-*; uses its helpers (run, pass, fail, info, has, txt,
# mk, rom_info, hello_frame, common_checks, ...).
#
# Model: tb/tb_soc.cpp intel_mailbox_client @ 0x9600_0000 + SDM + 16 MiB
# QSPI flash (+flash=<file>@<offset>), PIO SW[1:0] (+sw=).
#
#   mbx-model     model self-test (tests/mbx/mbx.c, independent of the boot
#                 ROM): CSR reset values, HAL command sequence, error codes
#                 (READ/CLOSE without OPEN, second OPEN, SET_CS != 0, READ
#                 limits / alignment / past the flash end, header length,
#                 unknown command), SOP/EOP flags, sticky ISR[9]; variants:
#                 default (256 words/READ), 1024 words/READ with a 16-word
#                 response FIFO (SDM backpressure)
#   qspi-boot     hello (hw/bootrom/examples/hello) as a flash image at
#                 QSPI_OFF, SW[0]=1: the ROM reads it, checks the CRC, closes
#                 the flash and jumps (SDRAM = payload at the first fetch from
#                 SDRAM, QSPI closed then, no UART RX); variants (parallel):
#                 base, slow SDM (5000 cycles/command, 250 cycles/word), 16-word
#                 response FIFO, AXI jitter, 3-segment image (odd sizes),
#                 big (1 MiB + 3 B frame + hello: 1029 READ commands)
#   qspi-empty    erased flash (0xFF): fallback to the UART prompt, CLOSE sent,
#                 then a UART hello load works
#   qspi-err-open every QSPI_OPEN refused, SET_CS refused, header READ /
#                 first payload READ refused: fallback + UART hello, CLOSE
#                 sent; first OPEN refused (0x1FF): the ROM closes, opens
#                 again and boots from the flash
#   qspi-timeout  no response to OPEN / to the first READ, READ response cut
#                 in the middle: fallback after the ROM timeout, CLOSE sent
#   qspi-badcrc   one payload byte / one header byte corrupted in transfer,
#                 last frame missing (erased after a non-last frame), load
#                 address below the SDRAM: fallback, CLOSE sent
#   qspi-sw0      SW[0]=0 with a valid image in the flash: no mailbox access at
#                 all, UART hello load
#   qspi-nodev    SW[0]=1 without a mailbox (DECERR at 0x9600_0000): fallback,
#                 no trap
#   qspi-preopen  SDM starts with the flash already open (reset in the
#                 middle of an earlier load): OPEN refused, CLOSE, OPEN again,
#                 boot from the flash
#   qspi-opensbi  fw_payload.elf of sw/opensbi as a flash image: OpenSBI boots,
#                 PAYLOAD RESULT: PASS (optional; SKIP without the ELF)
#
# Environment: QSPI_OFF (flash offset of the image, default 0x400000),
# FLASH_TOOL (default tools/mk_flash_img.py if present, else
# uart_load.py --dry-run: the same frame layout).

QSPI_OFF=${QSPI_OFF:-0x400000}
MBX_TIMEOUT_CYC=$((2 * ROM_HZ))     # hw/bootrom/mbox.h MBOX_TIMEOUT (2 * CPU_HZ)
PROMPT="Waiting for image on UART (h = help)"

# flash_img <elf> <out>: boot image in the flash layout (frames, 4-byte
# aligned); mk_flash_img.py when available
flash_img() {
    local tool=${FLASH_TOOL:-$TOP/tools/mk_flash_img.py}
    if [ -f "$tool" ]; then
        python3 "$tool" "$1" -o "$2" >"$2.txt" 2>&1 ||
            { echo "FAIL: $(basename "$tool") $1"; cat "$2.txt"; exit 1; }
        FLASH_GEN=$(basename "$tool")
    else
        python3 "$TOP/tools/uart_load.py" "$1" --dry-run "$2" >"$2.txt" 2>&1 ||
            { echo "FAIL: uart_load.py --dry-run $1"; cat "$2.txt"; exit 1; }
        FLASH_GEN="uart_load.py --dry-run (tools/mk_flash_img.py not present)"
    fi
}

# mbx_stat <log> <key>: value of key=<n> in the "MBX: commands=" line
mbx_stat() { sed -nE "s#.*MBX: commands=.* $2=([0-9a-fx]+).*#\1#p" "$1" | head -1; }
mbx_line() { grep -a "MBX: commands=" "$1" | sed -E 's/^\[TB\] *[0-9]+: //'; }
mbx_seq() { grep -a "MBX sequence:" "$1" | sed -E 's/^.*MBX sequence: ?//'; }

# The ROM under test must have a QSPI path
rom_has_qspi() {
    if python3 -c 'import sys,re; b=b"".join(int(l,16).to_bytes(4,"little") for l in open(sys.argv[1]) if re.match(r"^[0-9a-fA-F]{8}$",l.strip())); sys.exit(0 if b"QSPI boot not available in v1" in b else 1)' "$ROM"; then
        echo "FAIL: $ROM is the v1 boot ROM (prints 'QSPI boot not available in v1'): no QSPI path to test"
        exit 1
    fi
}

# qspi_common <log> <tag>: mailbox use without driver errors; CLOSE sent,
# flash closed at the end
qspi_common() {
    local l=$1 t=$2
    [ "$(mbx_stat "$l" rsp_empty_reads)" = 0 ] && pass "[$t] no RSP_DATA read with an empty response FIFO (fill level checked first)" ||
        fail "[$t] RSP_DATA read on an empty FIFO: $(mbx_stat "$l" rsp_empty_reads)"
    [ "$(mbx_stat "$l" bad_len)" = 0 ] && pass "[$t] every command header length = words sent" || fail "[$t] header length mismatch"
    [ "$(mbx_stat "$l" other)" = 0 ] && pass "[$t] only QSPI_OPEN/SET_CS/READ/READ_DEVICE_REG/CLOSE used" || fail "[$t] other commands: $(mbx_line "$l")"
    local mw; mw=$(mbx_stat "$l" "max words/READ")
    [ -n "$mw" ] && [ "$mw" -le 256 ] && pass "[$t] at most 256 words per QSPI_READ (max $mw)" || fail "[$t] QSPI_READ of $mw words (> 256)"
    [ "$(mbx_stat "$l" "CLOSE written")" -ge 1 ] 2>/dev/null && pass "[$t] QSPI_CLOSE written by the ROM ($(mbx_stat "$l" "CLOSE written")x)" ||
        fail "[$t] no QSPI_CLOSE written"
    grep -aq "QSPI closed at the end" "$l" && pass "[$t] flash closed at the end of the run" || fail "[$t] flash still OPEN at the end"
    common_checks "$l"
}

# fallback_ok <log> <tag>: UART prompt and a UART hello load after a
# failed QSPI boot
fallback_ok() {
    local l=$1 t=$2
    has "$l" "RESULT: PASS" && pass "[$t] fallback: prompt '$PROMPT', UART hello load, Hello from SDRAM" ||
        fail "[$t] fallback run ($(grep -a 'RESULT\|missing' "$l" | head -2 | tr '\n' ' '))"
    has "$l" "check_mem: SDRAM model holds the image" && pass "[$t] SDRAM = UART payload at the first fetch from SDRAM" || fail "[$t] SDRAM content"
    grep -aq "UART host: frames=1 OK=1 rejected=0" "$l" && pass "[$t] UART frame accepted at the first attempt (OK)" ||
        fail "[$t] UART host: $(grep -a 'UART host: frames' "$l" | sed -E 's/^\[TB\] *[0-9]+: //')"
    if grep -aq "MBX at the first instruction fetch" "$l"; then
        grep -aq "MBX at the first instruction fetch from SDRAM: QSPI closed" "$l" && pass "[$t] flash closed before the UART image was started" ||
            fail "[$t] at the jump: $(grep -a 'MBX at the first' "$l" | sed -E 's/^\[TB\] *[0-9]+: //')"
    else
        { grep -aq "MBX: not present" "$l" || [ "$(mbx_stat "$l" "OPEN written")" = 0 ]; } &&
            pass "[$t] no mailbox command before the UART image was started" || fail "[$t] mailbox state at the jump not logged"
    fi
}

# build_seg3: 3-segment ELF of test rom-load (hello + blobs of 1001 B at
# 0x80100000 and 2050 B at 0x80200004: the QSPI path needs word aligned
# load addresses, the odd sizes exercise the tail word), payloads for check_mem
build_seg3() {
    python3 - "$FRAMES" <<'PY'
import random, sys
r = random.Random(17)
open(sys.argv[1] + "/s1.payload", "wb").write(r.randbytes(1001))
open(sys.argv[1] + "/s2.payload", "wb").write(r.randbytes(2050))
PY
    printf '    .section .blob1, "a"\n    .incbin "%s"\n    .section .blob2, "a"\n    .incbin "%s"\n' \
        "$FRAMES/s1.payload" "$FRAMES/s2.payload" >"$FRAMES/blobs.S"
    ${CROSS}gcc -march=rv32ima_zicsr_zifencei -mabi=ilp32 -c "$FRAMES/blobs.S" -o "$FRAMES/blobs.o" &&
    ${CROSS}gcc -march=rv32ima_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles -static \
        -T "$TOP/hw/bootrom/examples/hello/hello.ld" -Wl,--no-warn-rwx-segments \
        -Wl,--section-start=.blob1=0x80100000 -Wl,--section-start=.blob2=0x80200004 \
        "$BUILD"/hello/{start,main,uart,string}.o "$FRAMES/blobs.o" -lgcc -o "$FRAMES/seg3.elf" \
        2>"$FRAMES/seg3.ld.txt" || { echo "FAIL: link seg3.elf: $(cat "$FRAMES/seg3.ld.txt")"; exit 1; }
    python3 "$TOP/tools/uart_load.py" "$FRAMES/seg3.elf" --dry-run "$FRAMES/seg3.img" >/dev/null 2>&1 ||
        { echo "FAIL: uart_load.py seg3.elf"; exit 1; }
    python3 - "$FRAMES" <<'PY'
import struct, sys
d = open(sys.argv[1] + "/seg3.img", "rb").read()
off = 0
while off + 24 <= len(d):
    m, a, s, e, c, h = struct.unpack_from("<6I", d, off)
    if e != 0xFFFFFFFF:
        open(sys.argv[1] + "/seg3-last.payload", "wb").write(d[off + 24:off + 24 + s])
    off += 24 + s
    off += -off % 4
PY
}

# big_img: 2-frame flash image, 1 MiB + 3 B of random data at 0x80100000
# (entry 0xFFFFFFFF: 1025 QSPI_READ commands + tail word, 4 progress dots)
# followed by the hello frame; missing_img: only the first frame (the last
# one is missing, erased flash after it); range_img: hello frame with a load
# address below the SDRAM
big_img() {
    local MF="python3 $SIM_DIR/scripts/mkframe.py"
    [ -f "$FRAMES/big.payload" ] || python3 -c 'import random,sys; open(sys.argv[1],"wb").write(random.Random(5).randbytes((1<<20)+3))' "$FRAMES/big.payload"
    $MF "$FRAMES/big1.frm" --payload "$FRAMES/big.payload" --addr 0x80100000 --entry 0xffffffff
    $MF --cat --align 4 "$FRAMES/big.flash" "$FRAMES/big1.frm" "$FRAMES/hello.frm"
    $MF "$FRAMES/miss1.frm" --payload "$FRAMES/hello.payload" --addr 0x80100000 --entry 0xffffffff
    cp "$FRAMES/miss1.frm" "$FRAMES/missing.flash"
    $MF "$FRAMES/range.flash" --payload "$FRAMES/hello.payload" --addr 0x70000000 --entry 0x70000000
}

MAXC_Q=$((MAXC_ROM + 40000000))
UART_HELLO=(+rx="$FRAMES/hello.frm" +rx_proto +check_mem=0x80000000:"$FRAMES/hello.payload"
            +expect="$PROMPT" +expect="K" +expect="OK" +expect="Jumping to 0x80000000"
            +expect="Hello from SDRAM (Atum A3 Nano VexiiRiscv)" +fail_on=TRAP)

case $TEST in
mbx-model)
    mk model-soc mbx-progs
    python3 - "$FRAMES/mbx-pattern.bin" <<'PY'
import struct, sys
d = bytearray(b"\xff" * (16 << 20))
for k in range(16384):
    struct.pack_into("<I", d, 0x400000 + 4 * k, ((k * 0x9E3779B9) & 0xFFFFFFFF) ^ 0xA5A50000 ^ (k >> 3))
open(sys.argv[1], "wb").write(d)
PY
    for v in 256 1024bp; do
        case $v in
            256)    args=(+rom="$BUILD/prog/mbx-256.bin") ;;
            1024bp) args=(+rom="$BUILD/prog/mbx-1024.bin" +mbx_max_words=1024 +mbx_rsp_depth=16 +mbx_word_lat=3) ;;
        esac
        run "mbx-model-$v" "${args[@]}" +flash="$FRAMES/mbx-pattern.bin" +max_cycles=5000000
        n=$(grep -ac " PASS (0x" "$TX"); f=$(grep -ac " FAIL (0x" "$TX")
        has "$LOG" "RESULT: PASS" && has "$TX" "MBX SELFTEST PASS" && pass "[$v] self-test: $n checks PASS, $f FAIL" ||
            { fail "[$v] self-test: $f FAIL"; grep -a " FAIL (0x" "$TX" | head -10 | sed 's/^/  /'; }
        [ "$(mbx_stat "$LOG" rsp_empty_reads)" = 1 ] && pass "[$v] exactly the one deliberate RSP_DATA read on an empty FIFO counted" || fail "[$v] rsp_empty_reads"
        info "[$v] $(mbx_line "$LOG")"
        common_checks "$LOG"
    done
    has "$LOGS/mbx-model-1024bp.log" "max fill cmd/rsp=1/16" && pass "[1024bp] response FIFO full (16 words): SDM held back, data complete" ||
        fail "[1024bp] response FIFO never full: $(grep -ao 'max fill cmd/rsp=[0-9/]*' "$LOGS/mbx-model-1024bp.log")"
    ;;

qspi-boot)
    rom_has_qspi
    mk model-soc hello; rom_info; hello_frame
    flash_img "$BUILD/hello/hello.elf" "$FRAMES/hello.flash"
    info "flash image: $FLASH_GEN -> $(stat -c %s "$FRAMES/hello.flash") B at flash offset $QSPI_OFF"
    build_seg3
    big_img
    VARIANTS="base slow bp jitter big"
    [ -f "$FRAMES/seg3.elf" ] && { flash_img "$FRAMES/seg3.elf" "$FRAMES/seg3.flash"; VARIANTS="$VARIANTS seg3"; } ||
        info "seg3.elf missing: variant seg3 skipped"
    t0=$SECONDS
    for v in $VARIANTS; do
        case $v in
            base)   a=() ;;
            slow)   a=(+mbx_cmd_lat=5000 +mbx_word_lat=250) ;;
            bp)     a=(+mbx_rsp_depth=16 +mbx_word_lat=2) ;;
            jitter) a=(+jitter=5) ;;
            seg3|big) a=() ;;
        esac
        img=$FRAMES/hello.flash; [ $v = seg3 ] && img=$FRAMES/seg3.flash; [ $v = big ] && img=$FRAMES/big.flash
        chk=(+check_mem=0x80000000:"$FRAMES/hello.payload")
        [ $v = seg3 ] && chk=(+check_mem=0x80100000:"$FRAMES/s1.payload" +check_mem=0x80200004:"$FRAMES/s2.payload"
                              +check_mem=0x80000000:"$FRAMES/seg3-last.payload")
        [ $v = big ] && chk+=(+check_mem=0x80100000:"$FRAMES/big.payload")
        ( run "qspi-boot-$v" +rom="$ROM" +sw=1 +flash="$img@$QSPI_OFF" "${a[@]}" "${chk[@]}" "${GUARD[@]}" \
              +expect="Hello from SDRAM (Atum A3 Nano VexiiRiscv)" +expect="blink 0" \
              +fail_on=TRAP +fail_on="$PROMPT" +max_cycles=$MAXC_Q +post_cycles=2000 >/dev/null ) &
    done
    wait
    info "variants '$VARIANTS' finished in $((SECONDS - t0)) s (parallel)"
    for v in $VARIANTS; do
        LOG=$LOGS/qspi-boot-$v.log; TX=$LOGS/qspi-boot-$v.tx
        info "[$v] $(grep -ao 'cycles=[0-9]* wall=[0-9.]* s ([0-9]* kHz)' "$LOG" | tail -1); $(mbx_line "$LOG")"
        info "[$v] sequence: $(mbx_seq "$LOG")"
        has "$LOG" "RESULT: PASS" && pass "[$v] SW[0]=1: image from the flash started, Hello from SDRAM, no UART prompt" ||
            fail "[$v] qspi boot ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
        has "$LOG" "check_mem: SDRAM model holds the image" && pass "[$v] SDRAM = image payload(s) at the first fetch from SDRAM" || fail "[$v] SDRAM content"
        grep -aq "MBX at the first instruction fetch from SDRAM: QSPI closed" "$LOG" &&
            pass "[$v] QSPI_CLOSE done before the jump" || fail "[$v] at the jump: $(grep -a 'MBX at the first' "$LOG" | sed -E 's/^\[TB\] *[0-9]+: //')"
        seq=$(mbx_seq "$LOG")
        case "$seq" in "OPEN SET_CS READ"*" CLOSE") pass "[$v] command order OPEN, SET_CS, READ..., CLOSE" ;;
            "OPEN READ"*" CLOSE") pass "[$v] command order OPEN, READ..., CLOSE (no SET_CS)" ;;
            *) fail "[$v] command order: $seq" ;; esac
        rmin=$(sed -nE 's/.*range=\[(0x[0-9a-f]+),.*/\1/p' "$LOG")
        [ "$((rmin))" = "$((QSPI_OFF))" ] && pass "[$v] reads start at the image offset $QSPI_OFF" || fail "[$v] first read offset $rmin"
        [ "$(mbx_stat "$LOG" errors)" = 0 ] && pass "[$v] no SDM error responses" || fail "[$v] SDM errors: $(mbx_stat "$LOG" errors)"
        grep -aqE "UART16550: tx=[0-9]+ rx_pops=0 " "$LOG" && pass "[$v] nothing read from the UART" || fail "[$v] UART RX used"
        qspi_common "$LOG" "$v"
    done
    ;;

qspi-empty|qspi-err-open|qspi-timeout|qspi-badcrc|qspi-nodev|qspi-preopen)
    rom_has_qspi
    mk model-soc hello; rom_info; hello_frame
    flash_img "$BUILD/hello/hello.elf" "$FRAMES/hello.flash"
    big_img
    H=$((QSPI_OFF))
    # variant -> plusargs; mode B = the QSPI boot must succeed (the ROM
    # recovers), F = fallback to the UART loader
    case $TEST in
        qspi-empty)    VARIANTS="empty" ;;
        qspi-err-open) VARIANTS="open-err open-busy-retry cs-err read-err read2-err" ;;
        qspi-timeout)  VARIANTS="open-drop read-drop read-cut" ;;
        qspi-badcrc)   VARIANTS="payload header missing-seg bad-range" ;;
        qspi-nodev)    VARIANTS="nodev" ;;
        qspi-preopen)  VARIANTS="preopen" ;;
    esac
    maxc=$MAXC_Q
    [ $TEST = qspi-timeout ] && maxc=$((MAXC_Q + 3 * MBX_TIMEOUT_CYC))
    vargs() {   # $1 = variant: sets A (plusargs) and MODE
        A=(+flash="$FRAMES/hello.flash@$QSPI_OFF"); MODE=F
        case $1 in
            empty)           A=() ;;
            open-err)        A+=(+mbx_fault=err:open:0:0x3FF) ;;            # every OPEN refused
            open-busy-retry) A+=(+mbx_fault=err:open:1:0x1FF); MODE=B ;;    # first OPEN refused, retry after CLOSE
            cs-err)          A+=(+mbx_fault=err:set_cs:0:0x004) ;;
            read-err)        A+=(+mbx_fault=err:read:1:0x004) ;;             # header READ
            read2-err)       A+=(+mbx_fault=err:read:2:0x3FF) ;;             # first payload READ
            open-drop)       A+=(+mbx_fault=drop:open:1) ;;
            read-drop)       A+=(+mbx_fault=drop:read:1) ;;
            read-cut)        A+=(+mbx_fault=cut:read:1) ;;
            payload)         A+=(+mbx_flip=$((H + 24 + 100))) ;;
            header)          A+=(+mbx_flip=$((H + 8))) ;;
            missing-seg)     A=(+flash="$FRAMES/missing.flash@$QSPI_OFF") ;;  # last frame missing
            bad-range)       A=(+flash="$FRAMES/range.flash@$QSPI_OFF") ;;    # load address below the SDRAM
            nodev)           A+=(+mbx_off) ;;
            preopen)         A+=(+mbx_preopen); MODE=B ;;
        esac
    }
    t0=$SECONDS
    for v in $VARIANTS; do
        vargs $v
        if [ $MODE = B ]; then
            E=(+check_mem=0x80000000:"$FRAMES/hello.payload" +expect="Hello from SDRAM (Atum A3 Nano VexiiRiscv)"
               +expect="blink 0" +fail_on=TRAP +fail_on="$PROMPT")
        else
            E=("${UART_HELLO[@]}")
        fi
        ( run "$TEST-$v" +rom="$ROM" +sw=1 "${A[@]}" "${E[@]}" "${GUARD[@]}" \
              +max_cycles=$maxc +post_cycles=2000 >/dev/null ) &
    done
    wait
    info "variants '$VARIANTS' finished in $((SECONDS - t0)) s (parallel)"
    for v in $VARIANTS; do
        vargs $v
        LOG=$LOGS/$TEST-$v.log; TX=$LOGS/$TEST-$v.tx
        info "[$v] $(grep -ao 'cycles=[0-9]* wall=[0-9.]* s ([0-9]* kHz)' "$LOG" | tail -1)"
        [ $v != nodev ] && info "[$v] $(mbx_line "$LOG")" && info "[$v] sequence: $(mbx_seq "$LOG")"
        txt "$TX" | grep -aE "^QSPI|^sw\[0\]" | grep -v "^QSPI:   load\|segment . at" | head -8 | sed "s/^/INFO: [$v]   console: /"
        if [ $MODE = B ]; then
            has "$LOG" "RESULT: PASS" && pass "[$v] ROM recovered (CLOSE + second OPEN): image from the flash started, no UART prompt" ||
                fail "[$v] no QSPI boot ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
            has "$LOG" "check_mem: SDRAM model holds the image" && pass "[$v] SDRAM = payload at the first fetch from SDRAM" || fail "[$v] SDRAM content"
            seq=$(mbx_seq "$LOG")
            case "$seq" in "OPEN CLOSE OPEN SET_CS READ"*" CLOSE") pass "[$v] sequence OPEN (refused), CLOSE, OPEN, SET_CS, READ..., CLOSE" ;;
                *) fail "[$v] sequence: $seq" ;; esac
            grep -aq "MBX at the first instruction fetch from SDRAM: QSPI closed" "$LOG" && pass "[$v] flash closed before the jump" || fail "[$v] flash open at the jump"
            qspi_common "$LOG" "$v"
            continue
        fi
        has "$TX" "QSPI boot failed: " && pass "[$v] console: '$(txt "$TX" | grep -a -m1 'QSPI boot failed: ')'" || fail "[$v] no 'QSPI boot failed' line"
        fallback_ok "$LOG" "$v"
        [ "$(txt "$TX" | grep -ac 'Jumping to')" = 1 ] && pass "[$v] exactly one jump (the UART image)" || fail "[$v] jump count"
        if [ $v = nodev ]; then
            grep -aq "MBX: not present" "$LOG" && pass "[$v] no mailbox in the model (DECERR at 0x9600_0000)" || fail "[$v] mailbox present"
            [ "$(sed -nE 's/.*pBus: .* DECERR=([0-9]+)$/\1/p' "$LOG")" = 1 ] && pass "[$v] exactly one DECERR (the guarded probe read of CMD_SPACE), no trap" ||
                fail "[$v] pBus DECERR: $(grep -a 'pBus: reads' "$LOG" | sed -E 's/^\[TB\] *[0-9]+: //')"
            common_checks "$LOG"
            continue
        fi
        [ "$(mbx_stat "$LOG" "OPEN written")" -ge 1 ] 2>/dev/null && pass "[$v] QSPI boot attempted (OPEN written)" || fail "[$v] no QSPI_OPEN"
        case $v in
            *-drop|*-cut) ;;
            *) [ "$(mbx_stat "$LOG" cmd_with_rsp_pending)" = 0 ] && pass "[$v] every response read completely before the next command" ||
                   fail "[$v] command written with a response pending" ;;
        esac
        qspi_common "$LOG" "$v"
    done
    ;;

qspi-sw0)
    rom_has_qspi
    mk model-soc hello; rom_info; hello_frame
    flash_img "$BUILD/hello/hello.elf" "$FRAMES/hello.flash"
    run qspi-sw0 +rom="$ROM" +sw=0 +flash="$FRAMES/hello.flash@$QSPI_OFF" "${UART_HELLO[@]}" "${GUARD[@]}" \
        +max_cycles=$MAXC_Q +post_cycles=2000
    fallback_ok "$LOG" sw0
    [ "$(sed -nE 's/.*MBX: CSR accesses=([0-9]+).*/\1/p' "$LOG")" = 0 ] && pass "SW[0]=0: no mailbox CSR access at all" ||
        fail "SW[0]=0: mailbox accessed: $(grep -a 'MBX: CSR accesses' "$LOG" | sed -E 's/^\[TB\] *[0-9]+: //')"
    common_checks "$LOG"
    ;;

qspi-opensbi)
    rom_has_qspi
    ELF=${OSBI_ELF:-$(dirname "$OSBI_FW")/../../../fw_payload.elf}
    [ -f "$ELF" ] || { echo "SKIP: qspi-opensbi: $ELF not found"; exit 0; }
    mk model-soc; rom_info
    flash_img "$ELF" "$FRAMES/osbi.flash"
    info "flash image of $ELF: $FLASH_GEN -> $(stat -c %s "$FRAMES/osbi.flash") B"
    run qspi-opensbi +rom="$ROM" +sw=1 +flash="$FRAMES/osbi.flash@$QSPI_OFF" "${GUARD[@]}" \
        +expect="OpenSBI v1.4" +expect="PAYLOAD RESULT: PASS" +fail_on=TRAP +fail_on="$PROMPT" \
        +fail_on="UNEXPECTED" +max_cycles=${OSBI_MAX_CYCLES:-600000000} +post_cycles=20000
    info "$(mbx_line "$LOG")"
    has "$LOG" "RESULT: PASS" && pass "fw_payload from the flash: OpenSBI v1.4, PAYLOAD RESULT: PASS" ||
        fail "qspi-opensbi ($(grep -a 'RESULT\|missing' "$LOG" | head -2 | tr '\n' ' '))"
    grep -aq "MBX at the first instruction fetch from SDRAM: QSPI closed" "$LOG" && pass "QSPI_CLOSE before the jump" || fail "flash open at the jump"
    qspi_common "$LOG" opensbi
    ;;
esac
