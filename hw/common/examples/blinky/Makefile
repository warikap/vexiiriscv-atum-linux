###################################################################
#
# Blinky on Terasic Atum A3 Nano (Agilex 3): smoke test of ../../quartus.mk
#
# CLOCK0_50 drives a counter, its top bits blink LED[3:0] (active low);
# KEY[0] (active low) and the Reset Release IP reset the counter. The Reset
# Release IP comes from a one-instance Platform Designer system built by
# src/qsys/blinky_sys.tcl, which also exercises the QSYS_TCL flow.
#
# Main targets (see ../../quartus.mk): project, qsys, syn, fit, sta, asm, fpga,
# program, quartus, tmpclean, clean, distclean.
#
###################################################################

# FPGA settings
FPGA_FAMILY = "Agilex 3"
FPGA_DEVICE = A3CZ135BB18AE7S
FPGA_TOP = blinky

# files
SYN_FILES = src/blinky.v
SDC_FILES = src/blinky.sdc
PIN_TCL = src/pins.tcl
# device configuration settings of the board (SDM pins, AS x4, OSC_CLK_1):
# shared with the SoC project, one copy in the repository
QSF_EXTRA = ../../../AtumVexii/src/constr/settings.tcl

# Platform Designer system (Reset Release IP only)
QSYS_TCL = src/qsys/blinky_sys.tcl
QSYS_NAME = blinky_sys

include ../../quartus.mk
