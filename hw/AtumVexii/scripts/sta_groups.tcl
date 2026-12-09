# Worst setup/hold slack per path group and corner of a finished build
# (read only, the database is not changed), plus the Fmax of the system
# clock and the worst core paths.
# Usage, inside the project directory (PROJ_DIR):
#   quartus_sta -t <path>/sta_groups.tcl atum_vexii <output file>
set rev [lindex $quartus(args) 0]
set out [lindex $quartus(args) 1]
project_open $rev -revision $rev
create_timing_netlist
read_sdc
update_timing_netlist

set fh [open $out w]
proc P {s} { global fh; puts $fh $s; puts $s }

set sys {u_soc|pll|pll_outclk0}
set cmd [get_ports {DRAM_CKE DRAM_CS_N DRAM_RAS_N DRAM_CAS_N DRAM_WE_N DRAM_BA[*] DRAM_ADDR[*]}]
set dql {}
set dqh {}
for {set i 0} {$i < 16} {incr i} { lappend dql "DRAM_DQ\[$i\]" }
for {set i 16} {$i < 32} {incr i} { lappend dqh "DRAM_DQ\[$i\]" }
set dql [get_ports $dql]
set dqh [get_ports $dqh]
set dqm [get_ports {DRAM_DQM[*]}]
set oe  [get_registers {u_soc|sdram|*u_core|oe_p*}]

set groups [list \
  core      [list -from_clock $sys -to_clock $sys -from [get_registers *] -to [get_registers *]] \
  wr_cmd    [list -to_clock DRAM_CLK -to $cmd] \
  wr_dql    [list -to_clock DRAM_CLK -to $dql -from [get_registers {u_soc|sdram|*u_core|dq_p*}]] \
  wr_dqh    [list -to_clock DRAM_CLK -to $dqh -from [get_registers {u_soc|sdram|*u_core|dq_p*}]] \
  wr_dqm    [list -to_clock DRAM_CLK -to $dqm] \
  rd_dql    [list -from_clock DRAM_CLK -from $dql] \
  rd_dqh    [list -from_clock DRAM_CLK -from $dqh] \
  oe_dq     [list -from $oe -to [get_ports {DRAM_DQ[*]}]] \
]

foreach corner [get_available_operating_conditions] {
  set_operating_conditions $corner
  update_timing_netlist
  foreach {name args} $groups {
    foreach a {setup hold} {
      set r [eval report_timing -$a -npaths 1 -nworst 1 -panel_name "g_${name}_${a}" $args]
      P [format "GROUP %-8s %-5s %-24s paths %3d slack %8.3f" $name $a $corner [lindex $r 0] [lindex $r 1]]
    }
  }
  foreach a {recovery removal} {
    set r [report_timing -$a -npaths 1 -panel_name "g_${a}"]
    P [format "GROUP %-8s %-5s %-24s paths %3d slack %8.3f" async $a $corner [lindex $r 0] [lindex $r 1]]
  }
  set fm [report_clock_fmax_summary -panel_name g_fmax]
  P "FMAX $corner : $fm"
}

# worst core setup paths of the slowest corner (to file)
set slow ""
foreach corner [get_available_operating_conditions] {
  if {[string match "*Slow*100C*" $corner]} { set slow $corner; break }
}
if {$slow ne ""} {
  set_operating_conditions $slow
  update_timing_netlist
  report_timing -setup -npaths 20 -nworst 1 -detail summary -from_clock $sys -to_clock $sys \
    -file ${out}.core_setup.txt -panel_name g_core20
  report_timing -setup -npaths 3 -nworst 1 -detail path_only -from_clock $sys -to_clock $sys \
    -file ${out}.core_setup_detail.txt -panel_name g_core3
}
close $fh
delete_timing_netlist
project_close
