# Device configuration settings of the Terasic Atum A3 Nano (board wiring):
# - SDM pins: CONF_DONE on SDM_IO16, INIT_DONE on SDM_IO13
# - configuration from the QSPI flash (MT25QU128) in Active Serial x4 mode, 100 MHz
# - configuration clock: 125 MHz oscillator on OSC_CLK_1
set_global_assignment -name USE_CONF_DONE SDM_IO16
set_global_assignment -name USE_INIT_DONE SDM_IO13
set_global_assignment -name STRATIXV_CONFIGURATION_SCHEME "ACTIVE SERIAL X4"
set_global_assignment -name ACTIVE_SERIAL_CLOCK AS_FREQ_100MHZ
set_global_assignment -name DEVICE_INITIALIZATION_CLOCK OSC_CLK_1_125MHZ
