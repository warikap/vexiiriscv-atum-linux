###################################################################
#
# VexiiRiscv SoC on the Terasic Atum A3 Nano (Agilex 3, Quartus Pro)
#
# Main targets (see ../common/quartus.mk): project, qsys, syn, fit, sta,
# asm, fpga, program, jic, flash, quartus, tmpclean, clean, distclean.
#
# Local targets:
#   synth-check  check the synthesis report: no Ram_1w_1ra memory of the
#                VexiiRiscv netlist (asynchronous read, ram_1ra in
#                ../ip/vexii/src/vexii_rams.v) in block RAM; MLAB or logic
#                (bit-blasted) are accepted, all 11 instances must be found
#                (scripts/synth_check.sh; prerequisite of the fitter;
#                SYNTH_CHECK_STRICT=1 also requires all of them in MLAB)
#   rom-check    check that the boot memory of the built design holds
#                BOOTROM_HEX (scripts/rom_check.sh; after asm, prerequisite
#                of the copy to rev/)
#   util-report  utilization (whole design and per block: ALM, ALUT,
#                registers, MLAB, M20K, DSP) and slack/Fmax tables of the
#                finished build into reports/ (scripts/util_report.tcl,
#                read only, no rebuild)
#
# Build settings (command line or environment; a change regenerates the
# Platform Designer system through the content stamp sys_config.txt):
#   SYS_HZ         system clock in Hz (IOPLL outclk0, clock_rate of the
#                  SDRAM controller and the UART), default 133333333
#   DRAM_PHASE_PS  phase of the DRAM_CLK PLL output against the system
#                  clock in ps (negative: DRAM_CLK earlier), default -6950,
#                  see src/constr/sdram.sdc for the derivation and the
#                  board window
#   BOOTROM_HEX    boot ROM image (Intel HEX, 32-bit words), copied into
#                  the project directory as bootrom.hex; the default
#                  ../bootrom/bootrom.hex is built for 133.33 MHz
#
# Configuration flash (MT25QU128, 16 MiB, on the SDM QSPI; see 'jic' and
# 'flash' in ../common/quartus.mk): bitstream after the SDM boot area,
# Linux image (FLASH_IMG, read by the boot ROM through the SDM mailbox)
# at FLASH_IMG_OFFSET (default 0x00400000):
#   make jic FLASH_IMG=<image.bin>   # .jic of the current .sof + image
#   make jic JIC_SOF=rev/atum_vexii_rev<N>.sof FLASH_IMG=<image.bin>
#   make flash                       # program the .jic over JTAG
#
# 125 MHz fallback build (stage 5b: the default is 133.33 MHz since
# rev103; own project directory, the boot ROM image for that clock from
# 'make -C ../bootrom -f variants.mk hex125'):
#   make PROJ_DIR=build/125 SYS_HZ=125000000 DRAM_PHASE_PS=-6800 \
#        BOOTROM_HEX=../bootrom/bootrom-125.hex fpga
# DRAM_CLK phase sweep at 133.33 MHz (one .sof per phase, see
# scripts/phase_sweep.sh; the defaults apply):
#   scripts/phase_sweep.sh rev/phase133 -4000 -4600 ...
# and at 125 MHz:
#   SYS_HZ=125000000 BOOTROM_HEX=../bootrom/bootrom-125.hex \
#        scripts/phase_sweep.sh rev/phase -4000 -4600 ...
#
###################################################################

# FPGA settings
FPGA_FAMILY = "Agilex 3"
FPGA_DEVICE = A3CZ135BB18AE7S
FPGA_TOP = atum_vexii

# configuration flash: Micron MT25QU128 (128 Mbit, 1.8 V) on the SDM
# QSPI, Active Serial x4 (see src/constr/settings.tcl)
FLASH_DEVICE = MT25QU128
FLASH_SIZE = 0x01000000

# project directory (see ../common/quartus.mk); every per-build file below
# lives in it, so builds with other settings can run side by side, e.g.
#   make PROJ_DIR=build/p-3000 DRAM_PHASE_PS=-3000 asm
PROJ_DIR ?= $(FPGA_TOP)

# system clock and DRAM_CLK phase
SYS_HZ ?= 133333333
DRAM_PHASE_PS ?= -6950

# boot ROM image (built by ../bootrom) and its private copy read by synthesis
BOOTROM_HEX ?= ../bootrom/bootrom.hex
BOOTROM_COPY = $(PROJ_DIR)/bootrom.hex

# files (the boot ROM copy is listed so that a new image reruns synthesis)
SYN_FILES = src/rtl/atum_vexii.v $(BOOTROM_COPY)
SDC_FILES = src/constr/timing.sdc src/constr/sdram.sdc
PIN_TCL = src/constr/pins.tcl
# device settings (the SDRAM controller ../ip/sdr_ctrl places its I/O
# registers through synthesis attributes)
QSF_EXTRA = src/constr/settings.tcl

