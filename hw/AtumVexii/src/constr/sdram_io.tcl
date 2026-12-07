# I/O register placement of the SDR SDRAM controller
# (altera_avalon_new_sdram_controller, instance u_soc|sdram|sdram).
#
# The controller RTL requests I/O cell registers through synthesis
# attributes: FAST_OUTPUT_REGISTER on m_cmd/m_addr/m_bank/m_dqm/m_data,
# FAST_INPUT_REGISTER on za_data, FAST_OUTPUT_ENABLE_REGISTER on the single
# 'oe' register (and on m_data).
# On Agilex 3 (HVIO banks 6A/6B/6F) the output register and the output enable
# register of one I/O cell share one clock enable route from the core:
# m_data[i] (data register, loaded only in some states, so it has a clock
# enable) and 'oe' (other enable) cannot both sit in the same I/O cell, the
# fitter fails with error 24403/24404 ("cannot find routing connectivity
# ... to u_soc|sdram|sdram|oe port ENA[0]"). Removing the clock enable of
# m_data (local controller change, tried in E1.4) makes the 26.3 fitter
# crash (Internal Error U2B2_CDB, u2b2_re_network_tracer.cpp line 196).
# The output enable therefore stays a core register (one 'oe', duplicated
# by the fitter near the pins); data, command, address and mask registers
# and the read capture register stay in the I/O cells. See sdram.sdc for
# the timing of the output enable path.
set_instance_assignment -name FAST_OUTPUT_ENABLE_REGISTER OFF -to u_soc|sdram|sdram|oe
set_instance_assignment -name FAST_OUTPUT_ENABLE_REGISTER OFF -to u_soc|sdram|sdram|m_data*
