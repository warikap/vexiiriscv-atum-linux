###################################################################
#
# E10.2: simulation of the sdr_ctrl SDR SDRAM controller,
# Verilator, sdram_model.sv from hw/sim/sdram
# (IS42VM32160G-6 + timing / protocol monitor).
#
#   test      sim for SYS_HZ=133333333 and 166666667, each with
#             MAX_RD_BURSTS=8 (default) and 4 (board system); exit 0 = PASS
#   sim       one run at SYS_HZ (default 133333333): init sequence,
#             throughput phases, random burst traffic for SIM_MS (default
#             70 ms > tREF, every 8192-REF window checked by the monitor)
#   lint      Verilator lint of hw/ip/sdr_ctrl/sdr_ctrl.v (-Wall)
#   clean
#
# Variables: SYS_HZ, SIM_MS, SEED, CAS_LAT (default 3), MAX_RD_BURSTS
#            (DUT parameter, default 8), MAXPEND (master
#            limit on outstanding read words, 0 = none), SDRC_OE
#            (hierarchical path of the controller DQ output enable for the
#            model contention check, relative to the DUT instance 'dut').
# Build directory: hw/sim/build/sdrc-f<SYS_HZ>[-cl<CL>][-n<MAX_RD_BURSTS>]/.
#
###################################################################

REPO       := $(abspath $(CURDIR)/../../..)
RTL        := $(REPO)/hw/ip/sdr_ctrl/sdr_ctrl.v
HW_TCL     := $(REPO)/hw/ip/sdr_ctrl/sdr_ctrl_hw.tcl
MODEL      := $(REPO)/hw/sim/sdram/sdram_model.sv
TB         := $(CURDIR)/tb_sdrc.sv
BUILD_ROOT := $(REPO)/hw/sim/build

SYS_HZ     ?= 133333333
SIM_MS     ?= 70
SEED       ?= 1
CAS_LAT    ?= 3
MAX_RD_BURSTS ?= 8
MAXPEND    ?= 0
SDRC_OE    ?= dut.dq_oe
TCK_PS     := $(shell awk 'BEGIN { printf "%d", 1e12 / $(SYS_HZ) + 0.5 }')
# declared maximumPendingReadTransactions of the PD component with its
# default parameters and CAS_LAT (../scripts/sdrc_maxpend.py; 0 = unknown)
MAXPEND_DECL := $(shell python3 $(REPO)/hw/sim/scripts/sdrc_maxpend.py $(HW_TCL) CAS_LAT=$(CAS_LAT) MAX_RD_BURSTS=$(MAX_RD_BURSTS) 2>/dev/null || echo 0)

BUILD      := $(BUILD_ROOT)/sdrc-f$(SYS_HZ)$(if $(filter-out 3,$(CAS_LAT)),-cl$(CAS_LAT))$(if $(filter-out 8,$(MAX_RD_BURSTS)),-n$(MAX_RD_BURSTS))

VERILATOR  ?= verilator
VFLAGS     := --binary --timing -j 0 -O2 --assert -Wno-fatal -Wno-lint -Wno-style \
              -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN -Wno-INITIALDLY -Wno-SYMRSVDWORD

ifeq ($(filter-out 0,$(TCK_PS)),)
$(error bad SYS_HZ=$(SYS_HZ))
endif

.PHONY: test sim lint clean check-rtl

test:
	$(MAKE) sim SYS_HZ=133333333 MAX_RD_BURSTS=8
	$(MAKE) sim SYS_HZ=166666667 MAX_RD_BURSTS=8
	$(MAKE) sim SYS_HZ=133333333 MAX_RD_BURSTS=4
	$(MAKE) sim SYS_HZ=166666667 MAX_RD_BURSTS=4

check-rtl:
	@test -f $(RTL) || { echo "E10.2: $(RTL) missing (waiting for E10.1)"; exit 1; }

$(BUILD)/Vtb_sdrc: $(RTL) $(MODEL) $(TB) | check-rtl
	mkdir -p $(BUILD)
	$(VERILATOR) $(VFLAGS) --top-module tb_sdrc -Mdir $(BUILD) -o Vtb_sdrc \
		-GTCK_PS=$(TCK_PS) -GCLK_HZ=$(SYS_HZ) -GCAS_LAT=$(CAS_LAT) -GMAX_RD_BURSTS=$(MAX_RD_BURSTS) -GMAXPEND_DECL=$(MAXPEND_DECL) \
		'+define+SDRC_OE=$(SDRC_OE)' \
		$(RTL) $(MODEL) $(TB) > $(BUILD)/verilator.txt 2>&1 || { tail -50 $(BUILD)/verilator.txt; exit 1; }

sim: $(BUILD)/Vtb_sdrc
	cd $(BUILD) && ./Vtb_sdrc +sim_ms=$(SIM_MS) +seed=$(SEED) +maxpend=$(MAXPEND) > sim.txt 2>&1; \
		rc=$$?; cat sim.txt; test $$rc -eq 0
	@grep -q '^SDRC RESULT: PASS$$' $(BUILD)/sim.txt

lint: | check-rtl
	$(VERILATOR) --lint-only -Wall --top-module sdr_ctrl_avalon $(RTL)
	$(VERILATOR) --lint-only -Wall --top-module sdr_ctrl_avalon -GMAX_RD_BURSTS=4 $(RTL)
	$(VERILATOR) --lint-only -Wall --top-module sdr_ctrl_avalon -GMAX_RD_BURSTS=1 $(RTL)
	$(VERILATOR) --lint-only -Wall --top-module sdr_ctrl_avalon -GCAS_LAT=2 $(RTL)

clean:
	rm -rf $(BUILD_ROOT)/sdrc-f*
