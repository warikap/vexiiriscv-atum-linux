# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026 Marcin Zaremba
# Out-of-context timing of sdr_ctrl (internal paths only).
# 50 MHz board reference; the IOPLL output clock comes from the SDC of
# the IOPLL IP (ooc_pll).
create_clock -name CLOCK0_50 -period 20.000 [get_ports {CLOCK0_50}]
derive_clock_uncertainty
# The SDRAM pins carry no input/output delays here: their timing depends
# on the board clock forwarding (see hw/AtumVexii/src/constr/sdram.sdc),
# the paths to and from the I/O cell registers are reported unconstrained.
# asynchronous reset sources into the first synchroniser stage
set_false_path -to [get_registers {rst_sync[0]}]
