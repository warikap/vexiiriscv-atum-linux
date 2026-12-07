#!/usr/bin/env python3
"""Run the Dhrystone / CoreMark images on the Atum A3 Nano and check them.

Adapted from tools/bench_run.py of riscv-softcore-bench (Arty A7-35); the
checks are the same, the board reset and the console differ.

  python3 tools/bench_run.py [--platform atum] [--port PORT] [--reps 3]
                             [--extra] [--fallback pgm|key|none]
                             [--sof FILE | --pgm-cmd CMD]
                             [--log bench.log] [--json out.json]
                             [--csv board_runs.csv] [--rows-json rows.json]
  rc 0 = all checks passed

The FPGA must be configured with the SoC (boot ROM with the UART loader;
sw[0] = 0, no QSPI boot). For every run:
  0. board reset ("fresh load after reset"). Opening the serial port does
     not reset this board, so:
     - if the boot ROM does not answer '?' with its prompt, the previous
       benchmark is halted in its 'wfi' loop and cannot be reached over
       the UART: --fallback pgm (default) loads the .sof again over JTAG
       (make -C hw/AtumVexii program, or quartus_pgm with --sof, or
       --pgm-cmd), --fallback key asks the operator to press KEY[0] (SoC
       reset), --fallback none fails the run; the ROM must answer then;
     - then, in every run, the ROM command 'r' requests a SoC soft reset
       (PIO_OUT bit 3: CPU, caches, SDRAM controller, UART, PIO), so every
       run starts from the same reset (method rom-r or pgm+rom-r).
     After the reset the ROM prints its banner and tests 1 MiB of SDRAM at
     0x80000000 ("DDR test ... PASS"), then waits for an image. The test
     runs before the load, so it only overwrites the previous image; the
     image (< 64 KiB + 128 KiB heap/stack) is loaded afterwards and the ROM
     CRC tables (last 4 KiB of the SDRAM) are far above it;
  1. sync with the ROM prompt, load bench/build/<platform>/<image>.elf with
     tools/uart_load.py (module imported, send_frames(), one frame);
  2. read the program output with host timestamps until the BENCH line;
  3. checks: 'Jumping to 0x80000000', BENCH valid=1 time_ok=1, no TRAP,
     Dhrystone 'Final values : OK', CoreMark 'Correct operation validated'
     and the seed/list/matrix/state CRCs, silence after BENCH (wfi);
  4. host stopwatch of the timed region (Dhrystone 'Execution starts' ->
     'Execution ends', CoreMark banner -> 'CoreMark Size') vs secs= (+-2 %);
     each marker takes the receive time of its line (the time in the log),
     also when the line was read by uart_load during the load.
Standard images (dhrystone, coremark) run --reps times; the spread of the
cycle counts must stay below 1 %. --extra adds dhrystone_inline,
dhrystone_o3 and coremark_o3 once each (informative).

--csv appends one row per run in the format of data/board_runs.csv of
riscv-softcore-bench (header written to a new file); --rows-json writes
the same rows as a JSON list (data/board_runs.json format).

Port: --port, else $ATUM_UART, else the Atum A3 Nano FT2232H channel B.
Rate: --baud, else $ATUM_BAUD, else 921600 (uart_load.DEFAULT_BAUD).
Requires pyserial; --fallback pgm needs quartus_pgm in PATH.
"""
import argparse
import bisect
import csv
import glob
import importlib.util
import json
import os
import re
import shlex
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, ".."))             # sw/bench
PROJECT = os.path.abspath(os.path.join(REPO, "..", ".."))    # repository root
LOADER = os.path.join(HERE, "uart_load.py")                  # -> tools/uart_load.py
# console: $ATUM_UART, else the UART interface (if01) of the USB-Blaster III
DEFAULT_PORT = os.environ.get("ATUM_UART") or next(iter(sorted(glob.glob(
    "/dev/serial/by-id/usb-TERASIC_Atum_A3_Nano_*-if01-port0"))), "/dev/ttyUSB1")
# CPU_HZ of boards/atum-a3-nano/vexiiriscv/platform.mk (400/3 MHz rounded
# to a multiple of 8, required by the HAL)
HZ = {"atum": 133333336}
CM_CRC = {"seedcrc": "0xe9f5", "[0]crclist": "0xe714",
          "[0]crcmatrix": "0x1fd7", "[0]crcstate": "0x8e3a"}
