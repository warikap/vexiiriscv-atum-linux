/*
 * Benchmark HAL platform: VexiiRiscv SoC on the Terasic Atum A3 Nano
 * (Agilex 3 A3CZ135BB18AE7S). CPU, buses, SDR SDRAM controller and
 * peripherals on one IOPLL clock of 400/3 MHz (133.33 MHz).
 */
#ifndef BENCH_PLATFORM_H
#define BENCH_PLATFORM_H

#define PLATFORM_NAME       "atum"

/* altera_16550_uart: 16550 registers from +0 of 0x92000000, 4 bytes
 * apart (reg-shift 2), divisor 9 (925926 bd for 921600) set by the boot
 * ROM */
#define HAL_UART_16550      0x92000000u

/* Standard machine cycle counter */
#define HAL_CYCLE_CSR_LO    "mcycle"
#define HAL_CYCLE_CSR_HI    "mcycleh"

#endif /* BENCH_PLATFORM_H */
