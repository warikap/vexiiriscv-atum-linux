# SPDX-License-Identifier: MIT
###################################################################
#
# Intel/Altera Quartus Prime Pro FPGA Makefile
#
# Structure and target names follow hw/common/vivado.mk of the
# vexiiriscv-arty-linux project (same author).
#
# Copyright (c) 2026 Marcin Zaremba
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in
# all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
# THE SOFTWARE.
#
###################################################################
#
# Parameters:
# FPGA_FAMILY - device family (e.g. "Agilex 3", quotes optional)
# FPGA_DEVICE - device part number (e.g. A3CZ135BB18AE7S)
# FPGA_TOP - top level entity, also the Quartus project / revision name
# PROJ_DIR - project directory (default: $(FPGA_TOP)); every Quartus output goes there
# SYN_FILES - space-separated list of source files; the assignment type follows the
#             extension: .v VERILOG_FILE, .sv SYSTEMVERILOG_FILE, .vhd/.vhdl VHDL_FILE,
#             .qip QIP_FILE, .hex/.mif MIF_FILE, anything else SOURCE_FILE
# SDC_FILES - space-separated list of timing constraint files (read by fit and sta)
#
# Optional:
# IP_FILES - space-separated list of .ip variation files; each one is copied to
#            PROJ_DIR/ip/ipfiles/ and generated there with qsys-generate before
#            synthesis, so no generated file lands next to the sources
#            (base names must be unique)
# QSYS_TCL - qsys-script that builds the Platform Designer system; it runs inside
#            PROJ_DIR and must 'save_system $(QSYS_NAME).qsys' there (the .qsys and
#            its ip/ directory are build products, never edited by hand)
# QSYS_NAME - name of the system built by QSYS_TCL (required with QSYS_TCL)
# QSYS_DEPS - extra files whose change regenerates the system (e.g. component RTL)
# QSYS_VARS - names of make variables handed to QSYS_TCL as Tcl globals of the same
#             name (qsys-script --cmd 'set ::NAME {value}' before the script; the
#             environment does not reach the qsys-script Tcl interpreter)
# IP_SEARCH_PATHS - space-separated list of component directories (*_hw.tcl) for
#                   qsys-script / qsys-generate and the IP_SEARCH_PATHS assignment;
#                   every *_hw.tcl below them is a prerequisite of the system
# PIN_TCL - Tcl file(s) with pin locations and I/O standards (sourced into the .qsf)
# QSF_EXTRA - Tcl file(s) with further assignments, e.g. configuration scheme
#             (sourced into the .qsf after PIN_TCL)
# QUARTUS_ROOTDIR - quartus directory of the installation
#                   (default: ~/altera_pro/26.3/quartus); quartus/bin and qsys/bin
#                   are put in front of PATH here, no 'source qinit.sh' needed
# JOBS - number of processors used by synthesis and fitter (default: nproc - 2)
#
# Optional (JTAG programming):
# CABLE - quartus_pgm cable name or index (jtagconfig), empty: default cable
# DEVICE_INDEX - position of the FPGA in the JTAG chain (default: 1)
# FORCE - 1: program the .sof (or flash the .jic) even without a passed timing
#         analysis of the current fit (default: 0, see 'program' and 'flash')
#
# Optional (configuration flash, see 'jic' and 'flash'):
# FLASH_DEVICE - flash device name as known to quartus_pfg (e.g. MT25QU128);
#                required by 'jic'
# FLASH_SIZE - flash size in bytes (e.g. 0x01000000); required by 'jic'
# FLASH_MODE - configuration mode of the .pfg (default: ASX4, Active Serial x4)
# FLASH_LOADER - device whose flash loader quartus_pgm uses (default: FPGA_DEVICE)
# FLASH_BOOT_INFO_END - end of the reserved SDM boot area at the flash start
#                       (default: 0x001FFFFF); the bitstream follows it
# JIC_SOF - .sof put into the .jic (default: the .sof of this build, SOF_FILE;
#           a released rev/*.sof with its .md5 file works as well)
# FLASH_IMG - optional binary file stored as raw data in the .jic
# FLASH_IMG_OFFSET - flash byte address of FLASH_IMG (default: 0x00400000,
#                    64 KiB aligned); the bitstream must end below it
# FLASH_IMG_BITSWAP - raw_file bitswap attribute of FLASH_IMG in the .pfg (default:
#                     1; with it the .rpd written with bitswap holds FLASH_IMG
#                     unchanged; that QSPI reads through the SDM return it
#                     byte for byte is to be confirmed on the board)
#
# Example:
#
# FPGA_FAMILY = "Agilex 3"
# FPGA_DEVICE = A3CZ135BB18AE7S
# FPGA_TOP = fpga
# SYN_FILES = src/fpga.v
# SDC_FILES = src/fpga.sdc
# PIN_TCL = src/pins.tcl
# include ../common/quartus.mk
#
###################################################################

