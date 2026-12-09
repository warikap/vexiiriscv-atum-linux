# Results

Measurements on the Terasic Atum A3 Nano (Altera Agilex 3
`A3CZ135BB18AE7S`), Quartus Prime Pro 26.3, at every stage of the
project. Times were taken with host timestamps on the serial console
unless stated otherwise. The CPU comparison with other soft cores and
with the same core on the Arty A7-35 is in [riscv-softcore-bench](https://github.com/warikap/riscv-softcore-bench).

Notation: steps are named `E<stage>.<step>` and bitstreams `revNNN` in the
comments and notes of this repository.

| Stage | Steps | Bitstreams | Content |
|---|---|---|---|
| 0 | E0.x | | skeleton (vendor SDR SDRAM controller IP of the stages up to 8, not included) |
| 1-5 | E0.x-E5.x | rev100-rev101 | Quartus flow, VexiiRiscv component, SDRAM controller, boot ROM, simulation, OpenSBI, Yocto, Linux at 125 MHz, 115200 baud |
| 5b | E5b.0, E5b.4 | rev102-rev103 | 133.33 MHz system clock, 125 MHz fallback |
| 5.6 | E5.6 | rev104 | console at 921600 baud |
| 6 | E6.0-E6.3 | rev105-rev106 | Mailbox Client, boot from the QSPI flash |
| 6.4 | E6.4 | rev107 | 1024 words per flash read |
| 8 | E8.x | rev107 | benchmarks, resource and timing reports |
| 10 | E10.x | rev108-rev109 | own SDR SDRAM controller `sdr_ctrl` |

## Final state (stage 10)

Stage 10 changes only the SDRAM controller; the values below are those
of rev107 (stage 8) except where the controller makes a difference, see
[Own SDR SDRAM controller](#own-sdr-sdram-controller-stage-10).

| Item | Value |
|---|---|
| System clock | 133.33 MHz (50 MHz * 8 / 3), one domain; DRAM_CLK phase -6950 ps |
| Power-on (FPGA configuration from the flash) -> login prompt | about 7 s |
| QSPI image load (5 781 400 B, 2 segments) | 3.53 s (1597 KB/s) |
| UART image load (5.8 MB, 921600 baud) | 63.7 s |
| Jump to OpenSBI -> login prompt | 2.92 s (rev108; 3.1 s with the previous controller) |
| Dhrystone / CoreMark | 191.63 DMIPS (1.437 DMIPS/MHz), 381.66 CoreMark (2.862 CoreMark/MHz) |
| FPGA resources | 8 120 ALM (18 % of 45 800), 10 072 ALUT, 13 328 FF, 45 M20K, 2 DSP |
| Timing at 133.33 MHz (7.5 ns) | WNS +0.152 ns (SDRAM input paths), WHS +0.015 ns; restricted Fmax of the system clock 141.96 MHz; worst core path +0.713 ns (147.3 MHz) |

## Boot times

| Stage (bitstream) | Clock, console | Load path | Load time | Jump -> login |
|---|---|---|---|---|
| 1-5 (rev101) | 125 MHz, 115200 baud | UART, 5.78 MB | 502.5 s | 3.72 s |
| 5b (rev103) | 133.33 MHz, 115200 baud | UART, 5.78 MB | 502.5 s | 3.5 s |
| 5.6 (rev104) | 133.33 MHz, 921600 baud | UART, 5.78 MB | 63.7 s | 3.0-3.1 s |
| 6 (rev106) | 133.33 MHz, 921600 baud | QSPI, 256 words per read | 8.47 s (666 KB/s) | 3.11 s |
| 6.4 (rev107) | 133.33 MHz, 921600 baud | QSPI, 1024 words per read | 3.53 s (1597 KB/s) | 3.11 s |

- From the boot ROM command `f` to the login prompt: 11.6 s at stage 6,
  about 6.7 s at stage 6.4. Power-on with `SW[0] = 1` to the login
  prompt: about 7 s (stage 6.4, including the FPGA configuration).
- `ls -R /` (initramfs): 2.56 s at 125 MHz, 2.41 s at 133.33 MHz;
  `sleep 1` takes 1.03 s. Timer against the host: -3.5 ppm (125 MHz) and
  -9 ppm (133.33 MHz), within the measurement resolution.
- Free memory after boot: about 57 MB of the 64 MB (OpenSBI and the
  kernel take the rest; the initramfs lives in RAM).
- The boot ROM tests 1 MiB of SDRAM after every reset (83-93 ms at
  133.33 MHz); the full 64 MiB test (command `m`) takes about 6-6.7 s.

### QSPI flash through the SDM mailbox

The configuration flash (MT25QU128) is reachable only through the SDM;
the SoC uses the Mailbox Client IP with `QSPI_OPEN`, `QSPI_SET_CS`,
`QSPI_READ` and `QSPI_CLOSE`. Each read command costs about 0.5 ms plus
the transfer, so the words per command set the throughput (boot ROM
command `q`, 256 KB):

| Words per `QSPI_READ` | Time per read | Throughput |
|---|---|---|
| 128 | 998 us | 500 KB/s |
| 256 | 1492 us | 670 KB/s |
| 512 | 1984 us | 1007 KB/s |
| 1024 | 2484 us | 1610 KB/s |

1024 words is the largest read the SDM accepts (and the size of the
response FIFO of the Mailbox Client). If the first large read fails, the
boot ROM continues with 256 words per read. The SDM keeps the flash
usable for JTAG programming as long as the ROM closes it (`QSPI_CLOSE`
after every access, also on errors).

## Console

- 115200 baud (stages 1-5b): loading Linux takes 502 s.
- 921600 baud (from stage 5.6): divisor 9 at 133.33 MHz (925 926 baud,
  +0.47 %), the FT2232H of the USB-Blaster III runs at 923 077 baud
  (12 MHz / 13); 7.9 times faster loading than at 115200 baud. The
  125 MHz fallback uses 460800 baud (divisor 17, -0.27 %).
- With the default receive FIFO threshold of the 16550 (16 bytes, about
  173 us at 921600 baud) Linux lost characters of fast pastes (receiver
  overrun); the layer sets the threshold to 8 bytes at boot
  (`atum-console`), after which 66 of 66 pastes of 1500 bytes arrived
  complete.

## SDR SDRAM and the DRAM_CLK phase

The SDRAM (ISSI IS42VM32160G-6, x32, 1.8 V) runs at the system clock with
CAS latency 3. Up to stage 8 it was driven by a vendor SDR SDRAM
controller IP (not part of this repository); stage 10 replaces it by the
own controller `sdr_ctrl` (next section). `DRAM_CLK` is
forwarded through a DDIO output from a second IOPLL output with the same
frequency and a phase offset; the SDC models the board without trace data
and was calibrated against a phase sweep on the board (memory test of the
boot ROM, 3 runs per point):

| Clock | Passing phases | Chosen |
|---|---|---|
| 125 MHz | about -4350 to -9200 ps (window about 4.85 ns) | -6800 ps |
| 133.33 MHz | -4600 to -8800 ps (fail at -4000; the other edge not determined) | -6950 ps |

Outside the window the board showed two failure modes: reads returning
the next word (command hold, phases from -1400 to -3600 ps) and write
errors on DQ[31:16] only (around -4200 ps; these bits sit in another I/O
bank than the clock and the lower data bits).

The output enable path of the Agilex 3 HVIO buffers (about 5.7 ns) is
too slow for the DQ setup time in the WRITE cycle itself, so the DQ
output enable must switch on one cycle before a WRITE (-1.1 ns slack
without that, +6.9 ns with it and a multicycle constraint); the previous
controller needed two local changes for this, `sdr_ctrl` does it by
design. The refresh period must stay within 64 ms for 8192 rows
(7.8125 us rounded to clock cycles gave 64.03 ms in the simulation, so
the interval is rounded down).

With `sdr_ctrl` the DRAM_CLK phase window at 133.33 MHz (boot ROM
memory test and Linux, 3 runs per point) is -4250 to -8600 ps (at least
4.35 ns, the same edges as with the previous controller); -6950 ps stays
the default, the only point with all timing constraints met.

## Own SDR SDRAM controller (stage 10)

`hw/ip/sdr_ctrl/sdr_ctrl.v` was written for this project from the SDRAM
datasheet and the Avalon-MM specification: one Verilog-2001 file, no
vendor primitives, I/O register placement only through synthesis
attributes. A platform independent command engine (an open row per bank,
timing counters per bank, CAS latency 2 or 3, all cycle counts derived
from `CLK_HZ`) sits behind an Avalon-MM slave with pipelined reads and
linear bursts of up to 16 words; every SDRAM pin register, including the
32 DQ output enables, is placed in the I/O cells. Comparison with the
vendor IP of stage 8 (rev107) on rev108, 133.33 MHz:

| Item | Vendor IP (rev107) | `sdr_ctrl` (rev108) |
|---|---|---|
| Controller ALM / ALUT / FF | 175 / 266 / 280 | 172 / 279 / 350 |
| Controller + interconnect to the CPU, ALM | 413 | 477 |
| Whole design, ALM | 8 120 | 8 131 |
| Setup / hold slack of the system clock [ns] | +0.152 / +0.015 | +0.134 / +0.017 |
| Boot ROM test of 64 MiB (command `m`) | 5 248 ms | 5 126 ms (-2.3 %) |
| Jump to OpenSBI -> login prompt | 3.11 s | 2.92 s (-6.1 %) |
| Linux memset / memcpy | 115.4 / 58.3 MB/s | 126.4 / 63.2 MB/s |
| Linux sequential / random reads (64-byte lines) | 106.4 / 69.3 MB/s | 110.5 / 76.6 MB/s |
| `dd` write of 16 MiB | 16.8 MB/s | 18.4 MB/s |
| Dhrystone / CoreMark | 191.63 DMIPS / 381.66 | the same (loops run from L1) |

Linux ran a memory stress test for 1 h (702 iterations, about 33 GB)
without errors. The controller alone reaches about 196 MHz out of
context. A separate test design (the controller with a memory test in
RTL, not part of this repository) ran the SDRAM at 166.67 MHz: phase
window about 4.6 ns, 64 MiB tests for 1 h (4 060 runs) without errors,
649 / 650 / 401 MB/s for sequential writes / reads / random reads
(vendor IP: 635 / 636 / 289 MB/s). The Linux system stays at
133.33 MHz.

The Verilator testbench `hw/sim/sdrc` (`make -C hw/sim/sdrc test`) runs
the controller against the SDRAM model with a monitor of the datasheet
timing at 133.33 and 166.67 MHz (and CL2 at 100 MHz) with random burst
traffic over more than one refresh period: no violations, refresh of
all rows within 63.9 ms.

## FPGA resources and timing per stage

Whole design, A3CZ135BB18AE7S (45 800 ALM):

| Stage | Bitstream | Change | ALM | M20K | Setup / hold slack [ns] | Fmax (system clock) |
|---|---|---|---|---|---|---|
| 1-5 | rev101 | first Linux design, 125 MHz | 6 647 (15 %) | 43 | +0.504 / +0.026 (core +0.758) | 138.08 MHz |
| 5b | rev103 | 133.33 MHz | 6 657 | 43 | +0.152 / +0.021 | 139.96 MHz |
| 5.6 | rev104 | new boot ROM only | as rev103 | | +0.152 / +0.021 | 139.96 MHz |
| 6 | rev106 | Mailbox Client + SDM fabric | 8 120 (18 %) | 45 | +0.152 / +0.015 | 141.96 MHz |
| 6.4 | rev107 | new boot ROM only | 8 120 (18 %) | 45 | +0.152 / +0.015 | 141.96 MHz |
| 10 | rev108 | own SDRAM controller | 8 131 (18 %) | 45 | +0.134 / +0.017 | 142.84 MHz (core) |

- All builds: one clock domain for the SoC; the only transfers to other
  clocks are the SDRAM I/O paths (`DRAM_CLK`) and, from stage 6, the
  clock crossing inside the mailbox fabric that Quartus adds (internal
  250 MHz oscillator, slack +0.553 / +0.038 ns).
- The worst paths of the design are SDRAM input paths. The CPU core alone
  would allow about 147 MHz in this design.
- The bitstream (`.rbf`) is reproducible from the sources (checked at
  stage 1-5); the `.sof` is not byte identical between builds.

Breakdown of rev107 (`hw/AtumVexii/reports/resources.csv`):

| Block | ALM | ALUT | FF | M20K | DSP |
|---|---|---|---|---|---|
| whole design | 8 120 | 10 072 | 13 328 | 45 | 2 |
| VexiiRiscv core (entity only) | 5 162 | 5 934 | 7 800 | 26 | 2 |
| SocGen netlist (core + CLINT + PLIC + bridges) | 5 853 | 6 798 | 9 456 | 26 | 2 |
| SDR SDRAM controller (vendor IP; `sdr_ctrl` in rev108: 172 / 279 / 350) | 175 | 266 | 280 | 0 | 0 |
| Mailbox Client + SDM fabric | 1 224 | 1 580 | 2 260 | 2 | 0 |
| Platform Designer interconnects | 506 | 903 | 873 | 1 | 0 |
| 16550 UART | 295 | 422 | 369 | 0 | 0 |
| boot ROM (32 KiB) | 35 | 40 | 3 | 16 | 0 |

Out of context, the SocGen netlist alone needs 6 060 ALM and reaches
149.45 MHz (`resources_ooc.csv`). An Agilex ALM holds two adaptive LUTs
and four registers, so ALM counts are not comparable with 7-series LUT
counts (see `hw/AtumVexii/reports/README.md`).

## Benchmarks

Bare-metal Dhrystone 2.1 and CoreMark with the methodology of
[riscv-softcore-bench](https://github.com/warikap/riscv-softcore-bench) (GCC 13.2, `-O2 -march=rv32im_zicsr -mabi=ilp32`,
Dhrystone with `-fno-inline`, 3 runs after a reset, host stopwatch as a
cross-check of the cycle counter), rev107 at 133.33 MHz:

| Benchmark | Result | Per MHz |
|---|---|---|
| Dhrystone (5 000 000 runs, 396.0 cycles per run) | 191.63 DMIPS | 1.437 DMIPS/MHz |
| CoreMark (5000 iterations) | 381.66 | 2.862 CoreMark/MHz |
| Dhrystone with inlining | | 1.669 DMIPS/MHz |
| Dhrystone `-O3` | | 1.441 DMIPS/MHz |
| CoreMark `-O3` | | 3.012 CoreMark/MHz |

The spread between runs is below 1e-5 %. The results per MHz are the
same as with the identical core on the Arty A7-35 (81.25 MHz, DDR3):
the benchmark loops run from the L1 caches, so the memory system does
not change the cycle counts. CoreMark scores are not certified EEMBC
results.

## Simulation

- `make -C hw/sim test`: boot ROM (banner, UART loader with negative
  cases, SoC reset), AXI write ordering, timer, PLIC, OpenSBI with an
  S-mode test payload and SBI reboot; all pass, also with random bus
  jitter (`JITTER=1`). The tests derive their expectations from the
  clock and the console rate.
- `make -C hw/sim test-qspi`: QSPI boot through a model of the mailbox,
  the SDM and the flash (boot, 1024 and 256 word reads, the fallback from
  1024 to 256 words, empty flash, OPEN and READ errors, timeout, bad CRC,
  `SW[0]`, missing mailbox, OpenSBI from the flash); 523 checks pass.
- `make -C hw/sim/sdrc test`: `sdr_ctrl` with the SDRAM model and timing
  monitor at 133.33 and 166.67 MHz.
- `make -C hw/sim/sdram e24-soc`: the whole Platform Designer system with
  the boot ROM, at 133.33 and 125 MHz.
