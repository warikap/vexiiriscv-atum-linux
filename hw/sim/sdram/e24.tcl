#------------------------------------------------------------------
# e24 - Platform Designer simulation system for E2.4 (run by
# hw/sim/sdram/Makefile with qsys-script inside the build directory)
#
#   clk    altera_clock_bridge  125 MHz (clock_rate of the controller,
#                               replaced with SYS_HZ by the Makefile)
#   rst    altera_reset_bridge  active-low exported reset
#   axi    axi_tb_port          AXI4 master with the m_axi_mem
#                               properties of vexii_axi; conduit 'tb'
#                               exported for the testbench
#   sdram  sdr_ctrl (hw/ip/sdr_ctrl), s1 64 MiB @ 0x8000_0000; all
#          'sdram' parameters are taken verbatim from the board system
#          hw/AtumVexii/src/qsys/system.tcl (sdram_params.tcl, extracted
#          by the Makefile)
#------------------------------------------------------------------
package require -exact qsys 26.3

create_system e24
set_project_property DEVICE_FAMILY "Agilex 3"
set_project_property DEVICE A3CZ135BB18AE7S

add_instance clk altera_clock_bridge
set_instance_parameter_value clk EXPLICIT_CLOCK_RATE 125000000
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

add_instance axi axi_tb_port
add_connection clk.out_clk axi.clock
add_connection rst.out_reset axi.reset
add_interface tb conduit end
set_interface_property tb EXPORT_OF axi.tb

add_instance sdram sdr_ctrl
source sdram_params.tcl
add_connection clk.out_clk sdram.clk
add_connection rst.out_reset sdram.reset
add_connection axi.m_axi sdram.s1
set_connection_parameter_value axi.m_axi/sdram.s1 baseAddress 0x80000000
add_interface sdram_wire conduit end
set_interface_property sdram_wire EXPORT_OF sdram.wire

set n_err 0
foreach m [validate_system] {
    puts "VALIDATION: $m"
    if {[string match "Error*" $m]} { incr n_err }
}
if {$n_err > 0} {
    error "e24: $n_err validation error(s)"
}
save_system e24.qsys