SHELL := /bin/bash

empty :=
space := $(empty) $(empty)
comma := ,

# this file (for its own path and as a prerequisite: a changed flow rebuilds)
QUARTUS_MK := $(abspath $(lastword $(MAKEFILE_LIST)))

# phony targets
.PHONY: all fpga quartus project qsys syn fit sta asm program jic flash tmpclean clean distclean

# Quartus installation; the tools are found through PATH set here.
# QUARTUS_ROOTDIR is exported to every tool: component _hw.tcl files source
# $env(QUARTUS_ROOTDIR)/../ip/altera/sopc_builder_ip/common/... (e.g. the SDRAM
# controller), which fails when qsys-script / qsys-generate run without it.
QUARTUS_ROOTDIR ?= $(HOME)/altera_pro/26.3/quartus
QUARTUS_INSTALL = $(abspath $(QUARTUS_ROOTDIR)/..)
export QUARTUS_ROOTDIR
export QSYS_ROOTDIR := $(QUARTUS_INSTALL)/qsys/bin
export PATH := $(QUARTUS_ROOTDIR)/bin:$(QUARTUS_INSTALL)/qsys/bin:$(PATH)

PROJ_DIR ?= $(FPGA_TOP)

# family without quotes (the Makefile may quote it because of the space)
FAMILY = $(strip $(subst ",,$(FPGA_FAMILY)))

# JTAG settings
CABLE ?=
DEVICE_INDEX ?= 1

# optional inputs
IP_FILES ?=
QSYS_TCL ?=
QSYS_NAME ?=
QSYS_DEPS ?=
QSYS_VARS ?=
IP_SEARCH_PATHS ?=
PIN_TCL ?=
QSF_EXTRA ?=

# number of processors
JOBS ?= $$(( $(shell nproc) - 2 ))

# build products
QPF_FILE = $(PROJ_DIR)/$(FPGA_TOP).qpf
QSF_FILE = $(PROJ_DIR)/$(FPGA_TOP).qsf
OUT_DIR = $(PROJ_DIR)/output_files
SOF_FILE = $(OUT_DIR)/$(FPGA_TOP).sof
STA_SUMMARY = $(OUT_DIR)/$(FPGA_TOP).sta.summary
REV_DIR = rev

# stamps: written only after the step succeeded; Quartus never touches them
# (the .qsf itself is not used for dependencies: the tools run with
#  --write_settings_files=off, but the GUI may rewrite it)
PROJECT_STAMP = $(PROJ_DIR)/project.stamp
QSYS_STAMP = $(PROJ_DIR)/qsys.stamp
SYN_STAMP = $(PROJ_DIR)/syn.stamp
FIT_STAMP = $(PROJ_DIR)/fit.stamp
STA_STAMP = $(PROJ_DIR)/sta.stamp
REV_STAMP = $(PROJ_DIR)/rev.stamp

# paths as written into the project: relative to PROJ_DIR, so the project stays
# valid when the working tree is moved
relpath = $(foreach f,$(1),$(shell realpath -m --relative-to=$(PROJ_DIR) $(f)))

# Platform Designer
QSYS_FILE = $(if $(strip $(QSYS_TCL)),$(PROJ_DIR)/$(QSYS_NAME).qsys)
IP_SEARCH_ABS = $(foreach p,$(IP_SEARCH_PATHS),$(abspath $(p)))
# qsys-* search path: comma-separated, '$$' keeps the default IP library
QSYS_SEARCH = $(subst $(space),$(comma),$(strip $(IP_SEARCH_ABS) $$))
HW_TCL_FILES = $(if $(strip $(IP_SEARCH_PATHS)),$(shell find $(IP_SEARCH_PATHS) -name '*_hw.tcl' 2>/dev/null | sort))
QSYS_INPUTS = $(QSYS_TCL) $(HW_TCL_FILES) $(QSYS_DEPS) $(IP_FILES)
# settings for QSYS_TCL as Tcl commands run before the script
QSYS_CMD = $(strip $(foreach v,$(QSYS_VARS),set ::$(v) {$($(v))};))

# prerequisites that define the project settings
PROJECT_INPUTS = Makefile $(QUARTUS_MK) $(PIN_TCL) $(QSF_EXTRA)

# tool options: never rewrite the generated .qsf (quartus_sta has no such options
# and does not write settings)
QARGS = --read_settings_files=on --write_settings_files=off

.PRECIOUS: $(SOF_FILE)

###################################################################
# Main Targets
#
# all: build everything (= fpga)
# project: create the Quartus project (.qpf/.qsf) from the Makefile variables
# qsys: build and generate the Platform Designer system (QSYS_TCL) and IP_FILES
# syn: run synthesis (quartus_syn)
# fit: run the fitter (quartus_fit)
# sta: run timing analysis (quartus_sta); any negative slack is an error
# asm: write the .sof (quartus_asm)
# fpga: .sof with passed timing analysis, copied to rev/ with its md5 sum
# program: load the existing .sof over JTAG (volatile, does not build it)
# jic: configuration flash image (.jic) of the existing .sof (JIC_SOF) and the
#      optional raw image FLASH_IMG, with an address check (does not build)
# flash: program the existing .jic into the configuration flash over JTAG
# quartus: open the project in the Quartus GUI
# tmpclean: remove the Quartus database and reports, keep the .sof
# clean: remove the project directory contents including the .sof
# distclean: remove the project directory and rev/
###################################################################

all: fpga

project: $(PROJECT_STAMP)

qsys: $(QSYS_STAMP)

syn: $(SYN_STAMP)

fit: $(FIT_STAMP)

sta: $(STA_STAMP)

asm: $(SOF_FILE)

fpga: $(REV_STAMP)

quartus: | $(PROJECT_STAMP)
	cd $(PROJ_DIR) && quartus $(FPGA_TOP).qpf

tmpclean:
	rm -rf $(JIC_DIR)
	cd $(PROJ_DIR) 2>/dev/null && rm -rf qdb tmp-clearbox dni .qsys_edit db incremental_db \
		$(FPGA_TOP).qpf $(FPGA_TOP).qsf $(FPGA_TOP).qws create_project.tcl sta_check.tcl \
		*.stamp *.log ip $(QSYS_NAME) $(if $(QSYS_NAME),$(QSYS_NAME).qsys) || true
	if [ -d $(OUT_DIR) ]; then find $(OUT_DIR) -mindepth 1 ! -name '$(FPGA_TOP).sof' -exec rm -rf {} +; fi

clean: tmpclean
	rm -rf $(OUT_DIR)

distclean:
	rm -rf $(PROJ_DIR)
	rm -rf $(REV_DIR)

###################################################################
# Target implementations
###################################################################

# Quartus project (.qpf/.qsf), written by quartus_sh from a generated script.
# The settings are fully defined by the Makefile variables, PIN_TCL and QSF_EXTRA;
# the stamp (not the .qsf) carries the dependency.
$(PROJECT_STAMP): $(PROJECT_INPUTS)
	mkdir -p $(PROJ_DIR)
	rm -f $@
	echo 'project_new -overwrite -family {$(FAMILY)} -part {$(FPGA_DEVICE)} -revision {$(FPGA_TOP)} {$(FPGA_TOP)}' > $(PROJ_DIR)/create_project.tcl
	echo 'set_global_assignment -name TOP_LEVEL_ENTITY {$(FPGA_TOP)}' >> $(PROJ_DIR)/create_project.tcl
	echo 'set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files' >> $(PROJ_DIR)/create_project.tcl
	for f in $(SYN_FILES); do \
		case "$$f" in \
			*.v|*.vh) t=VERILOG_FILE ;; \
			*.sv|*.svh) t=SYSTEMVERILOG_FILE ;; \
			*.vhd|*.vhdl) t=VHDL_FILE ;; \
			*.qip) t=QIP_FILE ;; \
			*.hex|*.mif) t=MIF_FILE ;; \
			*) t=SOURCE_FILE ;; \
		esac; \
		echo "set_global_assignment -name $$t {$$(realpath -m --relative-to=$(PROJ_DIR) $$f)}" >> $(PROJ_DIR)/create_project.tcl; \
	done
	for f in $(SDC_FILES); do \
		echo "set_global_assignment -name SDC_FILE {$$(realpath -m --relative-to=$(PROJ_DIR) $$f)}" >> $(PROJ_DIR)/create_project.tcl; \
	done
	for f in $(IP_FILES); do \
		echo "set_global_assignment -name IP_FILE {ip/ipfiles/$$(basename $$f)}" >> $(PROJ_DIR)/create_project.tcl; \
	done
	if [ -n "$(strip $(QSYS_TCL))" ]; then \
		echo 'set_global_assignment -name QSYS_FILE {$(QSYS_NAME).qsys}' >> $(PROJ_DIR)/create_project.tcl; \
	fi
	if [ -n "$(strip $(IP_SEARCH_PATHS))" ]; then \
		echo "set_global_assignment -name IP_SEARCH_PATHS {$(subst $(space),;,$(strip $(call relpath,$(IP_SEARCH_PATHS))))}" >> $(PROJ_DIR)/create_project.tcl; \
	fi
	for f in $(PIN_TCL) $(QSF_EXTRA); do \
		echo "source {$$(realpath -m --relative-to=$(PROJ_DIR) $$f)}" >> $(PROJ_DIR)/create_project.tcl; \
	done
	echo 'export_assignments' >> $(PROJ_DIR)/create_project.tcl
	echo 'project_close' >> $(PROJ_DIR)/create_project.tcl
	cd $(PROJ_DIR) && quartus_sh -t create_project.tcl
	touch $@