# Platform Designer system
QSYS_TCL = src/qsys/system.tcl
QSYS_NAME = atum_soc
IP_SEARCH_PATHS = ../ip/vexii ../ip/sdr_ctrl
SYS_CONFIG = $(PROJ_DIR)/sys_config.txt
QSYS_DEPS = $(wildcard ../ip/vexii/rtl/*.v ../ip/vexii/src/*.v) \
	../ip/sdr_ctrl/sdr_ctrl.v ../ip/sdr_ctrl/sdr_ctrl_hw.tcl \
	$(SYS_CONFIG)

# settings read by src/qsys/system.tcl (Tcl globals, see QSYS_VARS in
# ../common/quartus.mk; exported as well for other tools)
BOOTROM_INIT = bootrom.hex
QSYS_VARS = SYS_HZ DRAM_PHASE_PS BOOTROM_INIT
export SYS_HZ DRAM_PHASE_PS BOOTROM_INIT

include ../common/quartus.mk

.PHONY: synth-check FORCE

FORCE:

# content stamps: rewritten only when the content differs, so their mtime
# changes only with the content (GNU make rechecks it after the recipe)
SYS_CONFIG_TEXT = SYS_HZ=$(SYS_HZ) DRAM_PHASE_PS=$(DRAM_PHASE_PS) BOOTROM_INIT=$(BOOTROM_INIT)

$(SYS_CONFIG): FORCE
	@mkdir -p $(dir $@)
	@echo '$(SYS_CONFIG_TEXT)' | cmp -s - $@ 2>/dev/null || echo '$(SYS_CONFIG_TEXT)' > $@

$(BOOTROM_HEX):
	@echo "ERROR: $(BOOTROM_HEX) not found, build it with 'make -C ../bootrom'"; exit 1

$(BOOTROM_COPY): FORCE | $(BOOTROM_HEX)
	@mkdir -p $(dir $@)
	@cmp -s $(BOOTROM_HEX) $@ 2>/dev/null || cp $(BOOTROM_HEX) $@

# the project lists the copy, the system generation looks for it
$(PROJECT_STAMP): | $(BOOTROM_COPY)
$(QSYS_STAMP): | $(BOOTROM_COPY)

# synthesis gate: no Ram_1w_1ra in block RAM (see the header)
SYNTH_CHECK_OK = $(PROJ_DIR)/synth_check.ok

synth-check: $(SYNTH_CHECK_OK)

$(SYNTH_CHECK_OK): $(SYN_STAMP) scripts/synth_check.sh
	sh scripts/synth_check.sh $(PROJ_DIR)/output_files/$(FPGA_TOP).syn.rpt $@

$(FIT_STAMP): $(SYNTH_CHECK_OK)

# boot ROM check of the built design: a .sof goes to rev/ only with it
ROM_CHECK_OK = $(PROJ_DIR)/rom_check.ok

.PHONY: rom-check
rom-check: $(ROM_CHECK_OK)

$(ROM_CHECK_OK): $(SOF_FILE) $(BOOTROM_COPY) $(BOOTROM_HEX) scripts/rom_check.sh
	sh scripts/rom_check.sh $(PROJ_DIR)/output_files/$(FPGA_TOP).syn.rpt $(SYN_STAMP) \
		$(BOOTROM_COPY) $(BOOTROM_HEX) $@

$(REV_STAMP): $(ROM_CHECK_OK)

# utilization and timing tables of the finished build (read only; see
# scripts/util_report.tcl and reports/README.md): writes
# $(UTIL_DIR)/resources.csv and timing.csv. The design label names the
# rev/ copy with the same md5 as the current .sof, if there is one. Only
# the existing reports are read, the build is not rerun (no prerequisite).
UTIL_DIR ?= reports

.PHONY: util-report
util-report:
	@test -f $(STA_STAMP) || { echo "ERROR: no finished timing analysis ($(STA_STAMP))"; exit 1; }
	@sum=$$(md5sum $(SOF_FILE) | cut -d' ' -f1); \
	ref=$$(grep -l "^$$sum " $(REV_DIR)/*.sof.md5 2>/dev/null | head -n1); \
	rev=$$(basename "$$ref" .sof.md5 | sed 's/^$(FPGA_TOP)_//'); \
	label="$(FPGA_TOP)$${ref:+ $$rev} md5 $$(echo $$sum | cut -c1-8)"; \
	echo "design label: $$label"; \
	mkdir -p $(UTIL_DIR) && odir=$$(realpath $(UTIL_DIR)) && \
	cd $(PROJ_DIR) && quartus_sta -t $(abspath scripts/util_report.tcl) $(FPGA_TOP) "$$odir" "$$label"
