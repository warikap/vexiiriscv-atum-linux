# Utilization and timing of a finished build (read only: the compilation
# database and the reports are not changed). Quartus counterpart of the
# reference tools/util_report.tcl (Vivado: report_utilization
# -hierarchical + report_timing_summary on the routed checkpoint).
#
# Usage, inside the project directory (PROJ_DIR), after 'make sta':
#   quartus_sta -t <path>/util_report.tcl <revision> <out dir> <design label>
# or 'make util-report' (see ../Makefile).
#
# Writes to <out dir>:
#   resources.csv  one row per scope (whole design, CPU core in context,
#                  vexii_axi, SDRAM controller, mailbox + SDM fabric,
#                  interconnect, UART, boot ROM): ALMs, ALUTs, registers,
#                  MLAB bits, M20K, DSP, pins, slack, Fmax
#   timing.csv     worst setup/hold slack per clock over all corners and
#                  the Fmax summary, plus recomputed groups (system clock
#                  register to register, paths from or to the CPU core)
#
# Sources:
#   - Fitter panels of the stored report: 'Fitter Resource Utilization by
#     Entity' (ALMs needed, combinational ALUTs, dedicated logic registers,
#     I/O registers, block memory bits, M20K, DSP needed, pins), 'Fitter
#     RAM Summary' (MLAB logical bits and MLAB count per hierarchy),
#     'Fitter Resource Usage Summary' (design totals);
#   - Timing Analyzer panels of the stored report (Setup/Hold/Fmax
#     Summary, all corners) and a fresh timing netlist for the groups.

set rev   [lindex $quartus(args) 0]
set odir  [lindex $quartus(args) 1]
set label [lindex $quartus(args) 2]
if {$rev eq "" || $odir eq ""} {
  puts "usage: quartus_sta -t util_report.tcl <revision> <out dir> <design label>"
  qexit -error
}
file mkdir $odir

load_package report
project_open $rev -revision $rev
load_report

# ---------------------------------------------------------------- scopes
# name, hierarchy roots (full hierarchy names of the entity table; several
# roots are summed), description. "|" is the top level.
set core_root {u_soc|cpu|cpu|u_core|vexiis_0_logic_core}
set scopes [list \
  design          [list |] \
      "whole design (top level atum_vexii)" \
  core-in-context [list $core_root] \
      "VexiiRiscv entity only (no CLINT/PLIC, no TileLink/AXI bridges)" \
  vexii_axi       [list u_soc|cpu|cpu] \
      "whole vexii_axi wrapper: SocGen netlist VexiiAtum (core + CLINT + PLIC + bus bridges)" \
  sdram           [list u_soc|sdram] \
      "SDR SDRAM controller (sdr_ctrl: core u_core + Avalon wrapper)" \
  mailbox         [list u_soc|mbox auto_fab_0] \
      "SDM mailbox client + auto SLD/SDM fabric (auto_fab_0)" \
  interconnect    [list u_soc|mm_interconnect_0 u_soc|mm_interconnect_1] \
      "Platform Designer interconnect (memory + peripheral)" \
  uart            [list u_soc|uart] \
      "altera_16550_uart" \
  bootrom         [list u_soc|rom] \
      "boot ROM (on-chip memory)" \
]

# ------------------------------------------------- entity table (fitter)
proc panel_id {name} {
  set id [get_report_panel_id $name]
  if {$id == -1} {
    puts "ERROR: report panel '$name' not found"
    qexit -error
  }
  return $id
}

# total of a "total (self)" cell
proc tot {v} {
  set v [string trim [lindex [split $v "("] 0]]
  regsub -all {,} $v {} v
  if {$v eq ""} { return 0 }
  return $v
}

set id [panel_id "Fitter||Place Stage||Fitter Resource Utilization by Entity"]
set hdr [get_report_panel_row -id $id -row 0]
set cols {
  alm   "ALMs needed*"
  mlab_alm "ALMs used for memory"
  alut  "Combinational ALUTs"
  ff    "Dedicated Logic Registers"
  io_ff "I/O Registers"
  bits  "Block Memory Bits"
  m20k  "M20Ks"
  dsp   "DSP Blocks needed*"
  pins  "Pins"
  full  "Full Hierarchy Name"
}
foreach {k pat} $cols {
  set ci($k) -1
  for {set c 0} {$c < [llength $hdr]} {incr c} {
    if {[string match $pat [lindex $hdr $c]]} { set ci($k) $c; break }
  }
  if {$ci($k) < 0} {
    puts "ERROR: column '$pat' not found in the entity table"
    qexit -error
  }
}
set nrows [get_number_of_rows -id $id]
for {set r 1} {$r < $nrows} {incr r} {
  set row [get_report_panel_row -id $id -row $r]
  set full [string trim [lindex $row $ci(full)]]
  # top level: "|"; others: "a|b|c"
  foreach k {alm mlab_alm alut ff io_ff bits m20k dsp pins} {
    set ent($full,$k) [tot [lindex $row $ci($k)]]
  }
  set ent($full) 1
}

