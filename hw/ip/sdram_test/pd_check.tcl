#------------------------------------------------------------------
# pd_check - minimal Platform Designer test system for the SDR SDRAM
# controller (altera_avalon_new_sdram_controller) on Agilex 3
#
# Run by 'make pd-check' (qsys-script, inside build/pd_check/), with
# hw/ip/vexii and hw/ip/altera_avalon_new_sdram_controller on the search
# path. It checks that the controller elaborates, connects to the AXI4
# mBus of vexii_axi and generates; the system is not meant for synthesis.
#
#   clk    altera_clock_bridge  125 MHz (exported clock input); the rate
#                               feeds the SYSTEM_INFO clock_rate of sdram
#   rst    altera_reset_bridge  active-low exported reset
#   cpu    vexii_axi
#   rom    intel_onchip_memory  Avalon, 4 KiB @ 0x0000_0000 (m_axi_periph)
#   sdram  altera_avalon_new_sdram_controller, s1 64 MiB @ 0x8000_0000
#          (m_axi_mem), conduit 'wire' exported as sdram_wire
#
# SDRAM: ISSI IS42VM32160G-6 (x32, 8K rows x 512 columns x 4 banks),
# speed grade -6 timings in ns (the IP converts them with clock_rate).
#------------------------------------------------------------------
package require -exact qsys 26.3

set CLK_HZ 125000000

create_system pd_check
set_project_property DEVICE_FAMILY "Agilex 3"
set_project_property DEVICE A3CZ135BB18AE7S

# clock and reset
add_instance clk altera_clock_bridge
set_instance_parameter_value clk EXPLICIT_CLOCK_RATE $CLK_HZ
set_instance_parameter_value clk NUM_CLOCK_OUTPUTS 1
add_interface clk clock sink
set_interface_property clk EXPORT_OF clk.in_clk

add_instance rst altera_reset_bridge
set_instance_parameter_value rst ACTIVE_LOW_RESET 1
set_instance_parameter_value rst SYNCHRONOUS_EDGES deassert
set_instance_parameter_value rst NUM_RESET_OUTPUTS 1
add_interface reset reset sink
set_interface_property reset EXPORT_OF rst.in_reset
add_connection clk.out_clk rst.clk

# core
add_instance cpu vexii_axi
add_connection clk.out_clk cpu.clock
add_connection rst.out_reset cpu.reset

# pBus: boot ROM stand-in
add_instance rom intel_onchip_memory
set_instance_parameter_value rom interfaceType 0
set_instance_parameter_value rom dataWidth 32
set_instance_parameter_value rom memorySize 4096
set_instance_parameter_value rom initMemContent 0
add_connection clk.out_clk rom.clk1
add_connection rst.out_reset rom.reset1
add_connection cpu.m_axi_periph rom.s1
set_connection_parameter_value cpu.m_axi_periph/rom.s1 baseAddress 0x00000000

# mBus: SDR SDRAM controller
add_instance sdram altera_avalon_new_sdram_controller
set_instance_parameter_value sdram model custom
set_instance_parameter_value sdram dataWidth 32
set_instance_parameter_value sdram rowWidth 13
set_instance_parameter_value sdram columnWidth 9
set_instance_parameter_value sdram numberOfBanks 4
set_instance_parameter_value sdram numberOfChipSelects 1
set_instance_parameter_value sdram casLatency 3
# t_* in ns, TMRD in clock cycles (parameter UNITS cycles)
set_instance_parameter_value sdram TRCD 18.0
set_instance_parameter_value sdram TRP 18.0
set_instance_parameter_value sdram TRFC 80.0
set_instance_parameter_value sdram TWR 15.0
set_instance_parameter_value sdram TAC 5.5
set_instance_parameter_value sdram TMRD 2
# refresh period and power-up delay in us; 7.8 (not 7.8125) keeps the
# refresh interval below 64 ms / 8K after the IP rounds it to clock cycles
# (same value as hw/AtumVexii/src/qsys/system.tcl)
set_instance_parameter_value sdram refreshPeriod 7.8
set_instance_parameter_value sdram powerUpDelay 100.0
set_instance_parameter_value sdram initRefreshCommands 2
set_instance_parameter_value sdram initNOPDelay 0.0
set_instance_parameter_value sdram registerDataIn true
set_instance_parameter_value sdram pinsSharedViaTriState false
set_instance_parameter_value sdram generateSimulationModel false
add_connection clk.out_clk sdram.clk
add_connection rst.out_reset sdram.reset
add_connection cpu.m_axi_mem sdram.s1
set_connection_parameter_value cpu.m_axi_mem/sdram.s1 baseAddress 0x80000000
add_interface sdram_wire conduit end
set_interface_property sdram_wire EXPORT_OF sdram.wire

# Fail the script (non-zero exit of qsys-script) on any validation error;
# warnings are printed and left to the log.
set n_err 0
foreach m [validate_system] {
    puts "VALIDATION: $m"
    if {[string match "Error*" $m]} { incr n_err }
}
if {$n_err > 0} {
    error "pd_check: $n_err validation error(s)"
}

save_system pd_check.qsys