# Platform Designer system and IP variations: the system is rebuilt from QSYS_TCL
# (qsys-script, inside PROJ_DIR) and generated for synthesis together with IP_FILES.
# Without QSYS_TCL and IP_FILES the stamp is written right away.
$(QSYS_STAMP): $(QSYS_INPUTS) $(PROJECT_STAMP)
	rm -f $@
	if [ -n "$(strip $(QSYS_TCL))" ]; then \
		if [ -z "$(strip $(QSYS_NAME))" ]; then echo "ERROR: QSYS_NAME must be set with QSYS_TCL"; exit 1; fi; \
		rm -rf $(PROJ_DIR)/$(QSYS_NAME).qsys $(PROJ_DIR)/$(QSYS_NAME) $(PROJ_DIR)/ip/$(QSYS_NAME); \
		( cd $(PROJ_DIR) && qsys-script $(if $(QSYS_CMD),--cmd='$(QSYS_CMD)') --script=$(abspath $(QSYS_TCL)) \
			--search-path='$(QSYS_SEARCH)' --quartus-project=$(FPGA_TOP).qpf --rev=$(FPGA_TOP) ) || exit 1; \
		test -f $(QSYS_FILE) || { echo "ERROR: $(QSYS_TCL) did not write $(QSYS_NAME).qsys"; exit 1; }; \
		( cd $(PROJ_DIR) && qsys-generate $(QSYS_NAME).qsys --synthesis=VERILOG \
			--search-path='$(QSYS_SEARCH)' --quartus-project=$(FPGA_TOP).qpf --rev=$(FPGA_TOP) \
			--family='$(FAMILY)' --part=$(FPGA_DEVICE) ) || exit 1; \
	fi
	for f in $(IP_FILES); do \
		b=$$(basename $$f .ip); \
		mkdir -p $(PROJ_DIR)/ip/ipfiles && rm -rf $(PROJ_DIR)/ip/ipfiles/$$b; \
		cp $$f $(PROJ_DIR)/ip/ipfiles/$$b.ip || exit 1; \
		( cd $(PROJ_DIR) && qsys-generate ip/ipfiles/$$b.ip --synthesis=VERILOG --search-path='$(QSYS_SEARCH)' \
			--quartus-project=$(FPGA_TOP).qpf --rev=$(FPGA_TOP) \
			--family='$(FAMILY)' --part=$(FPGA_DEVICE) ) || exit 1; \
	done
	touch $@

