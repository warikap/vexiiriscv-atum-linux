#!/usr/bin/env python3
"""Collect the PD-generated simulation sources for Verilator (E1.2-V; copy used by E2.4, hw/sim/sdram).

Usage: prep_sources.py <generated system dir> <output dir> <file list>

Copies every .v/.sv file below a 'sim/' directory (one copy per file name,
'mentor/' scripts excluded) into <output dir> and writes the file list.
One edit is made, in the AXI master NI only: the 'awlock/arlock reserved
value' check is a concurrent assertion inside always @(*), which Verilator
5.020 does not support; that block is removed. All other assertions of the
NI (among them the issuing-capability checks) are kept and compiled with
--assert.
"""
import os
import re
import sys

src_dir, out_dir, list_file = sys.argv[1:4]
os.makedirs(out_dir, exist_ok=True)

LOCK_BLOCK = re.compile(
    r"always @\(\*\)\s*begin\s*if \(count >= 15\) begin\s*"
    r"ERROR_awlock_reserved_value:.*?ERROR_arlock_reserved_value:.*?\);\s*end\s*end",
    re.S)

seen = {}
for root, dirs, files in os.walk(src_dir):
    dirs.sort()
    rel = os.path.relpath(root, src_dir).split(os.sep)
    if "sim" not in rel or "mentor" in rel:
        continue
    for name in sorted(files):
        if not name.endswith((".v", ".sv")) or name in seen:
            continue
        seen[name] = os.path.join(root, name)

edited = 0
for name, path in sorted(seen.items()):
    with open(path, encoding="latin-1") as f:
        text = f.read()
    if "altera_merlin_axi_master_ni" in name:
        text, n = LOCK_BLOCK.subn("/* awlock/arlock assertion removed for Verilator */", text)
        if n != 1:
            sys.exit(f"prep_sources: lock assertion block not found in {name}")
        edited += 1
    with open(os.path.join(out_dir, name), "w", encoding="latin-1") as f:
        f.write(text)

with open(list_file, "w") as f:
    for name in sorted(seen):
        f.write(os.path.join(out_dir, name) + "\n")
print(f"prep_sources: {len(seen)} files, {edited} master NI file(s) edited")
