# Blinky pin assignments, Terasic Atum A3 Nano (facts from the Terasic user manual
# and the golden_top reference design)

# 50 MHz clock, 1.2 V bank
set_location_assignment PIN_K43 -to CLOCK0_50
set_instance_assignment -name IO_STANDARD "1.2-V" -to CLOCK0_50

# push button KEY0 (active low), 3.3 V
set_location_assignment PIN_E2 -to KEY[0]
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to KEY[0]

# user LEDs (active low), 3.3 V
set_location_assignment PIN_AG2 -to LED[0]
set_location_assignment PIN_AM6 -to LED[1]
set_location_assignment PIN_AF1 -to LED[2]
set_location_assignment PIN_AF2 -to LED[3]
for {set i 0} {$i < 4} {incr i} {
    set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to LED[$i]
}