# synthesis
$(SYN_STAMP): $(SYN_FILES) $(QSYS_STAMP) $(PROJECT_STAMP)
	rm -f $@ $(FIT_STAMP) $(STA_STAMP)
	cd $(PROJ_DIR) && quartus_syn $(QARGS) --parallel=$(JOBS) $(FPGA_TOP) -c $(FPGA_TOP)
	touch $@

# place and route; the SDC files drive the fitter (quartus_syn does not read them)
$(FIT_STAMP): $(SYN_STAMP) $(SDC_FILES)
	rm -f $@ $(STA_STAMP)
	cd $(PROJ_DIR) && quartus_fit $(QARGS) --parallel=$(JOBS) $(FPGA_TOP) -c $(FPGA_TOP)
	touch $@

# timing analysis over all corners (quartus_sta --mode=finalize writes the
# .sta.summary); the worst slack of every analysis type (setup, hold, recovery,
# removal, minimum pulse width) is printed, a negative value fails the build
$(STA_STAMP): $(FIT_STAMP) $(SDC_FILES)
	rm -f $@
	cd $(PROJ_DIR) && quartus_sta --mode=finalize $(FPGA_TOP) -c $(FPGA_TOP)
	@test -f $(STA_SUMMARY) || { echo "ERROR: $(STA_SUMMARY) not written"; exit 1; }
	@awk ' \
		function flush() { if (kind != "") { n[kind]++; \
			if (!(kind in w) || slack < w[kind]) { w[kind] = slack; wt[kind] = type " / " corner } } kind = "" } \
		/^Type *:/ { flush(); sub(/^Type *: */, ""); type = $$0; corner = ""; \
			kind = "other"; \
			if (type ~ /^Setup /) kind = "setup"; else if (type ~ /^Hold /) kind = "hold"; \
			else if (type ~ /^Recovery /) kind = "recovery"; else if (type ~ /^Removal /) kind = "removal"; \
			else if (type ~ /^Minimum Pulse Width/) kind = "mpw"; next } \
		/^Slack *:/ { slack = $$3 + 0; next } \
		/^Corner *:/ { sub(/^Corner *: */, ""); corner = $$0; next } \
		END { flush(); \
			split("setup hold recovery removal mpw other", ks, " "); bad = 0; \
			for (i = 1; i <= 6; i++) { k = ks[i]; \
				if (k in w) { printf "STA %-8s worst slack %8.3f ns  (%s)\n", k, w[k], wt[k]; if (w[k] < 0) bad = 1 } \
				else if (k != "other") printf "STA %-8s no paths\n", k } \
			if (!("setup" in w)) { print "ERROR: no setup analysis in the summary"; exit 1 } \
			if (bad) { print "ERROR: timing not met (negative slack)"; exit 1 } \
			print "STA: timing met" }' $(STA_SUMMARY)
	touch $@

