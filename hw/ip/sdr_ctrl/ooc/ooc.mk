# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026 Marcin Zaremba
# Out-of-context Quartus build of sdr_ctrl (run by ../Makefile 'ooc',
# from hw/ip/sdr_ctrl): flow of hw/common/quartus.mk, targets up to sta.
FPGA_FAMILY = "Agilex 3"
FPGA_DEVICE = A3CZ135BB18AE7S
FPGA_TOP    = sdr_ctrl_ooc
OOC_RD_IOREG ?= 1
export OOC_RD_IOREG
PROJ_DIR    = build/ooc$(if $(filter 0,$(OOC_RD_IOREG)),_rdcore)
SYN_FILES   = sdr_ctrl.v ooc/sdr_ctrl_ooc.v
SDC_FILES   = ooc/sdr_ctrl_ooc.sdc
PIN_TCL     = ../../AtumVexii/src/constr/pins.tcl
QSF_EXTRA   = ooc/ooc_settings.tcl
QSYS_TCL    = ooc/ooc_pll.tcl
QSYS_NAME   = ooc_pll
QSYS_VARS   = OOC_MHZ
OOC_MHZ    ?= 166.666667

include ../../common/quartus.mk
