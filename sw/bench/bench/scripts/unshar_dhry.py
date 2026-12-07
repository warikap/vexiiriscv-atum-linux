#!/usr/bin/env python3
"""Extract files from the netlib Dhrystone shell archive without running it.

The archive (https://www.netlib.org/benchmark/dhry-c) is a sequence of
    sed >NAME <<'//GO.SYSIN DD NAME' 's/^-//'
    ...lines, each prefixed with '-'...
    //GO.SYSIN DD NAME
blocks. Only plain file names are accepted (no paths).

usage: unshar_dhry.py ARCHIVE OUTDIR [NAME ...]
"""
import os
import re
import sys

HDR = re.compile(r"^sed >([A-Za-z0-9_.]+) <<'//GO\.SYSIN DD \1' 's/\^-//'$")


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    arc, out, want = sys.argv[1], sys.argv[2], set(sys.argv[3:])
    with open(arc, encoding="latin-1") as f:
        lines = f.read().split("\n")
    os.makedirs(out, exist_ok=True)
    found, i = set(), 0
    while i < len(lines):
        m = HDR.match(lines[i])
        i += 1
        if not m:
            continue
        name, body = m.group(1), []
        end = "//GO.SYSIN DD " + name
        while i < len(lines) and lines[i] != end:
            ln = lines[i]
            body.append(ln[1:] if ln.startswith("-") else ln)
            i += 1
        i += 1
        if want and name not in want:
            continue
        with open(os.path.join(out, name), "w", encoding="latin-1") as f:
            f.write("\n".join(body) + "\n")
        found.add(name)
    missing = want - found
    if missing:
        sys.exit("unshar_dhry: missing " + " ".join(sorted(missing)))


if __name__ == "__main__":
    main()