STD = ["dhrystone", "coremark"]
EXTRA = ["dhrystone_inline", "dhrystone_o3", "coremark_o3"]
RUN_TIMEOUT = 90.0
SILENCE = 2.0
PROBE_TIMEOUT = 2.5         # '?' probe of an idle ROM (sent every second)
RESET_TIMEOUT = 15.0        # reset -> ROM prompt (banner, 1 MiB DDR test)
PGM_TIMEOUT = 300.0
KEY_TIMEOUT = 120.0
ROM_BANNER = "VexiiRiscv boot ROM"
ROM_PROMPT = "Waiting for image"
CSV_COLS = ["board", "core", "config", "design", "date", "benchmark", "variant",
            "run", "cycles", "iterations", "hz", "secs", "result", "dmips",
            "dmips_mhz", "cm_mhz", "valid", "time_ok", "host_secs",
            "host_dev_pct", "flags"]


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


class Tap:
    """Wraps the serial port: every byte read is stored and logged with the
    host time, whoever reads it (uart_load.Link or this script). The
    receive time of every chunk is kept, so a marker gets the time at
    which its line arrived, not the time at which it was searched for."""

    def __init__(self, ser, logf):
        self.ser = ser
        self.logf = logf
        self.t0 = time.monotonic()
        self.rx = bytearray()
        self.lock = threading.Lock()
        self.line = bytearray()
        self.rx_end = []        # end offset in rx of every chunk read
        self.rx_time = []       # host time of that chunk

    # --- serial interface used by uart_load.Link ---
    @property
    def in_waiting(self):
        return self.ser.in_waiting

    def read(self, n=1):
        d = self.ser.read(n)
        if d:
            self._feed(d)
        return d

    def write(self, data):
        if len(data) <= 256:
            self.log("send %d B: %r" % (len(data), bytes(data)[:200]))
        return self.ser.write(data)

    def flush(self):
        self.ser.flush()

    def reset_input_buffer(self):
        n = self.ser.in_waiting
        if n:
            self.log("WARNING reset_input_buffer discards %d B unread" % n)
        self.ser.reset_input_buffer()

    # --- logging ---
    def now(self):
        return time.monotonic() - self.t0

    def log(self, s):
        self.logf.write("[%9.3f] >>> %s\n" % (self.now(), s))
        self.logf.flush()

    def note(self, s):
        self.logf.write("# %s\n" % s)
        self.logf.flush()

    @staticmethod
    def render(b):
        out = []
        for c in b:
            if 0x20 <= c < 0x7F or c == 0x09:
                out.append(chr(c))
            elif c != 0x0D:
                out.append("\\x%02x" % c)
        return "".join(out)

    def _feed(self, data):
        t = self.now()
        with self.lock:
            self.rx += data
            self.rx_end.append(len(self.rx))
            self.rx_time.append(t)
        for c in data:
            if c == 0x0A:
                self.logf.write("[%9.3f] %s\n" % (t, self.render(self.line)))
                self.line.clear()
            else:
                self.line.append(c)
        self.logf.flush()

    def flush_partial(self):
        if self.line:
            self.logf.write("[%9.3f] %s  <partial>\n" % (self.now(), self.render(self.line)))
            self.line.clear()
            self.logf.flush()

    def time_at(self, off):
        """Host receive time of byte 'off' of rx (None if not received)."""
        with self.lock:
            i = bisect.bisect_right(self.rx_end, off)
            return self.rx_time[i] if i < len(self.rx_time) else None

    def line_time(self, off):
        """Receive time of the line holding byte 'off' of rx: the time of
        its terminating LF, as printed in the log (None while the line is
        incomplete)."""
        with self.lock:
            nl = self.rx.find(b"\n", off)
        return self.time_at(nl) if nl >= 0 else None

    def size(self):
        with self.lock:
            return len(self.rx)

    def text(self, start=0):
        with self.lock:
            return self.rx[start:].decode("ascii", "replace")

    def wait_for(self, pattern, timeout, start=0):
        """Read until regex 'pattern' appears in the text after 'start';
        returns True on a match."""
        t_end = time.monotonic() + timeout
        while time.monotonic() < t_end:
            if re.search(pattern, self.text(start)):
                return True
            self.read(self.ser.in_waiting or 1)
        return re.search(pattern, self.text(start)) is not None


res = []


def chk(logf, name, cond, det=""):
    res.append((bool(cond), name, det))
    s = "%s: %s%s" % ("PASS" if cond else "FAIL", name, (" -- " + str(det)) if det != "" else "")
    print(s, flush=True)
    logf.write("## " + s + "\n")
    logf.flush()


