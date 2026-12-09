# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026 Marcin Zaremba
#------------------------------------------------------------------
# ooc_pll - IOPLL for the out-of-context build of sdr_ctrl (qsys-script,
# run by the quartus.mk flow inside build/ooc): 50 MHz reference on
# CLOCK0_50, outclk0 = OOC_MHZ in direct mode, as the system clock of
# hw/AtumVexii/src/qsys/system.tcl, so that the clock network to the
# core and to the I/O cell registers is the one of the board design.
#   ::OOC_MHZ  output frequency in MHz (Makefile, default 166.666667)
#------------------------------------------------------------------
package require -exact qsys 26.3

if {![info exists ::OOC_MHZ]} { set ::OOC_MHZ 166.666667 }

create_system ooc_pll
set_project_property DEVICE_FAMILY "Agilex 3"
set_project_property DEVICE A3CZ135BB18AE7S

add_instance pll altera_iopll
set_instance_parameter_value pll gui_reference_clock_frequency 50.0
set_instance_parameter_value pll gui_operation_mode direct
set_instance_parameter_value pll gui_use_locked 1
set_instance_parameter_value pll gui_number_of_clocks 1
set_instance_parameter_value pll gui_output_clock_frequency0 $::OOC_MHZ
set_instance_parameter_value pll gui_ps_units0 ps
set_instance_parameter_value pll gui_phase_shift0 0.0
add_interface refclk clock sink
set_interface_property refclk EXPORT_OF pll.refclk
add_interface pll_reset reset sink
set_interface_property pll_reset EXPORT_OF pll.reset
add_interface pll_locked conduit end
set_interface_property pll_locked EXPORT_OF pll.locked
add_interface outclk clock source
set_interface_property outclk EXPORT_OF pll.outclk0

foreach m [validate_system] { puts "VALIDATION: $m" }
puts "ooc_pll: outclk0 [get_instance_parameter_value pll gui_actual_output_clock_frequency0] MHz"
save_system ooc_pll.qsys
