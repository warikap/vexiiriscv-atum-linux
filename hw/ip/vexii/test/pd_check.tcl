#------------------------------------------------------------------
# pd_check - minimal Platform Designer test system for vexii_axi
#
# Run by 'make pd-check' (qsys-script, inside build/pd_check/), with the
# component directory hw/ip/vexii on the search path. It only checks that
# the component elaborates, connects and generates; the system is not
# meant for synthesis.
#
#   clk   altera_clock_bridge  125 MHz (exported clock input)
#   rst   altera_reset_bridge  active-low exported reset
#   cpu   vexii_axi
#   rom   intel_onchip_memory  Avalon, 4 KiB @ 0x0000_0000 (m_axi_periph)
#   uart  altera_16550_uart    Avalon  @ 0x9200_0000 (m_axi_periph),
#                              irq_sender -> cpu.irq, PD IRQ 0 = PLIC source 1
#   ram   intel_onchip_memory  Avalon, 4 KiB @ 0x8000_0000 (m_axi_mem)
#------------------------------------------------------------------
package require -exact qsys 26.3

set CLK_HZ 125000000

create_system pd_check
set_project_property DEVICE_FAMILY "Agilex 3"
set_project_property DEVICE A3CZ135BB18AE7S

# clock and reset
add_instance clk altera_clock_bridge
set_instance_parameter_value clk EXPLICIT_CLOCK_RATE $CLK_HZ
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

# core
add_instance cpu vexii_axi
add_connection clk.out_clk cpu.clock
add_connection rst.out_reset cpu.reset

# pBus: boot ROM stand-in and UART
add_instance rom intel_onchip_memory
set_instance_parameter_value rom interfaceType 0
set_instance_parameter_value rom dataWidth 32
set_instance_parameter_value rom memorySize 4096
set_instance_parameter_value rom initMemContent 0
add_connection clk.out_clk rom.clk1
add_connection rst.out_reset rom.reset1
add_connection cpu.m_axi_periph rom.s1
set_connection_parameter_value cpu.m_axi_periph/rom.s1 baseAddress 0x00000000

add_instance uart altera_16550_uart
add_connection clk.out_clk uart.clock
add_connection rst.out_reset uart.reset_sink
add_connection cpu.m_axi_periph uart.avalon_slave
set_connection_parameter_value cpu.m_axi_periph/uart.avalon_slave baseAddress 0x92000000
add_connection cpu.irq uart.irq_sender
set_connection_parameter_value cpu.irq/uart.irq_sender irqNumber 0
add_interface uart_serial conduit end
set_interface_property uart_serial EXPORT_OF uart.RS_232_Serial
add_interface uart_modem conduit end
set_interface_property uart_modem EXPORT_OF uart.RS_232_Modem

# mBus: SDRAM stand-in
add_instance ram intel_onchip_memory
set_instance_parameter_value ram interfaceType 0
set_instance_parameter_value ram dataWidth 32
set_instance_parameter_value ram memorySize 4096
set_instance_parameter_value ram initMemContent 0
add_connection clk.out_clk ram.clk1
add_connection rst.out_reset ram.reset1
add_connection cpu.m_axi_mem ram.s1
set_connection_parameter_value cpu.m_axi_mem/ram.s1 baseAddress 0x80000000

# Fail the script (non-zero exit of qsys-script) on any validation error;
# warnings are printed and left to the log.
set n_err 0
foreach m [validate_system] {
    puts "VALIDATION: $m"
    if {[string match "Error*" $m]} { incr n_err }
}
if {$n_err > 0} {
    error "pd_check: $n_err validation error(s)"
}

save_system pd_check.qsys
