#------------------------------------------------------------------
# atum_soc - Platform Designer system of the VexiiRiscv SoC on the
# Terasic Atum A3 Nano (Agilex 3, A3CZ135BB18AE7S)
#
# Run by qsys-script inside the Quartus project directory (QSYS_TCL in
# ../../Makefile, see ../../../common/quartus.mk); writes atum_soc.qsys.
# Settings come from ../../Makefile as Tcl globals (QSYS_VARS, see env_or):
#   SYS_HZ         system clock in Hz (default 133333333; 125000000 is
#                  the fallback, see ../../Makefile)
#   DRAM_PHASE_PS  phase of the DRAM_CLK PLL output against the system
#                  clock in ps, negative = DRAM_CLK earlier (default -6950,
#                  see ../constr/sdram.sdc)
#   BOOTROM_INIT   boot ROM init file name, relative to the project
#                  directory (default bootrom.hex)
#
# Single clock domain: every component runs on the IOPLL outclk0
# (SYS_HZ, 0 deg). outclk1 (same frequency, DRAM_PHASE_PS) is exported
# and only clocks the DDIO output register (dram_clk_out, altera_gpio)
# that forwards the clock to the DRAM_CLK pin; the GPIO clock and data
# inputs are conduits, so the wiring is in the top level
# (../rtl/atum_vexii.v).
#
#   pll       altera_iopll           refclk CLOCK0_50 (50 MHz), outclk0
#                                    system clock, outclk1 DRAM_CLK
#   clk       altera_clock_bridge    system clock fan-out, out_clk_1
#                                    exported (top level logic)
#   rst       altera_reset_bridge    active-low reset from the top level
#                                    (KEY[0], PLL locked, Reset Release,
#                                    soft reset), synchronous release
#   rr        altera_s10_user_rst_clkgate  Reset Release IP (ninit_done)
#   cpu       vexii_axi              VexiiRiscv SoC netlist
#   rom       intel_onchip_memory    32 KiB @ 0x0000_0000 (pBus), writable
#                                    (the boot ROM keeps .bss and its stack
#                                    there), initialised from BOOTROM_INIT
#   uart      altera_16550_uart      @ 0x9200_0000 (pBus), FIFO on,
#                                    PD IRQ 0 = PLIC source 1
#   pio_in    altera_avalon_pio      @ 0x9400_0000, 3 inputs
#                                    {KEY[1], SW[1:0]}
#   pio_out   altera_avalon_pio      @ 0x9401_0000, 4 outputs
#                                    {soft reset, LED[3:1]}
#   mbox      intel_mailbox_client   @ 0x9600_0000 (64 B window, 64 KiB
#                                    reserved in the map), SDM mailbox
#                                    (configuration QSPI flash access),
#                                    PD IRQ 2 = PLIC source 3
#   sdram     sdr_ctrl               SDR SDRAM controller
#                                    (../../../ip/sdr_ctrl, bursts of up
#                                    to 16 words), 64 MiB @ 0x8000_0000
#                                    (mBus AXI4 -> Avalon), conduit
#                                    'wire' exported as 'sdram'
#   dram_clk_out altera_gpio         1-bit DDIO output for DRAM_CLK
#------------------------------------------------------------------
package require -exact qsys 26.3

# A setting comes from a Tcl global of the same name, set before this
# script by 'qsys-script --cmd' (QSYS_VARS in ../../../common/quartus.mk);
# the environment is only a fallback: the Tcl interpreter of qsys-script
# exposes just a few environment variables (HOME, USER, QUARTUS_ROOTDIR,
# ...) in ::env, so an exported make variable never arrives there.
proc env_or {name default} {
    if {[info exists ::$name] && [string length [set ::$name]] > 0} {
        return [set ::$name]
    }
    if {[info exists ::env($name)] && [string length $::env($name)] > 0} {
        return $::env($name)
    }
    return $default
}

set SYS_HZ        [env_or SYS_HZ 133333333]
set DRAM_PHASE_PS [env_or DRAM_PHASE_PS -6950]
set BOOTROM_INIT  [env_or BOOTROM_INIT bootrom.hex]
set SYS_MHZ       [expr {$SYS_HZ / 1.0e6}]

puts "atum_soc: SYS_HZ=$SYS_HZ DRAM_PHASE_PS=$DRAM_PHASE_PS BOOTROM_INIT=$BOOTROM_INIT"

create_system atum_soc
set_project_property DEVICE_FAMILY "Agilex 3"
set_project_property DEVICE A3CZ135BB18AE7S

