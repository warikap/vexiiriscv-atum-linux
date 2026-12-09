# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026 Marcin Zaremba
#------------------------------------------------------------------
# sdr_ctrl - Platform Designer component (Quartus Prime Pro 26.3)
#
# Portable SDR SDRAM controller sdr_ctrl_avalon (sdr_ctrl.v, see the
# header there for the operation, address mapping and I/O timing).
#
# Interfaces (single clock domain 'clk'):
#   clk    clock sink
#   reset  reset sink, active high, synchronous to clk
#   s1     Avalon-MM slave: word addressing, pipelined reads with
#          readdatavalid, linear bursts of 1 .. 2**(BURST_W-1) words,
#          byteenable (writes), waitrequest, at most MAX_RD_BURSTS read
#          bursts in flight (= maximumPendingReadTransactions)
#   wire   conduit to the SDRAM pins: addr, ba, cas_n, cke, cs_n, dq
#          (bidirectional), dqm, ras_n, we_n
#
# CLK_HZ (HDL parameter) is the clock rate of 'clk' as known to Platform
# Designer (clock_rate of the connected clock), or CLK_HZ_SET when that
# is not 0. Timings are given in ps (T_MRD_CK in cycles) and converted
# to cycles in the HDL.
#
# File paths are relative to the directory of this file.
#------------------------------------------------------------------
package require -exact qsys 26.3

#------------------------------------------------------------------
# Module
#------------------------------------------------------------------
set_module_property NAME                       sdr_ctrl
set_module_property DISPLAY_NAME               "SDR SDRAM controller (sdr_ctrl)"
set_module_property DESCRIPTION                "Portable SDR SDRAM controller, open row per bank, Avalon-MM slave with bursts"
set_module_property VERSION                    1.0
set_module_property GROUP                      "Memory Interfaces and Controllers"
set_module_property AUTHOR                     ""
set_module_property INTERNAL                   false
set_module_property EDITABLE                   false
set_module_property OPAQUE_ADDRESS_MAP         true
set_module_property INSTANTIATE_IN_SYSTEM_MODULE true
set_module_property REPORT_TO_TALKBACK         false
set_module_property ALLOW_GREYBOX_GENERATION   false
set_module_property REPORT_HIERARCHY           false
set_module_property ELABORATION_CALLBACK       elaborate

#------------------------------------------------------------------
# Files
#------------------------------------------------------------------
add_fileset synth QUARTUS_SYNTH "" "Synthesis"
set_fileset_property synth TOP_LEVEL sdr_ctrl_avalon
set_fileset_property synth ENABLE_RELATIVE_INCLUDE_PATHS false
set_fileset_property synth ENABLE_FILE_OVERWRITE_MODE false
add_fileset_file sdr_ctrl.v VERILOG PATH sdr_ctrl.v TOP_LEVEL_FILE

add_fileset sim_verilog SIM_VERILOG "" "Verilog simulation"
set_fileset_property sim_verilog TOP_LEVEL sdr_ctrl_avalon
set_fileset_property sim_verilog ENABLE_RELATIVE_INCLUDE_PATHS false
set_fileset_property sim_verilog ENABLE_FILE_OVERWRITE_MODE false
add_fileset_file sdr_ctrl.v VERILOG PATH sdr_ctrl.v TOP_LEVEL_FILE

#------------------------------------------------------------------
# Parameters
#------------------------------------------------------------------
# clock rate of 'clk' from the system (0 if unknown)
add_parameter CLOCK_RATE LONG 0
set_parameter_property CLOCK_RATE DISPLAY_NAME "Clock rate of clk (system)"
set_parameter_property CLOCK_RATE UNITS Hertz
set_parameter_property CLOCK_RATE SYSTEM_INFO {CLOCK_RATE clk}
set_parameter_property CLOCK_RATE HDL_PARAMETER false
set_parameter_property CLOCK_RATE VISIBLE false

add_parameter CLK_HZ_SET LONG 0
set_parameter_property CLK_HZ_SET DISPLAY_NAME "Clock frequency override (0: clock rate of clk)"
set_parameter_property CLK_HZ_SET UNITS Hertz
set_parameter_property CLK_HZ_SET ALLOWED_RANGES 0:400000000
set_parameter_property CLK_HZ_SET HDL_PARAMETER false

add_parameter CLK_HZ INTEGER 133333333
set_parameter_property CLK_HZ DISPLAY_NAME "Clock frequency used by the controller"
set_parameter_property CLK_HZ UNITS Hertz
set_parameter_property CLK_HZ DERIVED true
set_parameter_property CLK_HZ HDL_PARAMETER true

# name default range display_name (all integers, HDL parameters)
foreach {name def range disp} {
    CAS_LAT    3         2:3               "CAS latency"
    DQ_W       32        {8 16 32 64}      "Data width"
    ROW_W      13        11:14             "Row address width"
    COL_W      9         8:10              "Column address width"
    BANK_W     2         1:2               "Bank address width"
    BURST_W    5         1:8               "Avalon burstcount width"
    MAX_RD_BURSTS 8      1:16              "Read bursts in flight (maximumPendingReadTransactions)"
    T_RCD_PS   18000     1:1000000         "tRCD (ps)"
    T_RP_PS    18000     1:1000000         "tRP (ps)"
    T_RAS_PS   42000     1:1000000         "tRAS min (ps)"
    T_RC_PS    60000     1:1000000         "tRC (ps)"
    T_RRD_PS   12000     1:1000000         "tRRD (ps)"
    T_RFC_PS   80000     1:1000000         "tRFC (ps)"
    T_WR_PS    15000     1:1000000         "tWR / tDPL (ps)"
    T_MRD_CK   2         1:16              "tMRD (cycles)"
    T_REFI_PS  7800000   1000000:100000000 "Refresh interval tREFI (ps)"
    T_INIT_PS  100000000 1:1000000000      "Power-up delay (ps)"
    INIT_REFS  2         2:16              "AUTO REFRESH commands at initialisation"
    EMRS_EN    0         0:1               "Write the extended mode register"
    EMRS_VAL   0         0:8191            "Extended mode register value (A pins)"
    RD_IOREG   1         0:1               "Read capture register in the I/O cells"
} {
    add_parameter $name INTEGER $def
    set_parameter_property $name DISPLAY_NAME $disp
    set_parameter_property $name ALLOWED_RANGES $range
    set_parameter_property $name HDL_PARAMETER true
}

