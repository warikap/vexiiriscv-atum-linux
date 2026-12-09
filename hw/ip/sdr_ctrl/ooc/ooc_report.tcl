# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026 Marcin Zaremba
# Timing summary of the out-of-context build of sdr_ctrl (run by 'make
# ooc-report' with quartus_sta -t, inside the OOC project directory).
# Per operating condition: worst setup / hold slack and Fmax of the
# system clock (IOPLL outclk0), for
#   all     every register to register path of the clock;
#   core    paths starting at a register of the controller, without
#           those from the I/O input capture register (RD_IOREG = 1),
#           i.e. the internal logic of the controller.
# The SDRAM pins carry no I/O delays here (unconstrained). Lines start
# with "OOC" (printed by the Makefile).
package require ::quartus::sta

set rev [lindex $argv 0]
project_open $rev -revision $rev
create_timing_netlist
read_sdc
update_timing_netlist

set clk [get_clocks {*outclk0}]
set clk_name [get_clock_info -name $clk]
set period [get_clock_info -period $clk]
set cap [get_registers -nowarn {*u_core|g_cap_io.cap*}]

set ctl [get_registers {u_sdrc|*}]
if {[get_collection_size $cap] > 0} {
    set ctl [remove_from_collection $ctl $cap]
}

proc fmax_of {period slack} {
    return [format "%.1f" [expr {1000.0 / ($period - $slack)}]]
}

foreach oc [get_available_operating_conditions] {
    set_operating_conditions $oc
    update_timing_netlist
    set s [lindex [report_timing -setup -to_clock $clk -npaths 1 -detail summary -panel_name "ooc setup $oc"] 1]
    set h [lindex [report_timing -hold  -to_clock $clk -npaths 1 -detail summary -panel_name "ooc hold $oc"] 1]
    set sc [lindex [report_timing -setup -to_clock $clk -npaths 1 -detail summary \
                        -from $ctl -panel_name "ooc core setup $oc"] 1]
    puts [format "OOC %-22s all: WNS %6.3f ns (Fmax %s MHz) WHS %6.3f ns | core: WNS %6.3f ns (Fmax %s MHz)" \
              $oc $s [fmax_of $period $s] $h $sc [fmax_of $period $sc]]
}
puts [format "OOC clock %s, period %.3f ns (%.2f MHz)" $clk_name $period [expr {1000.0 / $period}]]
delete_timing_netlist
project_close