# ------------------------------------------------- RAM summary (fitter)
set id [panel_id "Fitter||Place Stage||Fitter RAM Summary"]
set hdr [get_report_panel_row -id $id -row 0]
set rn [lsearch -exact $hdr "Name"]
set rt [lsearch -exact $hdr "Type"]
set rs [lsearch -exact $hdr "Logical Size"]
set rm [lsearch -exact $hdr "MLABs"]
set rams {}
for {set r 1} {$r < [get_number_of_rows -id $id]} {incr r} {
  set row [get_report_panel_row -id $id -row $r]
  lappend rams [list [string trim [lindex $row $rn]] [lindex $row $rt] \
                     [tot [lindex $row $rs]] [tot [lindex $row $rm]]]
}

proc under {name root} {
  if {$root eq "|"} { return 1 }
  return [expr {$name eq $root || [string match "${root}|*" $name]}]
}

# --------------------------------------------- design totals (fitter)
set id [panel_id "Fitter||Place Stage||Fitter Resource Usage Summary"]
for {set r 1} {$r < [get_number_of_rows -id $id]} {incr r} {
  set row [get_report_panel_row -id $id -row $r]
  set summ([string trim [lindex $row 0]]) [string trim [lindex $row 1]]
}
set key {Logic utilization (ALMs needed / total ALMs on device)}
set dev_alm [lindex [split $summ($key) "/"] 1]
regsub -all {[ ,]} $dev_alm {} dev_alm
set key {I/O pins}
set io_pins [lindex [split $summ($key) "/"] 0]
regsub -all {[ ,]} $io_pins {} io_pins

# ---------------------------------------- stored timing summary panels
proc panel_rows {name} {
  set id [get_report_panel_id $name]
  if {$id == -1} { return {} }
  set out {}
  for {set r 1} {$r < [get_number_of_rows -id $id]} {incr r} {
    lappend out [get_report_panel_row -id $id -row $r]
  }
  return $out
}
foreach row [panel_rows "Timing Analyzer||Setup Summary"] {
  set su([lindex $row 0]) [list [lindex $row 1] [lindex $row 4]]
}
foreach row [panel_rows "Timing Analyzer||Hold Summary"] {
  set ho([lindex $row 0]) [list [lindex $row 1] [lindex $row 4]]
}
foreach row [panel_rows "Timing Analyzer||Fmax Summary"] {
  set fm([lindex $row 2]) [list [lindex [lindex $row 0] 0] [lindex [lindex $row 1] 0]]
}
unload_report

# ----------------------------------------- recomputed timing groups
create_timing_netlist
read_sdc
update_timing_netlist

set sys {u_soc|pll|pll_outclk0}
set sys_period [get_clock_info -period [get_clocks $sys]]
set clk_period {}
foreach_in_collection c [get_clocks *] {
  dict set clk_period [get_clock_info -name $c] [get_clock_info -period $c]
}
set sys_hz [expr {round(1.0e9 / $sys_period)}]

set core_keep [get_keepers "${core_root}|*"]
set ncore [get_collection_size $core_keep]
puts "core keepers: $ncore"
if {$ncore == 0} {
  puts "ERROR: no keepers under $core_root"
  qexit -error
}
set regs [get_registers *]

# group name -> report_timing arguments (one or more alternatives, the
# worst slack over the alternatives is kept)
set groups [list \
  sys_reg2reg [list [list -from_clock $sys -to_clock $sys -from $regs -to $regs]] \
  core_from_to [list [list -from $core_keep] [list -to $core_keep]] \
]
foreach {g alts} $groups {
  foreach a {setup hold} { set gs($g,$a) [list "" ""] }
}
foreach corner [get_available_operating_conditions] {
  set_operating_conditions $corner
  update_timing_netlist
  foreach {g alts} $groups {
    foreach a {setup hold} {
      foreach alt $alts {
        set r [eval report_timing -$a -npaths 1 -nworst 1 $alt]
        if {[lindex $r 0] == 0} { continue }
        set s [lindex $r 1]
        set old [lindex $gs($g,$a) 0]
        if {$old eq "" || $s < $old} { set gs($g,$a) [list $s $corner] }
      }
    }
  }
}
delete_timing_netlist
project_close