def frames_from_elf(ul, path):
    data = open(path, "rb").read()
    segs, entry = ul.parse_elf(data, False)
    segs = ul.merge_segments(segs, ul.GAP_DEFAULT)
    frames = ul.make_frames(segs, entry)
    ul.check_frames(frames)
    return frames, entry


def rom_idle(ul, tap):
    """True when the boot ROM answers '?' with its prompt."""
    try:
        ul.Link(tap).sync(PROBE_TIMEOUT)
        return True
    except ul.LoadError:
        return False


def pgm_command(a):
    if a.pgm_cmd:
        return shlex.split(a.pgm_cmd)
    if a.sof:
        return ["quartus_pgm", "-m", "jtag", "-o", "p;%s@1" % a.sof]
    return ["make", "-C", os.path.join(PROJECT, "hw", "AtumVexii"), "program"]


def reset_board(ul, serial, a, logf, tag):
    """Reset the SoC (see the module docstring) and return an open Tap;
    the ROM prompt after the reset has been seen. Every run ends with the
    same soft reset ('r'); --fallback only brings a halted board back to
    an idle ROM first. Returns (tap, method) or (None, method)."""
    ser = serial.Serial(a.port, a.baud, timeout=0.05)
    tap = Tap(ser, logf)
    method = "rom-r"
    if not rom_idle(ul, tap):
        method = a.fallback + "+rom-r"
        tap.note("ROM does not answer (program halted in wfi): fallback %s" % a.fallback)
        if a.fallback == "none":
            chk(logf, "%s: reset" % tag, False, "ROM not reachable, --fallback none")
            ser.close()
            return None, method
        if a.fallback == "pgm":
            ser.close()
            cmd = pgm_command(a)
            logf.write("# run: %s\n" % " ".join(cmd))
            logf.flush()
            t0 = time.monotonic()
            p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               timeout=PGM_TIMEOUT)
            logf.write(p.stdout.decode("utf-8", "replace"))
            logf.write("# rc %d, %.1f s\n" % (p.returncode, time.monotonic() - t0))
            logf.flush()
            if p.returncode != 0:
                chk(logf, "%s: FPGA configuration" % tag, False, "rc %d" % p.returncode)
                return None, method
            ser = serial.Serial(a.port, a.baud, timeout=0.05)
            tap = Tap(ser, logf)
        else:
            print(">>> %s: press KEY[0] on the board (SoC reset)" % tag, flush=True)
            tap.wait_for(ROM_PROMPT, KEY_TIMEOUT, tap.size())
        # the prompt may have been printed before the port was read
        ok = rom_idle(ul, tap) or rom_idle(ul, tap)
        chk(logf, "%s: ROM prompt after %s" % (tag, a.fallback), ok)
        if not ok:
            ser.close()
            return None, method
    # soft reset: banner, DDR test (1 MiB at 0x80000000) and prompt
    tap.note("soft reset with 'r'")
    start = tap.size()
    tap.write(b"r")
    ok = tap.wait_for(ROM_PROMPT, RESET_TIMEOUT, start)
    txt = tap.text(start)
    chk(logf, "%s: reset (%s): ROM banner and prompt" % (tag, method),
        ok and "Resetting the SoC" in txt and ROM_BANNER in txt)
    m = re.search(r"DDR test [^\n]*", txt)
    chk(logf, "%s: ROM DDR test PASS after reset" % tag,
        m is not None and "PASS" in m.group(0), m.group(0).strip() if m else "missing")
    if not ok:
        ser.close()
        return None, method
    return tap, method