# programming file
$(SOF_FILE): $(FIT_STAMP)
	cd $(PROJ_DIR) && quartus_asm $(QARGS) $(FPGA_TOP) -c $(FPGA_TOP)
	@test -f $@ || { echo "ERROR: $@ not written"; exit 1; }
	touch $@

# release: a .sof that passed timing analysis is copied to rev/ under the revision
# number after the highest one in rev/ (any file <top>_rev<N>.* or <top>_rev<N>_*,
# 100 for the first), with an md5 file next to it; numbers of deleted older
# revisions are not reused
$(REV_STAMP): $(SOF_FILE) $(STA_STAMP)
	mkdir -p $(REV_DIR)
	EXT=sof; \
	LAST=$$(ls $(REV_DIR) | sed -n 's/^$(FPGA_TOP)_rev\([0-9][0-9]*\)[._].*/\1/p' | sort -n | tail -n 1); \
	COUNT=$$(( $${LAST:-99} + 1 )); \
	cp $(SOF_FILE) $(REV_DIR)/$(FPGA_TOP)_rev$$COUNT.$$EXT; \
	( cd $(REV_DIR) && md5sum $(FPGA_TOP)_rev$$COUNT.$$EXT > $(FPGA_TOP)_rev$$COUNT.$$EXT.md5 ); \
	echo "Output: $(REV_DIR)/$(FPGA_TOP)_rev$$COUNT.$$EXT"; \
	cat $(REV_DIR)/$(FPGA_TOP)_rev$$COUNT.$$EXT.md5
	touch $@

