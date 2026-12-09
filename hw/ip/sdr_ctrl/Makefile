# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026 Marcin Zaremba
###################################################################
#
# sdr_ctrl - portable SDR SDRAM controller: lint, Platform Designer
# check and out-of-context Quartus build
#
# Targets:
#   lint      Verilator --lint-only -Wall of sdr_ctrl_core and
#             sdr_ctrl_avalon at 133.33 and 166.67 MHz (and at CL2,
#             100 MHz, BANK_W 1, MAX_RD_BURSTS 1 and 16, BURST_W 1; the
#             elaboration check EMRS_EN=1 with BANK_W=1 must reject it),
#             plus iverilog -Wall and yosys (read_verilog,
#             hierarchy, check) when installed; any warning fails (the
#             OOC top needs the generated IOPLL, Quartus checks it)
#   pd-check  qsys-script loads the component (sdr_ctrl_hw.tcl) into a
#             small test system (test/pd_check.tcl: 166.67 MHz clock
#             bridge, reset bridge, sdr_ctrl with its s1 exported),
#             prints the elaborated parameters, validates it and
#             generates it with qsys-generate --synthesis=VERILOG
#             (logs: build/pd_check/{script,generate}.txt)
#   ooc       Quartus Prime Pro synthesis, fit and timing analysis of
#             ooc/sdr_ctrl_ooc.v (sdr_ctrl_avalon, CLK_HZ 166.67 MHz, clock
#             from an IOPLL as on the board, ooc/ooc_pll.tcl) for
#             A3CZ135BB18AE7S, SDRAM pins on the board pins
#             (../../AtumVexii/src/constr/pins.tcl), Avalon ports
#             virtual; flow of ../../common/quartus.mk (ooc/ooc.mk),
#             project in build/ooc (build/ooc_rdcore with
#             OOC_RD_IOREG=0); then 'ooc-report'; fails when the STA
#             of the whole OOC design has negative slack
#   ooc-report  resources, Fmax and the I/O cell register placement of
#             the last OOC build
#   clean     remove build/
#
# Variables: OOC_RD_IOREG (RD_IOREG of the OOC build, default 1),
# OOC_MHZ (IOPLL output frequency of the OOC build, default 166.666667),
# QUARTUS_ROOTDIR (default ~/altera_pro/26.3/quartus).
#
###################################################################

SHELL := /bin/bash

QUARTUS_ROOTDIR ?= $(HOME)/altera_pro/26.3/quartus
PD_BIN      = $(abspath $(QUARTUS_ROOTDIR)/../qsys/bin)
Q_BIN       = $(abspath $(QUARTUS_ROOTDIR)/bin)

SRC         = sdr_ctrl.v
OOC_TOP     = ooc/sdr_ctrl_ooc.v
BUILD_DIR   = build
OOC_RD_IOREG ?= 1
export OOC_RD_IOREG
OOC_DIR     = $(BUILD_DIR)/ooc$(if $(filter 0,$(OOC_RD_IOREG)),_rdcore)
PD_DIR      = $(BUILD_DIR)/pd_check

OOC_MHZ    ?= 166.666667
export OOC_MHZ

LINT_FREQS  = 133333333 166666667
VERILATOR  ?= verilator
VL_FLAGS    = --lint-only -Wall

.PHONY: all lint pd-check ooc ooc-report clean

all: lint

lint: $(SRC)
	@set -e; for top in sdr_ctrl_core sdr_ctrl_avalon; do \
		for f in $(LINT_FREQS); do \
			echo "verilator $$top CLK_HZ=$$f"; \
			$(VERILATOR) $(VL_FLAGS) --top-module $$top -GCLK_HZ=$$f $(SRC); \
		done; \
		echo "verilator $$top CAS_LAT=2 CLK_HZ=100000000"; \
		$(VERILATOR) $(VL_FLAGS) --top-module $$top -GCAS_LAT=2 -GCLK_HZ=100000000 $(SRC); \
		echo "verilator $$top BANK_W=1"; \
		$(VERILATOR) $(VL_FLAGS) --top-module $$top -GBANK_W=1 $(SRC); \
	done
	@set -e; for g in MAX_RD_BURSTS=1 MAX_RD_BURSTS=16 BURST_W=1; do \
		echo "verilator sdr_ctrl_avalon $$g"; \
		$(VERILATOR) $(VL_FLAGS) --top-module sdr_ctrl_avalon -G$$g $(SRC); \
	done
	@echo "verilator sdr_ctrl_avalon EMRS_EN=1 BANK_W=1 (must be rejected)"; \
		if $(VERILATOR) $(VL_FLAGS) --top-module sdr_ctrl_avalon -GEMRS_EN=1 -GBANK_W=1 $(SRC) 2>&1 | \
			grep -q sdr_ctrl_error_EMRS_EN_needs_BANK_W_2; then :; else \
			echo "EMRS_EN=1 with BANK_W=1 was not rejected"; exit 1; fi
	@set -e; if command -v iverilog > /dev/null; then \
		for top in sdr_ctrl_core sdr_ctrl_avalon; do \
			for f in $(LINT_FREQS); do \
				echo "iverilog $$top CLK_HZ=$$f"; \
				out=$$(iverilog -g2001 -Wall -o /dev/null -s $$top -P$$top.CLK_HZ=$$f $(SRC) 2>&1); \
				if [ -n "$$out" ]; then echo "$$out"; exit 1; fi; \
			done; \
			echo "iverilog $$top BANK_W=1"; \
			out=$$(iverilog -g2001 -Wall -o /dev/null -s $$top -P$$top.BANK_W=1 $(SRC) 2>&1); \
			if [ -n "$$out" ]; then echo "$$out"; exit 1; fi; \
		done; \
	else echo "iverilog not installed, skipped"; fi
	@set -e; if command -v yosys > /dev/null; then \
		for top in sdr_ctrl_core sdr_ctrl_avalon; do \
			echo "yosys $$top"; \
			yosys -q -p "read_verilog -noautowire $(SRC); hierarchy -check -top $$top; proc; check -assert" > /dev/null; \
		done; \
	else echo "yosys not installed, skipped"; fi
	@echo "lint: OK"

