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

None in this stage: the IP is used as copied. Later stages of this
repository change `em_sdram_qsys.pm` and add a script that makes the
changes (see the README.md of the IP directory in the latest commit).

The generated controller RTL needs `QUARTUS_ROOTDIR` (exported by
`hw/common/quartus.mk`): the component sources helper scripts of the
Quartus installation.
