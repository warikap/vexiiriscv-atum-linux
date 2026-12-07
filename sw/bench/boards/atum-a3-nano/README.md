# Terasic Atum A3 Nano

| Item | Value |
|---|---|
| FPGA | Altera Agilex 3 `A3CZ135BB18AE7S`, Quartus Prime Pro 26.3 |
| Memory | SDR SDRAM ISSI IS42VM32160G-6, 64 MB, x32, 1.8 V, at 0x80000000 (cached), Altera `altera_avalon_new_sdram_controller` |
| Clocks | one IOPLL clock from the 50 MHz `CLOCK0_50`: 50 * 8 / 3 = 133.33 MHz for CPU, buses, SDRAM controller and peripherals (`DRAM_CLK`: second IOPLL output, same frequency, phase shifted) |
| Console | `altera_16550_uart` at 0x92000000 (registers from +0, 4 bytes apart), 921600 bd (divisor 9: 925926 bd), USB-Blaster III (FT2232H) channel B |
| Loader | on-chip boot ROM, frame protocol of `tools/uart_load.py`; quick SDRAM test of 1 MiB at 0x80000000 after reset, before the prompt |
| Reset | KEY[0], SoC soft reset (ROM command `r`, PIO_OUT bit 3), FPGA reconfiguration over JTAG |

Cores: `vexiiriscv/` (VexiiRiscv, configuration E2 of the Arty A7-35
design without the edge-triggered PLIC option).