#------------------------------------------------------------------
# Clock: IOPLL, 50 MHz reference, two outputs of the same frequency
#------------------------------------------------------------------
add_instance pll altera_iopll
set_instance_parameter_value pll gui_reference_clock_frequency 50.0
set_instance_parameter_value pll gui_operation_mode direct
set_instance_parameter_value pll gui_use_locked 1
set_instance_parameter_value pll gui_number_of_clocks 2
set_instance_parameter_value pll gui_output_clock_frequency0 $SYS_MHZ
set_instance_parameter_value pll gui_ps_units0 ps
set_instance_parameter_value pll gui_phase_shift0 0.0
set_instance_parameter_value pll gui_output_clock_frequency1 $SYS_MHZ
set_instance_parameter_value pll gui_ps_units1 ps
set_instance_parameter_value pll gui_phase_shift1 $DRAM_PHASE_PS
add_interface refclk clock sink
set_interface_property refclk EXPORT_OF pll.refclk
add_interface pll_reset reset sink
set_interface_property pll_reset EXPORT_OF pll.reset
add_interface pll_locked conduit end
set_interface_property pll_locked EXPORT_OF pll.locked
add_interface dram_clk clock source
set_interface_property dram_clk EXPORT_OF pll.outclk1

# system clock fan-out; the rate propagates from the PLL (clock_rate of
# the SDRAM controller and the UART)
add_instance clk altera_clock_bridge
set_instance_parameter_value clk NUM_CLOCK_OUTPUTS 2
add_connection pll.outclk0 clk.in_clk
add_interface sys_clk clock source
set_interface_property sys_clk EXPORT_OF clk.out_clk_1

#------------------------------------------------------------------
# Reset
#------------------------------------------------------------------
add_instance rst altera_reset_bridge
set_instance_parameter_value rst ACTIVE_LOW_RESET 1
set_instance_parameter_value rst SYNCHRONOUS_EDGES deassert
set_instance_parameter_value rst NUM_RESET_OUTPUTS 1
add_connection clk.out_clk rst.clk
add_interface reset reset sink
set_interface_property reset EXPORT_OF rst.in_reset

# Reset Release IP: ninit_done is high until the device is in user mode
# (altera_s10_user_rst_clkgate: the catalog marks intel_user_rst_clkgate,
# used by the blinky example, as no longer active)
add_instance rr altera_s10_user_rst_clkgate
add_interface ninit_done conduit end
set_interface_property ninit_done EXPORT_OF rr.ninit_done

#------------------------------------------------------------------
# Core
#------------------------------------------------------------------
add_instance cpu vexii_axi
add_connection clk.out_clk cpu.clock
add_connection rst.out_reset cpu.reset

#------------------------------------------------------------------
# pBus (m_axi_periph)
#------------------------------------------------------------------
# boot ROM: on-chip RAM with init file (copyInitFile 0: synthesis reads
# the file from the project directory, so a new image needs no new
# Platform Designer generation)
add_instance rom intel_onchip_memory
set_instance_parameter_value rom interfaceType 0
set_instance_parameter_value rom dataWidth 32
set_instance_parameter_value rom memorySize 32768
set_instance_parameter_value rom writable 1
set_instance_parameter_value rom dualPort 0
set_instance_parameter_value rom blockType AUTO
set_instance_parameter_value rom initMemContent 1
set_instance_parameter_value rom useNonDefaultInitFile 1
set_instance_parameter_value rom initializationFileName $BOOTROM_INIT
set_instance_parameter_value rom copyInitFile 0
add_connection clk.out_clk rom.clk1
add_connection rst.out_reset rom.reset1
add_connection cpu.m_axi_periph rom.s1
set_connection_parameter_value cpu.m_axi_periph/rom.s1 baseAddress 0x00000000

# console UART: 16550 compatible, FIFO on (32 bytes), no hardware flow
# control (CTS/RTS not wired on the board), level interrupt
add_instance uart altera_16550_uart
set_instance_parameter_value uart FIFO_MODE 1
set_instance_parameter_value uart FIFO_DEPTH 32
set_instance_parameter_value uart FIFO_HWFC 0
set_instance_parameter_value uart FIFO_SWFC 0
set_instance_parameter_value uart DMA_EXTRA 0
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

# inputs {KEY[1], SW[1:0]} (synchronised in the top level)
add_instance pio_in altera_avalon_pio
set_instance_parameter_value pio_in direction Input
set_instance_parameter_value pio_in width 3
set_instance_parameter_value pio_in generateIRQ 0
set_instance_parameter_value pio_in captureEdge 0
add_connection clk.out_clk pio_in.clk
add_connection rst.out_reset pio_in.reset
add_connection cpu.m_axi_periph pio_in.s1
set_connection_parameter_value cpu.m_axi_periph/pio_in.s1 baseAddress 0x94000000
add_interface pio_in conduit end
set_interface_property pio_in EXPORT_OF pio_in.external_connection

