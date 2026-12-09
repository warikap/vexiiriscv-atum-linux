# Utilization and timing of the Atum A3 Nano design

Tables of a finished build of `hw/AtumVexii` (Quartus Prime Pro 26.3,
`A3CZ135BB18AE7S`), written by

    make -C hw/AtumVexii util-report        # = scripts/util_report.tcl

The script only reads the compilation database and the stored fitter and
Timing Analyzer reports of `PROJ_DIR` (no rebuild). The `design` column
names the `rev/` copy with the same md5 as the current `.sof`.

Current tables: rev110 (`060946ec...`, own SDR SDRAM controller
`sdr_ctrl` with `MAX_RD_BURSTS` 8), system clock 133.33 MHz (T = 7.5 ns),
default compiler settings.

## resources.csv

One row per scope, numbers from the fitter (after placement):

| scope | hierarchy |
|---|---|
| `design` | whole design (top level) |
| `core-in-context` | `u_soc\|cpu\|cpu\|u_core\|vexiis_0_logic_core`: the VexiiRiscv entity only, without CLINT, PLIC and the TileLink/AXI bridges of the SocGen netlist |
| `vexii_axi` | `u_soc\|cpu\|cpu`: the whole wrapper with the SocGen netlist `VexiiAtum` (core + CLINT + PLIC + bridges) |
| `sdram` | SDR SDRAM controller `sdr_ctrl` (`u_soc\|sdram`: command engine `u_core` + Avalon-MM wrapper) |
| `mailbox` | SDM mailbox client `u_soc\|mbox` + the fabric added by Quartus (`auto_fab_0`: mailbox fabric, SDM bridge) |
| `interconnect` | both Platform Designer interconnects |
| `uart`, `bootrom` | 16550 UART, boot ROM |

Columns:

- `alm`: ALMs needed (`[A] used - [B] recoverable by dense packing + [C] unavailable`),
  the "Logic utilization" figure of Quartus;
- `alut`: combinational ALUTs for logic (no route-throughs);
- `ff`: dedicated logic registers; `io_ff`: I/O registers (they are counted
  at the top level only, so the SDRAM controller shows 0);
- `mlab_bits`, `mlabs`: logical size and number of MLABs (Fitter RAM Summary);
  `mlab_alm`: ALMs used as memory;
- `m20k`, `block_mem_bits`: M20K blocks and their bits; `dsp`: DSP blocks
  needed (after dense merging); `pins`: I/O pins (design row only);
- `wns_ns`, `whs_ns`, `fmax_mhz`: design row: worst setup/hold slack of the
  system clock over all corners (includes the SDRAM input paths from
  `DRAM_CLK`) and its restricted Fmax from the Fmax summary;
  core row: worst setup/hold path starting or ending in the core, all
  corners, and `1/(T - WNS)`.

### ALM is not a 7-series LUT

The reference table (Arty A7, Vivado) counts 6-input LUTs. An Agilex ALM
holds two adaptive LUTs (one 6-input function, or two smaller ones in
fractured mode, up to 8 inputs with shared inputs) and four registers, so
roughly 1 ALM ~ 2 ALUTs and the ALM count is not comparable with a LUT
count. The closest quantity to "LUT" is `alut`; even that differs (ALUTs
of up to 8 inputs, packing). Compare within one family only, or state the
unit next to the number.

## timing.csv

- `clock` rows: worst setup and hold slack per clock over all corners and
  the Fmax summary (stored Timing Analyzer report of the build);
- `sys_reg2reg`: system clock, register to register only;
- `core_from_to`: paths from or to any keeper of the core entity.

Fmax of the system clock is computed by Quartus for register-to-register
paths of the same clock only; the SDRAM I/O paths (`DRAM_CLK`) are
constrained separately and set the overall WNS.

## resources_ooc.csv (out of context)

Written by hand from a separate run, not by `util-report`: the SocGen
netlist alone (`../ip/vexii/rtl/VexiiAtum.v` + `../ip/vexii/src/vexii_rams.v`,
top `VexiiAtum`), same part, `VIRTUAL_PIN ON` on all ports,
`create_clock -period 7.500 [get_ports litex_clk]`, default settings,
`quartus_syn`, `quartus_fit`, `quartus_sta --mode=finalize`. Out-of-context
numbers are not directly comparable with the in-context ones (no
cross-boundary optimisation, virtual pins instead of the interconnect,
different packing). The run was made with the netlist of rev107 (named
in the `design` column); the netlist has not changed since, so the
numbers also hold for rev110.
