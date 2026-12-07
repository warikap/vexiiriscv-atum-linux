# Create a throw-away Quartus project for the generated SDRAM controller
# alone (top: pd_check_sdram, the PD IP wrapper). Run by 'make syn-sdram'
# with quartus_sh -t, inside build/syn_sdram/.
#   argv: <family> <part> <verilog file> [<verilog file> ...]
package require ::quartus::project

set family [lindex $argv 0]
set part   [lindex $argv 1]
set files  [lrange $argv 2 end]

project_new -overwrite -family $family -part $part syn_sdram
set_global_assignment -name TOP_LEVEL_ENTITY pd_check_sdram
foreach f $files {
    set_global_assignment -name VERILOG_FILE $f
}
# No pin assignments: every top-level port becomes a virtual pin
set_instance_assignment -name VIRTUAL_PIN ON -to *
project_close