# outputs: [2:0] LED[3:1] (1 = on), [3] soft reset request (rising edge)
add_instance pio_out altera_avalon_pio
set_instance_parameter_value pio_out direction Output
set_instance_parameter_value pio_out width 4
set_instance_parameter_value pio_out resetValue 0
add_connection clk.out_clk pio_out.clk
add_connection rst.out_reset pio_out.reset
add_connection cpu.m_axi_periph pio_out.s1
set_connection_parameter_value cpu.m_axi_periph/pio_out.s1 baseAddress 0x94010000
add_interface pio_out conduit end
set_interface_property pio_out EXPORT_OF pio_out.external_connection

#------------------------------------------------------------------
# SDM mailbox client: access to the configuration QSPI flash (MT25QU128,
# 16 MiB) through the Secure Device Manager. The only path to that flash
# on Agilex 3: no XIP, data is read with mailbox commands.
#
# Quartus inserts the SDM auto fabric for it (internal oscillator clock
# altera_int_osc_clk, 250 MHz, and Altera clock domain crossing to
# the system clock); the CSR side below runs on the system clock.
#
# CSR map (byte offsets from 0x9600_0000, 32-bit accesses only; HAL:
# $QUARTUS_ROOTDIR/../ip/altera/pgm/intel_mailbox_client/HAL/inc/
# intel_mailbox_client_regs.h, intel_mailbox_client.h,
# intel_mailbox_client_flash.h, HAL/src/intel_mailbox_client{,_flash}.c):
#   0x00 CMD        W  command word, not the last one (the first word
#                      after reset / after an EOP write is the header)
#   0x04 EOP        W  last word of a command (a command without
#                      arguments is a single header written here)
#                      CMD/EOP writes stall (waitrequest) while the
#                      command FIFO is full
#   0x08 CMD_SPACE  R  free words in the command FIFO (CMD_FIFO_DEPTH)
#   0x0C, 0x10         urgent FIFO, not present (HAS_URGENT 0)
#   0x14 RSP_DATA   R  pops one response word
#   0x18 RSP_INFO   R  [0] SOP and [1] EOP of the word at the FIFO head,
#                      [31:2] response FIFO fill level in words
#   0x1C IER        RW interrupt enable, bits as ISR
#   0x20 ISR        R  [0] response data valid, [1] command FIFO not
#                      full, [2] stream active, [3] command invalid,
#                      [4] EOP timeout, [5] backpressure timeout,
#                      [8] write to full command FIFO, [9] read of
#                      empty response FIFO; [0], [1] follow the
#                      FIFO state, [4], [5], [8], [9] stay set until
#                      the system reset
#   0x24 TIMER1     RW EOP timeout: [31] enable, [30:0] period (cycles)
#   0x28 TIMER2     RW backpressure timeout: [31] enable, [30:0] period
#
# Command header (written first) and response header (read first):
#   [31:28] client id (0)
#   [27:24] transaction id (the HAL uses 9 for flash commands; echoed
#           in the response header)
#   [22:12] length: command = number of argument words that follow,
#           response = number of data words that follow
#   [11]    indirect flag (0)
#   [10:0]  command code / response error code (0 = OK)
#
# QSPI commands used by the boot ROM (code, arguments -> response):
#   0x32 QSPI_OPEN    none                       -> none
#   0x34 QSPI_SET_CS  1 word: 0 (nCSO[0])        -> none
#   0x3A QSPI_READ    2 words: byte address (4-byte aligned),
#                     word count (at most 1024 = 4 KiB per command)
#                                                -> word count words
#   0x33 QSPI_CLOSE   none                       -> none
# Sequence: OPEN, SET_CS(0), READ..., CLOSE (the SDM keeps the flash
# for this client between OPEN and CLOSE).
# Polling: after the last command word wait for RSP_INFO[0] (SOP), read
# the header from RSP_DATA, then drain 'length' words while
# RSP_INFO[31:2] > 0. The HAL gives up after 5 s.
#
# RSP_FIFO_DEPTH 1024: the data of one maximal QSPI_READ (1024 words)
# fits once the header has been read, so the SDM side is not throttled
# by the CPU (no backpressure while the boot ROM stores the previous
# words to SDRAM) and one RSP_INFO read can be followed by many data
# reads; it costs 2 M20K instead of 1 (memory blocks are used for every
# depth). The command FIFO keeps its default depth (16 words, commands
# are at most 3 words).
#
# Interrupt (level, ISR & IER): PD IRQ 2 = PLIC source 3. IER is 0
# after reset, so the line stays low unless software enables it; the
# boot ROM polls, the interrupt is there for a Linux driver.
#------------------------------------------------------------------
add_instance mbox intel_mailbox_client
set_instance_parameter_value mbox CMD_FIFO_DEPTH 16
set_instance_parameter_value mbox RSP_FIFO_DEPTH 1024
set_instance_parameter_value mbox HAS_URGENT 0
set_instance_parameter_value mbox HAS_STREAM 0
set_instance_parameter_value mbox HAS_OFFLOAD 0
add_connection clk.out_clk mbox.in_clk
add_connection rst.out_reset mbox.in_reset
add_connection cpu.m_axi_periph mbox.avmm
set_connection_parameter_value cpu.m_axi_periph/mbox.avmm baseAddress 0x96000000
add_connection cpu.irq mbox.irq
set_connection_parameter_value cpu.irq/mbox.irq irqNumber 2