proc fmt3 {v} { if {$v eq ""} { return "" }; return [format %.3f $v] }
proc fmax_of {period slack} {
  if {$slack eq ""} { return "" }
  return [format %.2f [expr {1000.0 / ($period - $slack)}]]
}
proc csvq {s} {
  if {[string first "," $s] >= 0 || [string first "\"" $s] >= 0} {
    return "\"[string map {\" \"\"} $s]\""
  }
  return $s
}

# ------------------------------------------------------- timing.csv
set fh [open [file join $odir timing.csv] w]
puts $fh "item,clock,period_ns,setup_slack_ns,setup_corner,hold_slack_ns,hold_corner,fmax_mhz,restricted_fmax_mhz,source"
foreach c [lsort [dict keys $clk_period]] {
  if {![info exists su($c)] && ![info exists ho($c)]} { continue }
  set s [list "" ""]; set h [list "" ""]; set f [list "" ""]
  if {[info exists su($c)]} { set s $su($c) }
  if {[info exists ho($c)]} { set h $ho($c) }
  if {[info exists fm($c)]} { set f $fm($c) }
  puts $fh [join [list clock [csvq $c] [fmt3 [dict get $clk_period $c]] \
    [lindex $s 0] [csvq [lindex $s 1]] [lindex $h 0] [csvq [lindex $h 1]] \
    [lindex $f 0] [lindex $f 1] [csvq "stored Timing Analyzer summary, all corners"]] ,]
}
foreach {g alts} $groups {
  set s $gs($g,setup)
  set h $gs($g,hold)
  puts $fh [join [list $g [csvq $sys] [fmt3 $sys_period] \
    [fmt3 [lindex $s 0]] [csvq [lindex $s 1]] [fmt3 [lindex $h 0]] [csvq [lindex $h 1]] \
    [fmax_of $sys_period [lindex $s 0]] "" [csvq "recomputed, all corners; fmax = 1/(T - WNS)"]] ,]
}
close $fh

# ---------------------------------------------------- resources.csv
set sys_wns [lindex $su($sys) 0]
set sys_whs [lindex $ho($sys) 0]
set sys_fmax [lindex $fm($sys) 1]

set fh [open [file join $odir resources.csv] w]
puts $fh "board,core,config,design,scope,instance,cpu_hz,alm,alut,ff,io_ff,mlab_bits,mlabs,mlab_alm,m20k,block_mem_bits,dsp,pins,wns_ns,whs_ns,fmax_mhz,note"
foreach {scope roots desc} $scopes {
  foreach k {alm mlab_alm alut ff io_ff bits m20k dsp pins} { set v($k) 0 }
  foreach root $roots {
    if {![info exists ent($root)]} {
      puts "ERROR: hierarchy '$root' not found in the entity table"
      qexit -error
    }
    foreach k {alm mlab_alm alut ff io_ff bits m20k dsp pins} {
      set v($k) [expr {$v($k) + $ent($root,$k)}]
    }
  }
  set mbits 0
  set mlabs 0
  foreach ram $rams {
    lassign $ram n t s m
    if {$t ne "MLAB"} { continue }
    foreach root $roots {
      if {[under $n $root]} { incr mbits $s; set mlabs [expr {$mlabs + $m}]; break }
    }
  }
  set wns ""; set whs ""; set fmax ""; set pins ""
  set note $desc
  switch -- $scope {
    design {
      set wns $sys_wns; set whs $sys_whs; set fmax $sys_fmax; set pins $io_pins
      append note "; ALM of $dev_alm on the device (Agilex 3 ALM: not comparable with 7-series LUT, see README)"
      append note "; WNS/WHS: worst over all corners on the system clock (DRAM_CLK I/O paths included); Fmax: restricted Fmax of the system clock"
    }
    core-in-context {
      set wns [fmt3 [lindex $gs(core_from_to,setup) 0]]
      set whs [fmt3 [lindex $gs(core_from_to,hold) 0]]
      set fmax [fmax_of $sys_period $wns]
      append note "; WNS/WHS: worst path from or to the core, all corners; fmax = 1/(T - WNS)"
    }
  }
  puts $fh [join [list atum-a3-nano vexiiriscv E2 [csvq $label] $scope [csvq [join $roots " + "]] \
    $sys_hz [format %.1f $v(alm)] $v(alut) $v(ff) $v(io_ff) $mbits [format %g $mlabs] \
    [format %.1f $v(mlab_alm)] [format %g $v(m20k)] $v(bits) [format %g $v(dsp)] $pins \
    $wns $whs $fmax [csvq $note]] ,]
}
close $fh
puts "written: [file join $odir resources.csv] [file join $odir timing.csv]"
