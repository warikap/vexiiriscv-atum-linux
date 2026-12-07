###################################################################
#
# Platform Designer gate for the SDR SDRAM controller
# (hw/ip/altera_avalon_new_sdram_controller) on Agilex 3
#
# Targets:
#   pd-check   qsys-script builds the minimal test system pd_check.tcl
#              (125 MHz clock, reset, vexii_axi, on-chip ROM on
#              m_axi_periph, SDRAM controller s1 on m_axi_mem, conduit
#              exported) in build/pd_check/ and qsys-generate
#              --synthesis=VERILOG generates it for Agilex 3
#              (PD_FAMILY / PD_PART); fails on any validation or
#              generation error, warnings are listed at the end
#              (logs: build/pd_check/{script,generate}.txt)
#   syn-sdram  quartus_syn of the generated controller alone (syntax and
#              elaboration check for Agilex 3, not a timing result)
#              (project and log: build/syn_sdram/)
#   clean      remove build/
#
###################################################################

QUARTUS_ROOTDIR ?= $(HOME)/altera_pro/26.3/quartus
PD_BIN      = $(abspath $(QUARTUS_ROOTDIR)/../qsys/bin)
Q_BIN       = $(abspath $(QUARTUS_ROOTDIR)/bin)
PD_FAMILY  ?= Agilex 3
PD_PART    ?= A3CZ135BB18AE7S

IP_DIR      = $(abspath ..)
VEXII_DIR   = $(IP_DIR)/vexii
SDRAM_DIR   = $(IP_DIR)/altera_avalon_new_sdram_controller

BUILD_DIR   = build
PD_DIR      = $(BUILD_DIR)/pd_check
PD_TCL      = pd_check.tcl
# Component directories first, '$$' keeps the default IP library
PD_SEARCH   = $(VEXII_DIR),$(SDRAM_DIR),$$

SDRAM_SRCS  = $(wildcard $(SDRAM_DIR)/*.tcl $(SDRAM_DIR)/*.pm $(SDRAM_DIR)/*.pl)
VEXII_SRCS  = $(VEXII_DIR)/vexii_axi_hw.tcl $(wildcard $(VEXII_DIR)/src/*.v $(VEXII_DIR)/rtl/*.v)

SYN_DIR     = $(BUILD_DIR)/syn_sdram
SYN_TCL     = syn_sdram.tcl
# Generated controller: PD IP wrapper pd_check_sdram (top) + the europa
# RTL, whose module name carries the IP version and a hash. Shell glob,
# expanded when the recipe line runs (after generation).
SDRAM_IP    = $(abspath $(PD_DIR))/ip/pd_check/pd_check_sdram
SDRAM_GEN   = $(SDRAM_IP)/synth/pd_check_sdram.v $(SDRAM_IP)/altera_avalon_new_sdram_controller_*/synth/*.v

.PHONY: all pd-check syn-sdram clean

all: pd-check

pd-check: $(PD_TCL) $(SDRAM_SRCS) $(VEXII_SRCS)
	rm -rf $(PD_DIR)
	mkdir -p $(PD_DIR)
	cd $(PD_DIR) && export QUARTUS_ROOTDIR=$(QUARTUS_ROOTDIR) \
		PATH=$(Q_BIN):$(PD_BIN):$$PATH && \
		$(PD_BIN)/qsys-script --script=$(CURDIR)/$(PD_TCL) --search-path='$(PD_SEARCH)' \
			--quartus-project=none > script.txt 2>&1 || { cat script.txt; exit 1; } && \
		$(PD_BIN)/qsys-generate pd_check.qsys --synthesis=VERILOG --search-path='$(PD_SEARCH)' \
			--quartus-project=none --family='$(PD_FAMILY)' --part=$(PD_PART) \
			> generate.txt 2>&1 || { cat generate.txt; exit 1; }
	@if grep -q '^VALIDATION: Error\|Error:' $(PD_DIR)/script.txt $(PD_DIR)/generate.txt; then \
		grep 'Error' $(PD_DIR)/script.txt $(PD_DIR)/generate.txt; exit 1; fi
	@ls $(SDRAM_GEN) > /dev/null 2>&1 || { echo "pd-check: controller RTL not generated"; exit 1; }
	@echo "pd-check warnings:"
	@grep -h 'Warning' $(PD_DIR)/script.txt $(PD_DIR)/generate.txt | sed 's/^[0-9.:]* //' | sort -u || true
	@echo "pd-check: OK ($(PD_DIR)/pd_check), controller RTL:"
	@ls $(SDRAM_GEN)

# Synthesis of the generated controller as its own top (run pd-check first)
syn-sdram: $(SYN_TCL)
	@ls $(SDRAM_GEN) > /dev/null 2>&1 || { echo "run 'make pd-check' first"; exit 1; }
	rm -rf $(SYN_DIR)
	mkdir -p $(SYN_DIR)
	cd $(SYN_DIR) && export QUARTUS_ROOTDIR=$(QUARTUS_ROOTDIR) && \
		$(Q_BIN)/quartus_sh -t $(CURDIR)/$(SYN_TCL) '$(PD_FAMILY)' $(PD_PART) $$(ls $(SDRAM_GEN)) \
			> project.txt 2>&1 || { cat project.txt; exit 1; } && \
		$(Q_BIN)/quartus_syn syn_sdram > syn.txt 2>&1 || { tail -40 syn.txt; exit 1; }
	@grep -h 'Error\|Critical Warning' $(SYN_DIR)/syn.txt || true
	@echo "syn-sdram: OK ($(SYN_DIR)/syn.txt)"

clean:
	rm -rf $(BUILD_DIR)