# JTAG programming of the FPGA (volatile, lost on power cycle)
# - no prerequisites: it programs the .sof that exists now and never starts the
#   build chain; run 'make fpga' first, a missing .sof is an error
# - the .sof must come from a fit whose timing analysis passed: the sta stamp
#   (written only when no slack is negative) must exist and be newer than the
#   fit stamp and the .sof must be newer than the fit stamp; otherwise
#   'program' refuses, unless FORCE=1 is given explicitly
FORCE ?= 0

program:
	@test -f $(SOF_FILE) || { echo "ERROR: $(SOF_FILE) not found, build it with 'make fpga'"; exit 1; }
	@if [ "$(FORCE)" != "1" ]; then \
		if [ ! -f $(STA_STAMP) ] || [ ! -f $(FIT_STAMP) ] || [ $(STA_STAMP) -ot $(FIT_STAMP) ] || [ $(SOF_FILE) -ot $(FIT_STAMP) ]; then \
			echo "ERROR: $(SOF_FILE) has no passed timing analysis of its fit ($(STA_STAMP)); run 'make fpga' or use FORCE=1"; exit 1; \
		fi; \
	else \
		echo "WARNING: FORCE=1, programming $(SOF_FILE) without checking the timing analysis"; \
	fi
	quartus_pgm -m jtag $(if $(strip $(CABLE)),-c '$(CABLE)') -o 'p;$(SOF_FILE)@$(DEVICE_INDEX)'

# Configuration flash (QSPI on the SDM, Active Serial x4)
#
# jic: writes the .pfg of quartus_pfg into JIC_DIR and converts it:
# - partition BOOT_INFO (reserved, 0 .. FLASH_BOOT_INFO_END): SDM firmware
#   and boot data written by quartus_pfg
# - partition P1 (placed by quartus_pfg after BOOT_INFO): JIC_SOF
# - partition USER at FLASH_IMG_OFFSET: FLASH_IMG as raw data (only with
#   FLASH_IMG)
# The .map file is printed and checked: the bitstream (P1) must end below
# FLASH_IMG_OFFSET and every partition must end inside the flash
# (FLASH_SIZE); on any error the .jic is removed. Like 'program' it never
# starts the build chain: run 'make fpga' first.
# The .sof used (path and md5) is recorded in JIC_SRC for 'flash'.
FLASH_DEVICE ?=
FLASH_SIZE ?=
FLASH_MODE ?= ASX4
FLASH_LOADER ?= $(FPGA_DEVICE)
FLASH_BOOT_INFO_END ?= 0x001FFFFF
FLASH_IMG ?=
FLASH_IMG_OFFSET ?= 0x00400000
FLASH_IMG_BITSWAP ?= 1
JIC_SOF ?= $(SOF_FILE)

JIC_DIR = $(PROJ_DIR)/jic
JIC_FILE = $(JIC_DIR)/$(FPGA_TOP).jic
JIC_PFG = $(JIC_DIR)/$(FPGA_TOP).pfg
JIC_MAP = $(JIC_DIR)/$(FPGA_TOP)_jic.map
JIC_SRC = $(JIC_DIR)/$(FPGA_TOP).jic.src

JIC_SOF_ABS = $(abspath $(JIC_SOF))
FLASH_IMG_ABS = $(if $(strip $(FLASH_IMG)),$(abspath $(FLASH_IMG)))

