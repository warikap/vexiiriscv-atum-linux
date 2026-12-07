# Blinky timing constraints

# 50 MHz board oscillator (LMK3C0105), pin K43
create_clock -name clk50 -period 20.000 [get_ports {CLOCK0_50}]

# push button and LEDs: asynchronous to any clock; the zero I/O delays only
# mark the ports as constrained (Design Assistant), the paths are false paths
set_input_delay -clock clk50 0.0 [get_ports {KEY[*]}]
set_output_delay -clock clk50 0.0 [get_ports {LED[*]}]
set_false_path -from [get_ports {KEY[*]}]
set_false_path -to [get_ports {LED[*]}]

# the Reset Release IP constrains its SDM-side register in its own SDC
