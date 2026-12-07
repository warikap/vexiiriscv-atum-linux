#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026 Marcin Zaremba
"""Apply the local changes of vexiiriscv-atum-linux to the Altera SDR SDRAM
controller IP (altera_avalon_new_sdram_controller) copied from Quartus.

Usage (in hw/ip/altera_avalon_new_sdram_controller, after copying the IP):

    python3 apply_local_changes.py            # edits em_sdram_qsys.pm in place
    python3 apply_local_changes.py --check    # only checks, writes nothing

The script contains no code of the IP. It finds the two places by the
names of the controller states and signals (M_WAIT, M_OPEN, m_state,
m_next, m_cmd, oe) and checks every step:

  1. em_sdram_qsys.pm must have the md5 sum listed in original.md5 (the
     copy the project started from); a file that already carries the
     changes (md5 of the result) is reported and left alone;
  2. state M_WAIT (the second definition, the one of the controller
     without shared tri-state pins): the statement that leaves the wait
     state ("else" branch of the countdown, m_state <= m_next) is turned
     into a list that also switches the DQ output enable (oe) on when the
     next state is the WRITE state M_WR, one clock cycle before the WRITE;
  3. state M_OPEN: after its first statement (the NOP command on m_cmd)
     oe follows ~active_rnw, so the DQ drivers stay on while a row opened
     for writing waits there;
  4. the result must have the md5 sum of the file used in this project.

Why: the output enable path of the Agilex 3 HVIO buffers (about 5.7 ns
oe -> pad against 2.7 ns for the data) cannot meet the DQ setup time of
the SDRAM within the WRITE cycle itself (-1.1 ns at 125 MHz). With oe one
cycle earlier and a multicycle setup of 2 for oe -> DQ
(hw/AtumVexii/src/constr/sdram.sdc) the path has +6.9 ns slack. The bus
is idle at both places: a write never follows read data without
PRECHARGE + ACTIVATE.
"""

import argparse
import hashlib
import os
import re
import sys

TARGET = "em_sdram_qsys.pm"
MD5_LIST = "original.md5"
# md5 of em_sdram_qsys.pm with the local changes (filled in by publish.sh
# from the file of the published stage)
RESULT_MD5 = "2f70fd17ff33e69f3495cb61c290f56c"

# Our added code. Indentation is relative to the statement it replaces
# (change 1) or follows (change 2).
CHANGE1 = [
    (0, 'else =>'),
    (4, '['),
    (5, 'e_assign->new(["m_state" => "m_next"]),'),
    (5, '# LOCAL PATCH (atum, E1.4-F): turn the DQ drivers on'),
    (5, '# one cycle before the first WRITE after an ACTIVATE.'),
    (5, '# m_data already holds active_data (loaded by the'),
    (5, '# ACTIVATE state), the value the WRITE state drives;'),
    (5, '# the bus is idle here (a write never follows read'),
    (5, '# data without PRECHARGE + ACTIVATE). The output'),
    (5, '# enable of the Agilex 3 HVIO buffers is several ns'),
    (5, '# slower than the data path and cannot meet the DQ'),
    (5, '# setup within the WRITE cycle itself.'),
    (5, 'e_if->new'),
    (5, '({'),
    (9, 'comment   => " pre-enable DQ before the first WRITE",'),
    (9, 'condition => "(m_next == $M_WR)",'),
    (9, 'then      => ["oe" => "1\'b1"],'),
    (5, '}),'),
    (5, '],'),
]
CHANGE2 = [
    '# LOCAL PATCH (atum, E1.4-F): keep the DQ drivers on while a',
    '# row opened for writing waits here, so that a WRITE issued',
    '# straight from this state (same row, no ACTIVATE) also has',
    '# its output enable one cycle ahead (see M_WAIT). A row opened',
    '# for writing never has read data on the bus (a read needs',
    '# PRECHARGE + ACTIVATE first).',
    'e_assign->new(["oe"        => "~active_rnw"]),',
]

