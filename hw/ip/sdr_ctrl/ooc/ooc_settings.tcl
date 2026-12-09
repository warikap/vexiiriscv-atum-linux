# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026 Marcin Zaremba
# Out-of-context settings for sdr_ctrl_ooc: Avalon side and reset as
# virtual pins (no I/O buffers), SDRAM and clock pins from pins.tcl.
foreach p {reset avs_address[*] avs_read avs_write avs_writedata[*] avs_byteenable[*]
           avs_burstcount[*] avs_waitrequest avs_readdata[*] avs_readdatavalid} {
    set_instance_assignment -name VIRTUAL_PIN ON -to $p
}

# read capture register placement (sdr_ctrl RD_IOREG), from the Makefile
if {[info exists ::env(OOC_RD_IOREG)]} {
    set_parameter -name RD_IOREG $::env(OOC_RD_IOREG)
}
