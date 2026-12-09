#!/usr/bin/env python3
"""Derive the E2.4 SoC simulation system from the board system script.

Usage: gen_soc_tcl.py <hw/AtumVexii/src/qsys/system.tcl> <output .tcl>

Takes the board Platform Designer script unchanged (CPU, boot ROM, UART,
PIOs, SDRAM controller with all its parameters, addresses, IRQ) and only
removes what Verilator cannot simulate or what has no function in a
zero-delay simulation:
  - the IOPLL 'pll' (and its exported refclk / pll_reset / pll_locked /
    dram_clk interfaces): the clock bridge 'clk' gets an exported clock
    input instead (same EXPLICIT rate as the PLL output, SYS_HZ);
  - the Reset Release IP 'rr' (ninit_done);
  - the DRAM_CLK DDIO output 'dram_clk_out' (the SDRAM model runs on the
    system clock, DRAM_CLK phase not modelled);
  - the final 'puts' that prints the PLL settings;
  - (E10.5) the SDM mailbox client 'mbox' (intel_mailbox_client, E6) with
    its connections: its simulation model needs the SDM and
    altera_std_synchronizer_bundle, neither available to Verilator; the
    boot ROM memtest (SW = 0) and OpenSBI do not access it.
Every removed / replaced line is counted and checked.
"""
import re
import sys

src, dst = sys.argv[1:3]
lines = open(src).read().split("\n")
out = []
removed = {"pll": 0, "rr": 0, "dram_clk_out": 0, "puts_pll": 0, "mbox": 0}
replaced = 0
skip_cont = False
DROP_IF = [
    (re.compile(r"^\s*(add_instance|set_instance_parameter_value)\s+(pll|rr|dram_clk_out)\b"), None),
    (re.compile(r"^\s*set_interface_property\s+(refclk|pll_reset|pll_locked|dram_clk|ninit_done|dram_clk_out_\w+)\b"), None),
    (re.compile(r"^\s*add_interface\s+(refclk|pll_reset|pll_locked|dram_clk|ninit_done|dram_clk_out_\w+)\b"), None),
]
for ln in lines:
    if skip_cont:
        skip_cont = ln.rstrip().endswith("\\")
        continue
    if re.match(r'^\s*puts\s+"atum_soc: pll', ln):
        removed["puts_pll"] += 1
        skip_cont = ln.rstrip().endswith("\\")
        continue
    if re.match(r"^\s*add_connection\s+pll\.outclk0\s+clk\.in_clk\s*$", ln):
        out += ["# E2.4 sim: exported clock input instead of the IOPLL",
                "set_instance_parameter_value clk EXPLICIT_CLOCK_RATE $SYS_HZ",
                "add_interface clk clock sink",
                "set_interface_property clk EXPORT_OF clk.in_clk"]
        replaced += 1
        continue
    if not ln.lstrip().startswith("#") and (
            re.match(r"^\s*(add_instance|set_instance_parameter_value)\s+mbox\b", ln) or
            re.match(r"^\s*(add_connection|set_connection_parameter_value)\s+.*\bmbox\.", ln)):
        removed["mbox"] += 1
        continue
    m = None
    for rx, _ in DROP_IF:
        m = rx.match(ln)
        if m:
            break
    if m:
        name = m.group(2) if m.re.groups >= 2 else m.group(1)
        key = "pll" if name in ("pll", "refclk", "pll_reset", "pll_locked", "dram_clk") else \
              "rr" if name in ("rr", "ninit_done") else "dram_clk_out"
        removed[key] += 1
        continue
    if re.search(r"\b(pll|rr|dram_clk_out|mbox)\.", ln) and not ln.lstrip().startswith("#"):
        sys.exit(f"gen_soc_tcl: unexpected reference left: {ln.strip()}")
    out.append(ln)

if replaced != 1 or removed["pll"] == 0 or removed["rr"] == 0 or removed["dram_clk_out"] == 0 \
        or removed["puts_pll"] != 1 or removed["mbox"] == 0:
    sys.exit(f"gen_soc_tcl: unexpected source ({replaced} replaced, removed {removed})")
text = "\n".join(out)
if "add_instance sdram sdr_ctrl" not in text or \
        "set_instance_parameter_value sdram CAS_LAT" not in text:
    sys.exit("gen_soc_tcl: sdram parameters not found")
open(dst, "w").write(text)
print(f"gen_soc_tcl: clock input replaced, removed {removed}")
