# Timing constraints of the VexiiRiscv SoC on the Terasic Atum A3 Nano
# (clocks and asynchronous I/O); the SDRAM interface is in sdram.sdc.

# 50 MHz board oscillator (LMK3C0105), pin K43: IOPLL reference clock
create_clock -name CLOCK0_50 -period 20.000 [get_ports {CLOCK0_50}]

# IOPLL output clocks: created by the SDC of the IOPLL IP itself
# (derive_pll_clocks is not supported for Agilex 3, warning 19049)
derive_clock_uncertainty

# Asynchronous inputs: push buttons, slide switches and the UART receive
# line pass 2-FF synchronisers (or the reset bridge) in sys_clk; the zero
# I/O delays only mark the ports as constrained, the paths are false paths
set_input_delay -clock CLOCK0_50 0.0 [get_ports {KEY[*] SW[*] uart_rxd}]
set_false_path -from [get_ports {KEY[*] SW[*] uart_rxd}]

# Asynchronous outputs: LEDs and the UART transmit line
set_output_delay -clock CLOCK0_50 0.0 [get_ports {LED[*] uart_txd}]
set_false_path -to [get_ports {LED[*] uart_txd}]