def run_one(ul, serial, a, logf, plat, image, tag):
    """Resets the board, loads one image, returns a dict with the parsed
    results."""
    path = os.path.join(REPO, "bench/build", plat, image + ".elf")
    frames, entry = frames_from_elf(ul, path)
    r = {"tag": tag, "image": image, "platform": plat}
    logf.write("\n# ==== %s: %s (%s), %d frame(s), entry 0x%08x, %s\n"
               % (tag, os.path.relpath(path, REPO), plat, len(frames), entry,
                  time.strftime("%Y-%m-%d %H:%M:%S")))
    tap, method = reset_board(ul, serial, a, logf, tag)
    r["reset"] = method
    if tap is None:
        return r
    ser = tap.ser
    start = tap.size()
    try:
        try:
            ul.send_frames(ul.Link(tap), frames, quiet=True, wait=True,
                           wait_timeout=RESET_TIMEOUT)
            load_ok = True
        except ul.LoadError as e:
            tap.note("load error: %s" % e)
            load_ok = False
        chk(logf, "%s: load (CRC OK)" % tag, load_ok)
        if not load_ok:
            return r
        marks = {}
        pats = {"jump": r"Jumping to 0x([0-9a-fA-F]+)",
                "start": r"Execution starts" if image.startswith("dhry") else r"CoreMark on ",
                "end": r"Execution ends" if image.startswith("dhry") else r"CoreMark Size",
                "bench": r"BENCH: [^\n]*\n",
                "trap": r"TRAP"}
        t_end = time.monotonic() + RUN_TIMEOUT
        while time.monotonic() < t_end and "bench" not in marks:
            tap.read(tap.ser.in_waiting or 1)
            txt = tap.text(start)
            for k, p in pats.items():
                if k not in marks:
                    m = re.search(p, txt)
                    t = tap.line_time(start + m.start()) if m else None
                    if t is not None:
                        # receive time of the line, not of the detection
                        # (the start line may already have been read by
                        # uart_load.Link during send_frames)
                        marks[k] = t
        # silence after the BENCH line (the program waits in wfi)
        n0 = tap.size()
        t_s = time.monotonic() + SILENCE
        while time.monotonic() < t_s:
            tap.read(tap.ser.in_waiting or 1)
        extra = tap.size() - n0
        tap.flush_partial()
        txt = tap.text(start).replace("\r", "")
    finally:
        ser.close()
    mj = re.search(r"Jumping to 0x([0-9a-fA-F]+)", txt)
    chk(logf, "%s: Jumping to 0x80000000" % tag, mj and int(mj.group(1), 16) == 0x80000000,
        mj.group(0) if mj else "")
    mb = re.search(r"BENCH: (.*)", txt)
    chk(logf, "%s: BENCH line" % tag, mb is not None, mb.group(0)[:200] if mb else "timeout")
    chk(logf, "%s: no TRAP" % tag, "TRAP" not in txt)
    chk(logf, "%s: silence %.1f s after BENCH (wfi)" % (tag, SILENCE), extra == 0, "%d B" % extra)
    if not mb:
        return r
    f = dict(re.findall(r'(\w+)=("[^"]*"|\S+)', mb.group(1)))
    r["bench"] = mb.group(0)
    r["fields"] = f
    chk(logf, "%s: valid=1 time_ok=1" % tag, f.get("valid") == "1" and f.get("time_ok") == "1",
        "valid=%s time_ok=%s" % (f.get("valid"), f.get("time_ok")))
    chk(logf, "%s: platform=%s hz=%d" % (tag, plat, HZ[plat]),
        f.get("platform") == plat and f.get("hz") == str(HZ[plat]))
    if image.startswith("dhry"):
        chk(logf, "%s: Final values OK" % tag, re.search(r"Final values\s*: OK", txt) is not None)
    else:
        chk(logf, "%s: Correct operation validated" % tag, "Correct operation validated" in txt)
        for k, v in CM_CRC.items():
            m = re.search(re.escape(k) + r"\s*: (0x[0-9a-f]+)", txt)
            chk(logf, "%s: %s = %s" % (tag, k, v), m and m.group(1) == v, m.group(1) if m else "missing")
        m = re.search(r"\[0\]crcfinal\s*: (0x[0-9a-f]+)", txt)
        r["crcfinal"] = m.group(1) if m else None
        m = re.search(r"CoreMark 1\.0 : [^\n]*", txt)
        r["cm_line"] = m.group(0) if m else None
    if "start" in marks and "end" in marks:
        host = marks["end"] - marks["start"]
        secs = float(f["secs"])
        dev = (host - secs) / secs * 100.0
        r["host_secs"] = host
        r["dev_pct"] = dev
        chk(logf, "%s: host stopwatch %.3f s vs secs=%.3f (+-2%%)" % (tag, host, secs),
            abs(dev) <= 2.0, "%+.2f %%" % dev)
    else:
        chk(logf, "%s: stopwatch markers" % tag, False, str(sorted(marks)))
    return r