#------------------------------------------------------------------
# mBus (m_axi_mem): SDR SDRAM controller
# ISSI IS42VM32160G-6 (x32, 8K rows x 512 columns x 4 banks), speed
# grade -6 timings
#------------------------------------------------------------------
# sdr_ctrl: timings in ps (T_MRD in cycles), converted with CLK_HZ, which
# the component takes from the clock rate of its clock input (SYS_HZ);
# Avalon bursts of up to 16 words (BURST_W 5) match the 16-beat AXI
# bursts of m_axi_mem
add_instance sdram sdr_ctrl
set_instance_parameter_value sdram CAS_LAT 3
set_instance_parameter_value sdram DQ_W 32
set_instance_parameter_value sdram ROW_W 13
set_instance_parameter_value sdram COL_W 9
set_instance_parameter_value sdram BANK_W 2
set_instance_parameter_value sdram BURST_W 5
set_instance_parameter_value sdram T_RCD_PS 18000
set_instance_parameter_value sdram T_RP_PS 18000
set_instance_parameter_value sdram T_RAS_PS 42000
set_instance_parameter_value sdram T_RC_PS 60000
set_instance_parameter_value sdram T_RRD_PS 12000
set_instance_parameter_value sdram T_RFC_PS 80000
set_instance_parameter_value sdram T_WR_PS 15000
set_instance_parameter_value sdram T_MRD_CK 2
set_instance_parameter_value sdram T_REFI_PS 7800000
set_instance_parameter_value sdram T_INIT_PS 100000000
set_instance_parameter_value sdram INIT_REFS 2
set_instance_parameter_value sdram RD_IOREG 1
# at most 8 read bursts in flight (the component default;
# maximumPendingReadTransactions 8, slave agent response FIFO 9 entries,
# read data FIFO 256 words, see sdr_ctrl.v 'Pending reads'): one word per
# clock for read bursts of any length, also single-word ones. Today
# m_axi_mem carries only 16-beat line refills, which would need 2; 8 is
# kept for further masters with shorter bursts.
set_instance_parameter_value sdram MAX_RD_BURSTS 8
add_connection clk.out_clk sdram.clk
add_connection rst.out_reset sdram.reset
add_connection cpu.m_axi_mem sdram.s1
set_connection_parameter_value cpu.m_axi_mem/sdram.s1 baseAddress 0x80000000
add_interface sdram conduit end
set_interface_property sdram EXPORT_OF sdram.wire

#------------------------------------------------------------------
# DRAM_CLK: DDIO output register (clock forwarding), clocked by outclk1
#------------------------------------------------------------------
add_instance dram_clk_out altera_gpio
set_instance_parameter_value dram_clk_out PIN_TYPE_GUI Output
set_instance_parameter_value dram_clk_out SIZE 1
set_instance_parameter_value dram_clk_out gui_io_reg_mode DDIO
add_interface dram_clk_out_ck conduit end
set_interface_property dram_clk_out_ck EXPORT_OF dram_clk_out.ck
add_interface dram_clk_out_din conduit end
set_interface_property dram_clk_out_din EXPORT_OF dram_clk_out.din
add_interface dram_clk_out_pad conduit end
set_interface_property dram_clk_out_pad EXPORT_OF dram_clk_out.pad_out

#------------------------------------------------------------------
# Fail the script (non-zero exit of qsys-script) on any validation error
#------------------------------------------------------------------
set n_err 0
foreach m [validate_system] {
    puts "VALIDATION: $m"
    if {[string match "Error*" $m]} { incr n_err }
}
if {$n_err > 0} {
    error "atum_soc: $n_err validation error(s)"
}

puts "atum_soc: pll outclk0 [get_instance_parameter_value pll gui_actual_output_clock_frequency0] MHz\
 phase [get_instance_parameter_value pll gui_actual_phase_shift0] ps,\
 outclk1 [get_instance_parameter_value pll gui_actual_output_clock_frequency1] MHz\
 phase [get_instance_parameter_value pll gui_actual_phase_shift1] ps"

save_system atum_soc.qsys