pd-check: sdr_ctrl_hw.tcl $(SRC) test/pd_check.tcl
	rm -rf $(PD_DIR)
	mkdir -p $(PD_DIR)
	cd $(PD_DIR) && export QUARTUS_ROOTDIR=$(QUARTUS_ROOTDIR) PATH=$(Q_BIN):$(PD_BIN):$$PATH && \
		$(PD_BIN)/qsys-script --script=$(CURDIR)/test/pd_check.tcl --search-path='$(CURDIR),$$' \
			--quartus-project=none > script.txt 2>&1 || { cat script.txt; exit 1; } && \
		$(PD_BIN)/qsys-generate pd_check.qsys --synthesis=VERILOG --search-path='$(CURDIR),$$' \
			--quartus-project=none --family='Agilex 3' --part=A3CZ135BB18AE7S \
			> generate.txt 2>&1 || { cat generate.txt; exit 1; }
	@grep -h '^PARAM\|^VALIDATION' $(PD_DIR)/script.txt
	@if grep -q 'VALIDATION: Error\|Error:' $(PD_DIR)/script.txt $(PD_DIR)/generate.txt; then \
		grep 'Error' $(PD_DIR)/script.txt $(PD_DIR)/generate.txt; exit 1; fi
	@ls $(PD_DIR)/ip/pd_check/pd_check_sdrc/sdr_ctrl_*/synth/sdr_ctrl.v
	@python3 -c "import html,re,sys; s=html.unescape(open(sys.argv[1]).read()); \
		print('PARAM s1 maximumPendingReadTransactions =', \
		re.search(r'maximumPendingReadTransactions</key>\\s*<value>([^<]*)', s).group(1))" $(PD_DIR)/pd_check.qsys
	@echo "pd-check: OK ($(PD_DIR)/script.txt)"

ooc: $(SRC) $(OOC_TOP)
	@st=0; $(MAKE) -f ooc/ooc.mk sta || st=$$?; \
		$(MAKE) --no-print-directory ooc-report; \
		if [ $$st -ne 0 ]; then echo "ooc: timing not met at $(OOC_MHZ) MHz (see OOC lines above)"; exit $$st; fi

# STA summary, resources and the registers packed into I/O cells
# (fitter netlist optimizations, 'Packed Register')
ooc-report:
	@cd $(OOC_DIR) && $(Q_BIN)/quartus_sta -t $(CURDIR)/ooc/ooc_report.tcl sdr_ctrl_ooc > report.txt 2>&1 || { cat report.txt; exit 1; }
	@grep '^OOC' $(OOC_DIR)/report.txt
	@f=$(OOC_DIR)/output_files/sdr_ctrl_ooc.fit.rpt; \
		echo "OOC resources (whole design / sdr_ctrl_avalon instance):"; \
		grep -E '^; (ALMs needed|Combinational ALUT usage for logic|Dedicated logic registers|  .*-- Primary logic registers|  .*-- Hyper-Registers|I/O registers|M20K blocks|Total MLAB memory bits) ' $$f; \
		grep -E '^;  +\|u_sdrc\|  ' $$f | awk -F';' '{printf "u_sdrc: ALMs needed %s, ALUTs %s, registers %s\n", $$3, $$8, $$9}'; \
		echo "OOC I/O cell registers (register type: count):"; \
		awk -F';' '/Packed Register/ { n = $$2; sub(/.*\|/, "", n); sub(/[[].*/, "", n); sub(/~_Duplicate.*/, "", n); \
			gsub(/ /, "", n); r = $$5; gsub(/^ +| +$$/, "", r); c[n " (" r ")"]++ } \
			END { for (k in c) printf "  %-55s %d\n", k, c[k] }' $$f | sort

clean:
	rm -rf $(BUILD_DIR)
