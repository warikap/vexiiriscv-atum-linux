#------------------------------------------------------------------
# axi_tb_port - simulation-only Platform Designer component: AXI4
# master m_axi with the interface properties of vexii_axi m_axi_mem
# (hw/ip/vexii/vexii_axi_hw.tcl), wired to the exported conduit 'tb'.
#------------------------------------------------------------------
package require -exact qsys 26.3

set_module_property NAME axi_tb_port
set_module_property VERSION 1.0
set_module_property DISPLAY_NAME "AXI4 testbench master port"
set_module_property GROUP "Testbench"
set_module_property INTERNAL true
set_module_property EDITABLE false

add_fileset synth QUARTUS_SYNTH "" "Synthesis"
set_fileset_property synth TOP_LEVEL axi_tb_port
add_fileset_file axi_tb_port.v VERILOG PATH axi_tb_port.v
add_fileset sim_verilog SIM_VERILOG "" "Verilog simulation"
set_fileset_property sim_verilog TOP_LEVEL axi_tb_port
add_fileset_file axi_tb_port.v VERILOG PATH axi_tb_port.v

add_interface clock clock end
set_interface_property clock clockRate 0
add_interface_port clock aclk clk Input 1

add_interface reset reset end
set_interface_property reset associatedClock clock
set_interface_property reset synchronousEdges DEASSERT
add_interface_port reset aresetn reset_n Input 1

add_interface m_axi axi4 start
set_interface_property m_axi associatedClock clock
set_interface_property m_axi associatedReset reset
set_interface_property m_axi readIssuingCapability 4
set_interface_property m_axi writeIssuingCapability 4
set_interface_property m_axi combinedIssuingCapability 4
set_interface_property m_axi maximumBurstLength 16

foreach {port dir width} {
    awid Output 4 awaddr Output 32 awlen Output 8 awsize Output 3 awburst Output 2
    awlock Output 1 awcache Output 4 awprot Output 3 awqos Output 4 awregion Output 4
    awvalid Output 1 awready Input 1
    wdata Output 32 wstrb Output 4 wlast Output 1 wvalid Output 1 wready Input 1
    bid Input 4 bresp Input 2 bvalid Input 1 bready Output 1
    arid Output 4 araddr Output 32 arlen Output 8 arsize Output 3 arburst Output 2
    arlock Output 1 arcache Output 4 arprot Output 3 arqos Output 4 arregion Output 4
    arvalid Output 1 arready Input 1
    rid Input 4 rdata Input 32 rresp Input 2 rlast Input 1 rvalid Input 1 rready Output 1
} {
    add_interface_port m_axi m_axi_$port $port $dir $width
}

add_interface tb conduit end
set_interface_property tb associatedClock clock
foreach {port dir width} {
    awid Input 4 awaddr Input 32 awlen Input 8 awsize Input 3 awburst Input 2
    awvalid Input 1 awready Output 1
    wdata Input 32 wstrb Input 4 wlast Input 1 wvalid Input 1 wready Output 1
    bid Output 4 bresp Output 2 bvalid Output 1 bready Input 1
    arid Input 4 araddr Input 32 arlen Input 8 arsize Input 3 arburst Input 2
    arvalid Input 1 arready Output 1
    rid Output 4 rdata Output 32 rresp Output 2 rlast Output 1 rvalid Output 1 rready Input 1
} {
    add_interface_port tb tb_$port $port $dir $width
}
