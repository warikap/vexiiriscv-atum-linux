# Pin assignments of the VexiiRiscv SoC (v1) on the Terasic Atum A3 Nano
# (A3CZ135BB18AE7S). Locations and I/O standards: Terasic user manual and the
# golden_top reference design (Atum A3 Nano CD v1.0.2).
#
# Drive strength, slew rate and termination: the Terasic reference designs set
# none of them, so the Quartus defaults apply (also for the SDRAM pins); tune them
# here only together with sdram.sdc.

# ---------------------------------------------------------------------------
# Clock: 50 MHz board oscillator (LMK3C0105), 1.2 V bank
# ---------------------------------------------------------------------------
set_location_assignment PIN_K43 -to CLOCK0_50
set_instance_assignment -name IO_STANDARD "1.2-V" -to CLOCK0_50

# ---------------------------------------------------------------------------
# Push buttons KEY[1:0] (active low), 3.3 V
# KEY[0]: SoC reset, KEY[1]: PIO input
# ---------------------------------------------------------------------------
set_location_assignment PIN_E2 -to KEY[0]
set_location_assignment PIN_K3 -to KEY[1]
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to KEY[0]
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to KEY[1]

# ---------------------------------------------------------------------------
# Slide switches SW[1:0], 1.2 V bank
# ---------------------------------------------------------------------------
set_location_assignment PIN_A19 -to SW[0]
set_location_assignment PIN_B24 -to SW[1]
set_instance_assignment -name IO_STANDARD "1.2-V" -to SW[0]
set_instance_assignment -name IO_STANDARD "1.2-V" -to SW[1]

# ---------------------------------------------------------------------------
# User LEDs LED[3:0] (active low), 3.3 V
# ---------------------------------------------------------------------------
set_location_assignment PIN_AG2 -to LED[0]
set_location_assignment PIN_AM6 -to LED[1]
set_location_assignment PIN_AF1 -to LED[2]
set_location_assignment PIN_AF2 -to LED[3]
for {set i 0} {$i < 4} {incr i} {
    set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to LED[$i]
}

# ---------------------------------------------------------------------------
# Console UART through the FT2232H of the on-board USB-Blaster III, 3.3 V.
# The board net names are from the FPGA side (as in the Terasic golden_top.v):
#   FPGA_UART_TX (PIN_T6) is an FPGA output (read by the FT2232) -> uart_txd
#   FPGA_UART_RX (PIN_L1) is an FPGA input (driven by the FT2232) -> uart_rxd
# The user manual (section 4.4) states the opposite and is wrong: verified on
# the board in E0.6 (Terasic UART echo demo and the uart_dir test).
# ---------------------------------------------------------------------------
set_location_assignment PIN_T6 -to uart_txd
set_location_assignment PIN_L1 -to uart_rxd
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to uart_rxd
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to uart_txd

# ---------------------------------------------------------------------------
# SDR SDRAM ISSI IS42VM32160G-6BLI (x32, 64 MB), 1.8-V LVCMOS
# ---------------------------------------------------------------------------
set_location_assignment PIN_BK32 -to DRAM_CLK
set_location_assignment PIN_BK40 -to DRAM_CKE
set_location_assignment PIN_BN34 -to DRAM_CS_N
set_location_assignment PIN_BM31 -to DRAM_RAS_N
set_location_assignment PIN_BH40 -to DRAM_CAS_N
set_location_assignment PIN_BM34 -to DRAM_WE_N

set_location_assignment PIN_BH43 -to DRAM_BA[0]
set_location_assignment PIN_BM29 -to DRAM_BA[1]

set dram_addr_pins {
    BN26 BH27 BM26 BH21 BH26 BH18 BK18 BH32 BM24 BH35 BN27 BN29 BK26
}
set i 0
foreach p $dram_addr_pins {
    set_location_assignment PIN_$p -to DRAM_ADDR[$i]
    incr i
}

set dram_dqm_pins {BE6 BM19 BJ2 BM14}
set i 0
foreach p $dram_dqm_pins {
    set_location_assignment PIN_$p -to DRAM_DQM[$i]
    incr i
}

set dram_dq_pins {
    BM50 BM51 BN47 BM47 BL51 BH50 BK50 BH46
    BM37 BN37 BM42 BN42 BM44 BN45 BN39 BM45
    BG2  BA2  BC2  BJ1  BE4  BG1  BC1  BD1
    BN5  BM9  BM8  BN11 BN8  BN14 BM11 BN16
}
set i 0
foreach p $dram_dq_pins {
    set_location_assignment PIN_$p -to DRAM_DQ[$i]
    incr i
}

foreach s {DRAM_CLK DRAM_CKE DRAM_CS_N DRAM_RAS_N DRAM_CAS_N DRAM_WE_N} {
    set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to $s
}
for {set i 0} {$i < 2} {incr i} {
    set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to DRAM_BA[$i]
}
for {set i 0} {$i < 13} {incr i} {
    set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to DRAM_ADDR[$i]
}
for {set i 0} {$i < 4} {incr i} {
    set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to DRAM_DQM[$i]
}
for {set i 0} {$i < 32} {incr i} {
    set_instance_assignment -name IO_STANDARD "1.8-V LVCMOS" -to DRAM_DQ[$i]
}
