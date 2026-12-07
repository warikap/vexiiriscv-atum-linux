/*
 * Benchmark HAL platform: VexiiRiscv SoC on the Digilent Arty A7-35
 * (repository vexiiriscv-arty-linux). CPU at the MIG ui_clk, 81.25 MHz.
 */
#ifndef BENCH_PLATFORM_H
#define BENCH_PLATFORM_H

#define PLATFORM_NAME       "vexii"

/* AXI UART16550: 16550 registers at +0x1000 of the 0x92000000 window,
 * divisor 10 (507812 bd) set by the boot ROM */
#define HAL_UART_16550      0x92001000u

/* Standard machine cycle counter */
#define HAL_CYCLE_CSR_LO    "mcycle"
#define HAL_CYCLE_CSR_HI    "mcycleh"

#endif /* BENCH_PLATFORM_H */
