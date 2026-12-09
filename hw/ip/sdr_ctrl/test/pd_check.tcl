# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026 Marcin Zaremba
#------------------------------------------------------------------
# pd_check - minimal Platform Designer system for the sdr_ctrl
# component (run by 'make pd-check' with qsys-script, inside
# build/pd_check/, hw/ip/sdr_ctrl on the search path).
#
#   clk    altera_clock_bridge 166.67 MHz (exported clock input); its
#          rate reaches sdr_ctrl through SYSTEM_INFO CLOCK_RATE
#   rst    altera_reset_bridge (exported reset input)
#   sdrc   sdr_ctrl, s1 and the conduit 'wire' exported
#
# Prints the elaborated parameters (lines 'PARAM ...') and the
# validation messages ('VALIDATION ...'); fails on a validation error.
#------------------------------------------------------------------
package require -exact qsys 26.3

set CLK_HZ 166666667

create_system pd_check
set_project_property DEVICE_FAMILY "Agilex 3"
set_project_property DEVICE A3CZ135BB18AE7S

add_instance clk altera_clock_bridge
set_instance_parameter_value clk EXPLICIT_CLOCK_RATE $CLK_HZ
set_instance_parameter_value clk NUM_CLOCK_OUTPUTS 1
add_interface clk clock sink
set_interface_property clk EXPORT_OF clk.in_clk

add_instance rst altera_reset_bridge
set_instance_parameter_value rst ACTIVE_LOW_RESET 0
set_instance_parameter_value rst SYNCHRONOUS_EDGES deassert
set_instance_parameter_value rst NUM_RESET_OUTPUTS 1
add_interface reset reset sink
set_interface_property reset EXPORT_OF rst.in_reset
add_connection clk.out_clk rst.clk

add_instance sdrc sdr_ctrl
set_instance_parameter_value sdrc CAS_LAT 3
add_connection clk.out_clk sdrc.clk
add_connection rst.out_reset sdrc.reset
add_interface s1 avalon slave
set_interface_property s1 EXPORT_OF sdrc.s1
add_interface sdram_wire conduit end
set_interface_property sdram_wire EXPORT_OF sdrc.wire

set n_err 0
foreach m [validate_system] {
    puts "VALIDATION: $m"
    if {[string match "Error*" $m]} { incr n_err }
}

foreach p [get_instance_parameters sdrc] {
    puts "PARAM $p = [get_instance_parameter_value sdrc $p]"
}
foreach i [get_instance_interfaces sdrc] {
    foreach port [get_instance_interface_ports sdrc $i] {
        puts "PARAM port $i.$port width [get_instance_port_property sdrc $port WIDTH]"
    }
}
# (get_instance_interface_property fails on integer properties in 26.3;
#  maximumPendingReadTransactions is read from the saved .qsys by the Makefile)

if {$n_err > 0} {
    error "pd_check: $n_err validation error(s)"
}
save_system pd_check.qsys