#------------------------------------------------------------------
# Clock / reset (static)
#------------------------------------------------------------------
add_interface clk clock end
set_interface_property clk clockRate 0
set_interface_property clk ENABLED true
add_interface_port clk clk clk Input 1

add_interface reset reset end
set_interface_property reset associatedClock clk
set_interface_property reset synchronousEdges BOTH
set_interface_property reset ENABLED true
add_interface_port reset reset reset Input 1

#------------------------------------------------------------------
# Elaboration: clock rate, widths of s1 and of the conduit
#------------------------------------------------------------------
proc elaborate {} {
    set rate [get_parameter_value CLOCK_RATE]
    set set_hz [get_parameter_value CLK_HZ_SET]
    if {$set_hz != 0} {
        set hz $set_hz
    } elseif {$rate > 0} {
        set hz $rate
    } else {
        set hz 133333333
        send_message warning "clock rate of clk unknown: CLK_HZ = $hz (set CLK_HZ_SET or the clock rate)"
    }
    if {$hz > 2147483647} {
        send_message error "clock rate $hz Hz out of range"
        set hz 133333333
    }
    set_parameter_value CLK_HZ $hz

    set dqw    [get_parameter_value DQ_W]
    set roww   [get_parameter_value ROW_W]
    set colw   [get_parameter_value COL_W]
    set bankw  [get_parameter_value BANK_W]
    set burstw [get_parameter_value BURST_W]
    set aw     [expr {$roww + $bankw + $colw}]
    set bew    [expr {$dqw / 8}]

    if {[get_parameter_value EMRS_EN] != 0 && $bankw < 2} {
        send_message error "EMRS_EN needs BANK_W >= 2"
    }

    # s1: Avalon-MM slave. Pending reads: the controller holds
    # waitrequest while MAX_RD_BURSTS read bursts are in flight, so the
    # declared maximum counts bursts (Avalon transactions), not words;
    # the slave agent sizes its FIFOs from it (Quartus Pro 26.3: response
    # FIFO MAX_RD_BURSTS + 1 entries, read data FIFO (MAX_RD_BURSTS + 1)
    # times the largest burst rounded up to a power of 2; sdr_ctrl.v
    # header, 'Pending reads').
    add_interface s1 avalon end
    set_interface_property s1 associatedClock clk
    set_interface_property s1 associatedReset reset
    set_interface_property s1 addressUnits WORDS
    set_interface_property s1 burstcountUnits WORDS
    set_interface_property s1 burstOnBurstBoundariesOnly false
    set_interface_property s1 linewrapBursts false
    set_interface_property s1 constantBurstBehavior false
    set_interface_property s1 holdTime 0
    set_interface_property s1 setupTime 0
    set_interface_property s1 readLatency 0
    set_interface_property s1 readWaitTime 1
    set_interface_property s1 writeWaitTime 0
    set_interface_property s1 maximumPendingReadTransactions [get_parameter_value MAX_RD_BURSTS]
    set_interface_property s1 maximumPendingWriteTransactions 0
    set_interface_property s1 isMemoryDevice true
    set_interface_property s1 printableDevice false
    set_interface_property s1 explicitAddressSpan 0
    set_interface_property s1 ENABLED true

    add_interface_port s1 avs_address       address       Input  $aw
    add_interface_port s1 avs_read          read          Input  1
    add_interface_port s1 avs_write         write         Input  1
    add_interface_port s1 avs_writedata     writedata     Input  $dqw
    add_interface_port s1 avs_byteenable    byteenable    Input  $bew
    add_interface_port s1 avs_burstcount    burstcount    Input  $burstw
    add_interface_port s1 avs_waitrequest   waitrequest   Output 1
    add_interface_port s1 avs_readdata      readdata      Output $dqw
    add_interface_port s1 avs_readdatavalid readdatavalid Output 1

    # wire: SDRAM pins (role = signal name without prefix)
    add_interface wire conduit end
    set_interface_property wire associatedClock clk
    set_interface_property wire associatedReset reset
    set_interface_property wire ENABLED true
    add_interface_port wire sdram_addr  addr  Output $roww
    add_interface_port wire sdram_ba    ba    Output $bankw
    add_interface_port wire sdram_cas_n cas_n Output 1
    add_interface_port wire sdram_cke   cke   Output 1
    add_interface_port wire sdram_cs_n  cs_n  Output 1
    add_interface_port wire sdram_dq    dq    Bidir  $dqw
    add_interface_port wire sdram_dqm   dqm   Output $bew
    add_interface_port wire sdram_ras_n ras_n Output 1
    add_interface_port wire sdram_we_n  we_n  Output 1
}