jic:
	@set -e; \
	err() { echo "ERROR: $$*"; rm -f $(JIC_FILE); exit 1; }; \
	test -f '$(JIC_SOF_ABS)' || err "$(JIC_SOF) not found, build it with 'make fpga'"; \
	test -n '$(strip $(FLASH_DEVICE))' || err "FLASH_DEVICE is not set"; \
	test -n '$(strip $(FLASH_SIZE))' || err "FLASH_SIZE is not set"; \
	size=$$(( $(FLASH_SIZE) )); boot_end=$$(( $(FLASH_BOOT_INFO_END) )); off=$$(( $(FLASH_IMG_OFFSET) )); \
	if [ -n '$(FLASH_IMG_ABS)' ]; then \
		test -f '$(FLASH_IMG_ABS)' || err "FLASH_IMG $(FLASH_IMG) not found"; \
		img_size=$$(stat -L -c %s '$(FLASH_IMG_ABS)'); \
		[ $$img_size -gt 0 ] || err "FLASH_IMG $(FLASH_IMG) is empty"; \
		[ $$(( off % 0x10000 )) -eq 0 ] || err "FLASH_IMG_OFFSET $(FLASH_IMG_OFFSET) is not 64 KiB aligned"; \
		[ $$off -gt $$boot_end ] || err "FLASH_IMG_OFFSET $(FLASH_IMG_OFFSET) lies in BOOT_INFO (0 .. $(FLASH_BOOT_INFO_END))"; \
		[ $$(( off + img_size )) -le $$size ] || \
			err "FLASH_IMG $(FLASH_IMG) ($$img_size bytes) at $(FLASH_IMG_OFFSET) ends at $$(printf '0x%08X' $$(( off + img_size - 1 ))), beyond the flash (FLASH_SIZE $(FLASH_SIZE))"; \
	fi; \
	rm -rf $(JIC_DIR); mkdir -p $(JIC_DIR); \
	{ \
	echo '<pfg version="1">'; \
	echo '  <settings custom_db_dir="./" mode="$(FLASH_MODE)"/>'; \
	echo '  <output_files>'; \
	echo '    <output_file name="$(FPGA_TOP)" directory="./" type="JIC">'; \
	echo '      <file_options/>'; \
	echo '      <secondary_file type="MAP" name="$(FPGA_TOP)_jic"><file_options/></secondary_file>'; \
	echo '      <flash_device_id>Flash_Device_1</flash_device_id>'; \
	echo '    </output_file>'; \
	echo '  </output_files>'; \
	echo '  <bitstreams>'; \
	echo '    <bitstream id="Bitstream_1"><path>$(JIC_SOF_ABS)</path></bitstream>'; \
	echo '  </bitstreams>'; \
	if [ -n '$(FLASH_IMG_ABS)' ]; then \
	echo '  <raw_files>'; \
	echo '    <raw_file bitswap="$(FLASH_IMG_BITSWAP)" type="RBF" id="Raw_File_1">$(FLASH_IMG_ABS)</raw_file>'; \
	echo '  </raw_files>'; \
	fi; \
	echo '  <flash_devices>'; \
	echo '    <flash_device type="$(FLASH_DEVICE)" id="Flash_Device_1">'; \
	echo "      <partition reserved=\"1\" fixed_s_addr=\"1\" s_addr=\"0x00000000\" e_addr=\"$$(printf '0x%08X' $$boot_end)\" fixed_e_addr=\"1\" id=\"BOOT_INFO\" size=\"0\"/>"; \
	echo '      <partition reserved="0" fixed_s_addr="0" s_addr="auto" e_addr="auto" fixed_e_addr="0" id="P1" size="0"/>'; \
	if [ -n '$(FLASH_IMG_ABS)' ]; then \
	echo "      <partition reserved=\"0\" fixed_s_addr=\"1\" s_addr=\"$$(printf '0x%08X' $$off)\" e_addr=\"auto\" fixed_e_addr=\"0\" id=\"USER\" size=\"0\"/>"; \
	fi; \
	echo '    </flash_device>'; \
	echo '    <flash_loader>$(FLASH_LOADER)</flash_loader>'; \
	echo '  </flash_devices>'; \
	echo '  <assignments>'; \
	echo '    <assignment page="0" partition_id="P1"><bitstream_id>Bitstream_1</bitstream_id></assignment>'; \
	if [ -n '$(FLASH_IMG_ABS)' ]; then \
	echo '    <assignment page="0" partition_id="USER"><raw_file_id>Raw_File_1</raw_file_id></assignment>'; \
	fi; \
	echo '  </assignments>'; \
	echo '</pfg>'; \
	} > $(JIC_PFG); \
	( cd $(JIC_DIR) && quartus_pfg -c $(notdir $(JIC_PFG)) ) || err "quartus_pfg failed"; \
	test -f $(JIC_FILE) || err "$(JIC_FILE) not written"; \
	test -f $(JIC_MAP) || err "$(JIC_MAP) not written"; \
	cat $(JIC_MAP); \
	p1=$$(awk '$$1 == "P1" { print $$2, $$3 }' $(JIC_MAP)); \
	[ -n "$$p1" ] || err "no P1 (bitstream) partition in $(JIC_MAP)"; \
	set -- $$p1; p1_end=$$(( $$2 )); \
	[ $$p1_end -lt $$size ] || err "bitstream ends at $$2, beyond the flash (FLASH_SIZE $(FLASH_SIZE))"; \
	echo "jic: bitstream $$1 .. $$2"; \
	if [ -n '$(FLASH_IMG_ABS)' ]; then \
		[ $$p1_end -lt $$off ] || err "bitstream ends at $$2, not below FLASH_IMG_OFFSET $(FLASH_IMG_OFFSET)"; \
		user=$$(awk '$$1 == "USER" { e = $$3; if ($$4 ~ /^\(/) { e = $$4; gsub(/[()]/, "", e) } print $$2, $$3, e }' $(JIC_MAP)); \
		[ -n "$$user" ] || err "no USER (FLASH_IMG) partition in $(JIC_MAP)"; \
		set -- $$user; \
		[ $$(( $$1 )) -eq $$off ] || err "FLASH_IMG placed at $$1, not at FLASH_IMG_OFFSET $(FLASH_IMG_OFFSET)"; \
		[ $$(( $$2 )) -lt $$size ] || err "FLASH_IMG ends at $$2, beyond the flash (FLASH_SIZE $(FLASH_SIZE))"; \
		[ $$(( $$3 - $$1 + 1 )) -eq $$img_size ] || err "FLASH_IMG data $$1 .. $$3 does not match its size $$img_size"; \
		echo "jic: FLASH_IMG $$1 .. $$3 ($$img_size bytes, bitswap $(FLASH_IMG_BITSWAP)), free after the bitstream $$(( off - p1_end - 1 )) bytes"; \
	fi; \
	echo "$(JIC_SOF_ABS) $$(md5sum < '$(JIC_SOF_ABS)' | cut -d' ' -f1)" > $(JIC_SRC); \
	if [ -n '$(FLASH_IMG_ABS)' ]; then \
		echo "$(FLASH_IMG_ABS) $$(md5sum < '$(FLASH_IMG_ABS)' | cut -d' ' -f1) $(FLASH_IMG_OFFSET) bitswap=$(FLASH_IMG_BITSWAP)" >> $(JIC_SRC); \
	fi; \
	echo "Output: $(JIC_FILE)"

