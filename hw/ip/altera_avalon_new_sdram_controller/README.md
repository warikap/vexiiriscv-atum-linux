# Altera SDR SDRAM controller IP (not included)

The SoC uses the Platform Designer component
`altera_avalon_new_sdram_controller` ("SDRAM Controller Intel FPGA IP")
for the 64 MB SDR SDRAM of the board. Quartus Prime Pro 26.3 no longer
ships it, so the project uses a copy taken from an older Quartus Prime
release that still ships the classic SDRAM controller (the files are
dated version 22.1, "(C) 2001-2020 Intel Corporation"). The files are
licensed by Intel under the Intel FPGA IP licence terms (use with
Intel/Altera devices only) and are **not redistributed in this
repository**. Copy them from your own Quartus installation into this
directory before building the hardware.

## Where to get it

In a Quartus Prime installation that contains the IP:

```
<quartus install>/ip/altera/sopc_builder_ip/altera_avalon_new_sdram_controller/
```

Copy these seven files into `hw/ip/altera_avalon_new_sdram_controller/`
(the directory must have exactly this name, it is in `IP_SEARCH_PATHS`
of `hw/AtumVexii/Makefile`):

```
altera_avalon_new_sdram_controller_hw.tcl
altera_avalon_new_sdram_controller.qprs
em_altera_sodimm.pl
em_new_sdram_controller.pl
em_sdram.pm
em_sdram_qsys.pm
generate_rtl.pl
```

`original.md5` lists the md5 sums of the copy this project started from;
use it to identify a matching release:

```
cd hw/ip/altera_avalon_new_sdram_controller
md5sum -c original.md5
```

## Local changes

The project changes `em_sdram_qsys.pm` (the Perl
generator of the controller RTL) in two places, marked `LOCAL PATCH` in
the result:

1. **State `M_WAIT`** (the variant without shared tri-state pins): when
   the wait after an ACTIVATE ends and the next state is the WRITE state
   `M_WR`, the DQ output enable `oe` is switched on in that cycle, one
   clock cycle before the WRITE. The write data register already holds
   the data the WRITE drives, and the bus is idle (a write never follows
   read data without PRECHARGE + ACTIVATE).
2. **State `M_OPEN`**: `oe` follows `~active_rnw`, so the DQ drivers stay
   on while a row opened for writing waits there, and a WRITE issued from
   this state (same row, no new ACTIVATE) also has its output enable one
   cycle ahead. A row opened for writing never has read data on the bus.

Why: the output enable path of the Agilex 3 HVIO buffers is much slower
than the data path (about 5.72 ns oe -> pad against 2.66 ns for the
data), so with `oe` switched in the WRITE cycle itself the DQ setup time
of the SDRAM was missed by about 1.1 ns at 125 MHz. With `oe` one cycle
earlier, `hw/AtumVexii/src/constr/sdram.sdc` sets a multicycle setup of 2
for the `oe` -> DQ paths, which then have about +6.9 ns slack. The
SDRAM simulation (`make -C hw/sim/sdram e24`) checks that every WRITE
finds `oe` already on and that DQ never sees a conflict.

`apply_local_changes.py` (own code, BSD-3-Clause, no code of the IP in
it) makes both changes. It checks the md5 sum of the copied
`em_sdram_qsys.pm` against `original.md5`, edits the file by locating the
two states and the statements by their state and signal names, and
checks the md5 sum of the result against the file used in this project;
on any mismatch it stops with an error and writes nothing:

```
cd hw/ip/altera_avalon_new_sdram_controller
python3 apply_local_changes.py --check     # dry run
python3 apply_local_changes.py
```

With a copy from another release (md5 differs) make the two changes by
hand as described above and check the result with the simulation and the
timing report of the build.

The generated controller RTL needs `QUARTUS_ROOTDIR` (exported by
`hw/common/quartus.mk`): the component sources helper scripts of the
Quartus installation.