def rows_of(runs, a, date):
    """Rows in the format of data/board_runs.csv of riscv-softcore-bench."""
    rows = []
    count = {}
    for r in runs:
        f = r.get("fields")
        if not f:
            continue
        count[r["image"]] = count.get(r["image"], 0) + 1
        rows.append({
            "board": a.board, "core": a.core, "config": a.config,
            "design": a.design, "date": date,
            "benchmark": f.get("name", ""), "variant": f.get("variant", ""),
            "run": count[r["image"]],
            "cycles": int(f["cycles"]), "iterations": int(f["iters"]),
            "hz": int(f["hz"]), "secs": f.get("secs", ""),
            "result": f.get("result", ""), "dmips": f.get("dmips", ""),
            "dmips_mhz": f.get("dmips_mhz", ""), "cm_mhz": f.get("cm_mhz", ""),
            "valid": int(f.get("valid", "0")), "time_ok": int(f.get("time_ok", "0")),
            "host_secs": "%.3f" % r["host_secs"] if "host_secs" in r else "",
            "host_dev_pct": "%.2f" % r["dev_pct"] if "dev_pct" in r else "",
            "flags": f.get("flags", "").strip('"'),
        })
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--platform", choices=sorted(HZ), default="atum")
    ap.add_argument("--port", default=DEFAULT_PORT)
    ap.add_argument("--baud", type=int, default=None,
                    help="console rate (default $ATUM_BAUD or uart_load.DEFAULT_BAUD)")
    ap.add_argument("--reps", type=int, default=3)
    ap.add_argument("--extra", action="store_true")
    ap.add_argument("--only", nargs="*", help="run only these images")
    ap.add_argument("--fallback", choices=["pgm", "key", "none"], default="pgm",
                    help="reset when the ROM does not answer (default pgm)")
    ap.add_argument("--sof", help="pgm fallback: quartus_pgm this .sof "
                    "(default: make -C hw/AtumVexii program)")
    ap.add_argument("--pgm-cmd", help="pgm fallback: this command instead")
    ap.add_argument("--log", default="bench-board.log")
    ap.add_argument("--json")
    ap.add_argument("--csv", help="append rows (data/board_runs.csv format)")
    ap.add_argument("--rows-json", help="write rows (data/board_runs.json format)")
    ap.add_argument("--board", default="atum-a3-nano")
    ap.add_argument("--core", default="vexiiriscv")
    ap.add_argument("--config", default="E2")
    ap.add_argument("--design", default=os.path.basename(PROJECT))
    a = ap.parse_args()
    if not os.path.exists(a.port):
        sys.exit("console %s not present (use --port or $ATUM_UART)" % a.port)
    ul = load_module("uart_load", LOADER)
    if a.baud is None:
        a.baud = int(os.environ.get("ATUM_BAUD", ul.DEFAULT_BAUD))
    import serial
    plat = a.platform
    date = time.strftime("%Y-%m-%d")
    logf = open(a.log, "a")
    logf.write("\n# ######## board run, platform %s, %s, %s @ %d bd\n"
               % (plat, time.strftime("%Y-%m-%d %H:%M:%S"), a.port, a.baud))
    plan = []
    for img in STD:
        plan += [(img, "%s/%s#%d" % (plat, img, i + 1)) for i in range(a.reps)]
    if a.extra:
        plan += [(img, "%s/%s#1" % (plat, img)) for img in EXTRA]
    if a.only:
        plan = [p for p in plan if p[0] in a.only]
    runs = []
    for img, tag in plan:
        runs.append(run_one(ul, serial, a, logf, plat, img, tag))
        time.sleep(0.5)
    for img in STD:
        cyc = [int(r["fields"]["cycles"]) for r in runs if r["image"] == img and "fields" in r]
        if len(cyc) >= 2:
            spread = (max(cyc) - min(cyc)) / min(cyc) * 100.0
            chk(logf, "%s/%s: cycle spread over %d runs < 1%%" % (plat, img, len(cyc)),
                spread < 1.0, "%.4f %% (%s)" % (spread, ", ".join(map(str, cyc))))
    nf = sum(1 for ok, _n, _d in res if not ok)
    summary = "%s: %d checks, %d FAIL -> %s" % (plat, len(res), nf, "PASS" if nf == 0 else "FAIL")
    print(summary)
    logf.write("## " + summary + "\n")
    logf.close()
    if a.json:
        with open(a.json, "w") as jf:
            json.dump({"runs": runs, "checks": res}, jf, indent=1)
    rows = rows_of(runs, a, date)
    if a.csv:
        new = not os.path.exists(a.csv) or os.path.getsize(a.csv) == 0
        with open(a.csv, "a", newline="") as cf:
            w = csv.DictWriter(cf, fieldnames=CSV_COLS, lineterminator="\n")
            if new:
                w.writeheader()
            w.writerows(rows)
    if a.rows_json:
        with open(a.rows_json, "w") as jf:
            json.dump(rows, jf, indent=1)
    return 0 if nf == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