# JTAG programming of the configuration flash (non-volatile; quartus_pgm loads
# the flash loader into the FPGA, the design runs again after a power cycle or
# nCONFIG)
# - no prerequisites: it programs the .jic that exists now ('make jic' first)
# - the .sof inside the .jic (JIC_SRC) must be unchanged since 'make jic' and
#   must have passed timing analysis: the .sof of this build is checked as in
#   'program', any other .sof needs its released .md5 file (rev/) with the
#   same sum; otherwise 'flash' refuses, unless FORCE=1 is given explicitly
flash:
	@test -f $(JIC_FILE) && test -f $(JIC_SRC) || { echo "ERROR: $(JIC_FILE) not found, build it with 'make jic'"; exit 1; }
	@set -e; read -r sof sum < $(JIC_SRC); \
	if [ "$(FORCE)" != "1" ]; then \
		test -f "$$sof" || { echo "ERROR: $$sof (the .sof of $(JIC_FILE)) not found; run 'make jic' or use FORCE=1"; exit 1; }; \
		[ "$$(md5sum < "$$sof" | cut -d' ' -f1)" = "$$sum" ] || { echo "ERROR: $$sof changed after 'make jic'; run 'make jic' again or use FORCE=1"; exit 1; }; \
		if [ "$$sof" = "$(abspath $(SOF_FILE))" ]; then \
			if [ ! -f $(STA_STAMP) ] || [ ! -f $(FIT_STAMP) ] || [ $(STA_STAMP) -ot $(FIT_STAMP) ] || [ $(SOF_FILE) -ot $(FIT_STAMP) ]; then \
				echo "ERROR: $(SOF_FILE) has no passed timing analysis of its fit ($(STA_STAMP)); run 'make fpga' or use FORCE=1"; exit 1; \
			fi; \
		else \
			test -f "$$sof.md5" && [ "$$(cut -d' ' -f1 "$$sof.md5")" = "$$sum" ] || { echo "ERROR: $$sof is not a released .sof (no matching $$sof.md5); use FORCE=1"; exit 1; }; \
		fi; \
	else \
		echo "WARNING: FORCE=1, flashing $(JIC_FILE) without checking its .sof"; \
	fi; \
	cat $(JIC_SRC)
	quartus_pgm -m jtag $(if $(strip $(CABLE)),-c '$(CABLE)') -o 'pvi;$(JIC_FILE)@$(DEVICE_INDEX)'
