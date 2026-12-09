#!/usr/bin/env python3
"""Declared maximumPendingReadTransactions of sdr_ctrl s1 (Platform Designer).

Usage: sdrc_maxpend.py <sdr_ctrl_hw.tcl> [<params.tcl>] [<NAME>=<n> ...]

Reads the 'set_interface_property s1 maximumPendingReadTransactions <v>'
line of the component and prints the value it gives for the instance:
  <number>                       the number
  [expr {$cl + <n>}]             CAS latency + n
  [get_parameter_value <NAME>]   NAME from <params.tcl>
                                 ('set_instance_parameter_value <inst> NAME v')
                                 or a NAME=<n> argument (the argument wins),
                                 else the default of the component
                                 parameter table ('    NAME <default> ...')
CAS_LAT is looked up the same way. Prints 0 when the form is not recognised (the
testbench check is then off).
"""
import re
import sys

hw = open(sys.argv[1]).read()
params = {}
args = {}
for a in sys.argv[2:]:
    if re.fullmatch(r"\w+=\d+", a):
        k, v = a.split("=", 1)
        args[k] = v
    else:
        for m in re.finditer(r"^\s*set_instance_parameter_value\s+\S+\s+(\w+)\s+(\S+)", open(a).read(), re.M):
            params[m.group(1)] = m.group(2)


params.update(args)


def value(name):
    if name in params:
        return int(params[name])
    m = re.search(r"^\s+%s\s+(\d+)\s" % re.escape(name), hw, re.M)
    return int(m.group(1)) if m else None


m = re.search(r"^\s*set_interface_property s1 maximumPendingReadTransactions\s+(.+?)\s*$", hw, re.M)
v = None
if m:
    e = m.group(1)
    cl = value("CAS_LAT")
    if re.fullmatch(r"\d+", e):
        v = int(e)
    elif (mm := re.fullmatch(r"\[expr \{\$cl \+ (\d+)\}\]", e)) and cl is not None:
        v = cl + int(mm.group(1))
    elif mm := re.fullmatch(r"\[get_parameter_value (\w+)\]", e):
        v = value(mm.group(1))
print(v if v is not None else 0)