# Patterns (state and signal names only)
RE_STATE = re.compile(r'^\s*\$m_contents_hash\{\$(M_\w+)\}\s*=')
RE_LEAVE_WAIT = re.compile(r'^(\s*)else\s*=>\s*\[\s*"m_state"\s*=>\s*"m_next"\s*\],\s*$')
RE_NOP_CMD = re.compile(r'^(\s*)e_assign->new\(\[\s*"m_cmd"\s*=>\s*"\{csn_decode,"\.\$NOP\."\}"\s*\]\),\s*$')


def die(msg):
    sys.stderr.write("apply_local_changes.py: error: %s\n" % msg)
    sys.exit(1)


def md5(data):
    return hashlib.md5(data).hexdigest()


def state_blocks(lines, name):
    """(start, end) line ranges of every definition of state 'name'."""
    starts = [(i, m.group(1)) for i, l in enumerate(lines)
              for m in [RE_STATE.match(l)] if m]
    out = []
    for k, (i, n) in enumerate(starts):
        if n == name:
            end = starts[k + 1][0] if k + 1 < len(starts) else len(lines)
            out.append((i, end))
    return out


def apply(lines):
    # change 1: second M_WAIT definition
    waits = state_blocks(lines, "M_WAIT")
    if len(waits) != 2:
        die("expected 2 definitions of state M_WAIT, found %d" % len(waits))
    s, e = waits[1]
    hits = [i for i in range(s, e) if RE_LEAVE_WAIT.match(lines[i])]
    if len(hits) != 1:
        die("M_WAIT: expected 1 'else => [m_state => m_next]' statement, found %d" % len(hits))
    i = hits[0]
    ind = len(RE_LEAVE_WAIT.match(lines[i]).group(1))
    lines[i:i + 1] = [" " * (ind + d) + t for d, t in CHANGE1]

    # change 2: first statement of M_OPEN
    opens = state_blocks(lines, "M_OPEN")
    if len(opens) != 1:
        die("expected 1 definition of state M_OPEN, found %d" % len(opens))
    s, e = opens[0]
    hits = [i for i in range(s, e) if RE_NOP_CMD.match(lines[i])]
    if not hits:
        die("M_OPEN: NOP command statement on m_cmd not found")
    i = hits[0]
    ind = len(RE_NOP_CMD.match(lines[i]).group(1))
    lines[i + 1:i + 1] = [" " * ind + t for t in CHANGE2]
    return lines


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--check", action="store_true", help="check only, write nothing")
    ap.add_argument("-C", "--dir", default=os.path.dirname(os.path.abspath(__file__)),
                    help="IP directory (default: the directory of this script)")
    a = ap.parse_args()

    path = os.path.join(a.dir, TARGET)
    if not os.path.isfile(path):
        die("%s not found: copy the IP from Quartus first (see README.md)" % path)
    want = None
    with open(os.path.join(a.dir, MD5_LIST)) as f:
        for line in f:
            p = line.split()
            if len(p) == 2 and p[1] == TARGET:
                want = p[0]
    if want is None:
        die("%s has no entry for %s" % (MD5_LIST, TARGET))

    data = open(path, "rb").read()
    have = md5(data)
    if have == RESULT_MD5:
        print("%s: the local changes are already applied (md5 %s)" % (TARGET, have))
        return
    if have != want:
        die("%s: md5 %s, expected %s (the unmodified copy of original.md5) "
            "or %s (already changed); another release of the IP?"
            % (TARGET, have, want, RESULT_MD5))

    text = data.decode("latin-1")
    lines = apply(text.split("\n"))
    out = "\n".join(lines).encode("latin-1")
    got = md5(out)
    if got != RESULT_MD5:
        die("result md5 %s differs from the expected %s; nothing written" % (got, RESULT_MD5))
    if a.check:
        print("%s: changes apply cleanly (result md5 %s), nothing written" % (TARGET, got))
        return
    with open(path, "wb") as f:
        f.write(out)
    print("%s: local changes applied (md5 %s -> %s)" % (TARGET, have, got))


if __name__ == "__main__":
    main()
