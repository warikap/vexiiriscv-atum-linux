###################################################################
#
# E2.4: simulation of the SDR SDRAM controller
#
#   e24       both tests below; exit code 0 = PASS
#   e24-avl   (a) generated controller driven directly on Avalon s1
#             (tb_avl.sv) + sdram_model.sv (IS42VM32160G-6 + timing
#             monitor), SIM_MS of traffic (default 66 ms > tREF)
#   e24-axi   (b) AXI4 master (vexii_axi m_axi_mem properties) through
#             the generated PD interconnect (AXI NI, burst adapter) to
#             the controller (tb_axi.sv) + sdram_model.sv; the M20K
#             rdata FIFO uses the behavioural altera_syncram_dp.v
#   e24-gen   only (re)generate the PD simulation model
#   e24-soc   the board PD system (hw/AtumVexii/src/qsys/system.tcl without
#             IOPLL / Reset Release / DRAM_CLK DDIO, see soc/gen_soc_tcl.py)
#             with VexiiRiscv, the boot ROM hw/bootrom/bootrom.mem and
#             sdram_model.sv: runs the boot memtest (soc/tb_soc.sv)
#   e24-soc-fault  diagnostic: e24-soc with the model fault injections
#             +fault_rd_hi and +fault_wr_hi (DQ[31:16] one beat off),
#             prints the memtest lines, always succeeds
#   clean
#
# SDRAM_ORIG=1: controller generated from the original em_sdram_qsys.pm
# of the repository HEAD (git show, without the local oe patches) in a
# copy of the IP directory (build/sdram[...]-orig/, build/sdram-soc-orig/).
#
# Controller parameters: the 'sdram' lines of
# hw/ip/sdram_test/pd_check.tcl, unchanged unless REFRESH_US is given
# (variant: make e24 REFRESH_US=7.8, built in build/sdram-r<REFRESH_US>/).
# The AXI issuing capabilities of axi_tb_port (read / write / combined)
# are taken from m_axi_mem in hw/ip/vexii/vexii_axi_hw.tcl; the testbench
# master uses the same limits (Verilator -G).
# AXI_IC=<n>: experiment, read and combined issuing capability <n> instead
# (build/sdram[-r..]-ic<n>/).
# The system is generated with qsys-generate --simulation=VERILOG; the
# sources are copied to vsrc/ by prep_sources.py (copy of
# hw/sim/e12/prep_sources.py: removes the awlock/arlock concurrent
# assertion of the AXI master NI, unsupported by Verilator 5.020).
#
# Variables: SIM_MS (avl run length, ms), AXI_MS (axi run length, ms),
#            SEED,
#            SYS_HZ (system clock in Hz; default: the default of
#            hw/AtumVexii/src/qsys/system.tcl, 'env_or SYS_HZ <n>'): clock
#            rate of the generated controller (e24.tcl clock bridge, the
#            board system via qsys-script --cmd 'set ::SYS_HZ'), testbench
#            clock period and sdram_model TCK_PS = round(1e12 / SYS_HZ);
#            build directories get the suffix -f<SYS_HZ>.
#            e24-soc boot ROM: bootrom-125.{hex,mem} for SYS_HZ=125000000,
#            else bootrom.{hex,mem} (override: SOC_ROM=<name without
#            extension in hw/bootrom>); the ROM banner must report CPU_HZ =
#            SYS_HZ.
#
###################################################################

REPO        := $(abspath $(CURDIR)/../../..)
SDRAM_IP    := $(REPO)/hw/ip/altera_avalon_new_sdram_controller
PD_CHECK    := $(REPO)/hw/ip/sdram_test/pd_check.tcl
REFRESH_US  ?=
BUILD_ROOT  := $(REPO)/hw/sim/build
SOC_TCL     := $(REPO)/hw/AtumVexii/src/qsys/system.tcl
SYS_HZ_DEF  := $(shell sed -nE 's/^set SYS_HZ +\[env_or SYS_HZ ([0-9]+)\].*/\1/p' $(SOC_TCL))
SYS_HZ      ?= $(SYS_HZ_DEF)
TCK_PS      := $(shell awk 'BEGIN { printf "%d", 1e12 / $(SYS_HZ) + 0.5 }')
SOC_ROM     ?= $(if $(filter 125000000,$(SYS_HZ)),bootrom-125,bootrom)
AXI_IC      ?=
SDRAM_ORIG  ?=
VEXII_HW    := $(REPO)/hw/ip/vexii/vexii_axi_hw.tcl
ic_prop      = $(shell sed -n 's/^set_interface_property m_axi_mem $(1)IssuingCapability \([0-9]*\)$$/\1/p' $(VEXII_HW))
AXI_RD_IC   := $(or $(AXI_IC),$(call ic_prop,read))
AXI_WR_IC   := $(call ic_prop,write)
AXI_COMB_IC := $(or $(AXI_IC),$(call ic_prop,combined))
BUILD       := $(BUILD_ROOT)/sdram-f$(SYS_HZ)$(if $(REFRESH_US),-r$(REFRESH_US))$(if $(AXI_IC),-ic$(AXI_IC))$(if $(SDRAM_ORIG),-orig)
SOC_BUILD   := $(BUILD_ROOT)/sdram-soc-f$(SYS_HZ)$(if $(SDRAM_ORIG),-orig)
BOOTROM     := $(REPO)/hw/bootrom
VEXII_IP    := $(REPO)/hw/ip/vexii
SOC_MAXCYC  ?= 60000000

QUARTUS_ROOTDIR ?= $(HOME)/altera_pro/26.3/quartus
PD_BIN      := $(abspath $(QUARTUS_ROOTDIR)/../qsys/bin)
PD_FAMILY   ?= Agilex 3
PD_PART     ?= A3CZ135BB18AE7S
# IP directory used for generation: the repository one, or (SDRAM_ORIG)
# a copy with the HEAD em_sdram_qsys.pm, made by the ipsrc recipe below
ipsrc        = $(if $(SDRAM_ORIG),$(1)/ipsrc/altera_avalon_new_sdram_controller,$(SDRAM_IP))
PD_SEARCH   := $(BUILD)/axi_tb_port,$(call ipsrc,$(BUILD)),$$
SOC_SEARCH  := $(VEXII_IP),$(call ipsrc,$(SOC_BUILD)),$$
# make_ipsrc <build dir>
define make_ipsrc
	$(if $(SDRAM_ORIG),mkdir -p $(1)/ipsrc && rm -rf $(1)/ipsrc/altera_avalon_new_sdram_controller && \
		cp -r $(SDRAM_IP) $(1)/ipsrc/ && \
		git -C $(REPO) show HEAD:hw/ip/altera_avalon_new_sdram_controller/em_sdram_qsys.pm \
			> $(1)/ipsrc/altera_avalon_new_sdram_controller/em_sdram_qsys.pm && \
		! grep -q 'LOCAL PATCH' $(1)/ipsrc/altera_avalon_new_sdram_controller/em_sdram_qsys.pm)
endef

VERILATOR   ?= verilator
VFLAGS      := --binary --timing -j 0 -O2 --assert -Wno-fatal -Wno-lint -Wno-style \
               -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN -Wno-INITIALDLY -Wno-SYMRSVDWORD

SIM_MS      ?= 66
AXI_MS      ?= 66
SEED        ?= 1

STAMP       := $(BUILD)/.generated

ifeq ($(SYS_HZ_DEF),)
$(error SYS_HZ default not found in $(SOC_TCL))
endif
ifeq ($(filter-out 0,$(TCK_PS)),)
$(error bad SYS_HZ=$(SYS_HZ))
endif

.PHONY: e24 e24-avl e24-axi e24-gen e24-soc e24-soc-fault clean

e24: e24-avl e24-axi

e24-gen: $(STAMP)

$(STAMP): e24.tcl prep_sources.py $(PD_CHECK) $(VEXII_HW) axi_tb_port/axi_tb_port_hw.tcl axi_tb_port/axi_tb_port.v \
          $(wildcard $(SDRAM_IP)/*.tcl $(SDRAM_IP)/*.pm $(SDRAM_IP)/*.pl)
	test -n "$(BUILD)" && rm -rf "$(BUILD)/ip" "$(BUILD)/e24" "$(BUILD)/vsrc" "$(BUILD)/avl" "$(BUILD)/axi"
	mkdir -p $(BUILD)
	grep '^set_instance_parameter_value sdram ' $(PD_CHECK) > $(BUILD)/sdram_params.tcl
	grep -q '^set_instance_parameter_value sdram refreshPeriod ' $(BUILD)/sdram_params.tcl
	$(if $(REFRESH_US),sed -i 's/^\(set_instance_parameter_value sdram refreshPeriod\) .*/\1 $(REFRESH_US)/' $(BUILD)/sdram_params.tcl)
	sed 's/^\(set_instance_parameter_value clk EXPLICIT_CLOCK_RATE\) 125000000$$/\1 $(SYS_HZ)/' e24.tcl > $(BUILD)/e24.tcl
	grep -q '^set_instance_parameter_value clk EXPLICIT_CLOCK_RATE $(SYS_HZ)$$' $(BUILD)/e24.tcl
	$(call make_ipsrc,$(BUILD))
	mkdir -p $(BUILD)/axi_tb_port
	cp axi_tb_port/axi_tb_port_hw.tcl axi_tb_port/axi_tb_port.v $(BUILD)/axi_tb_port/
	test -n "$(AXI_RD_IC)" -a -n "$(AXI_WR_IC)" -a -n "$(AXI_COMB_IC)"
	sed -i -e 's/readIssuingCapability 4$$/readIssuingCapability $(AXI_RD_IC)/' \
	       -e 's/writeIssuingCapability 4$$/writeIssuingCapability $(AXI_WR_IC)/' \
	       -e 's/combinedIssuingCapability 4$$/combinedIssuingCapability $(AXI_COMB_IC)/' \
	       $(BUILD)/axi_tb_port/axi_tb_port_hw.tcl
	grep -q 'readIssuingCapability $(AXI_RD_IC)$$' $(BUILD)/axi_tb_port/axi_tb_port_hw.tcl
	echo "$(AXI_RD_IC) $(AXI_WR_IC) $(AXI_COMB_IC)" > $(BUILD)/axi_ic.txt
	cd $(BUILD) && export QUARTUS_ROOTDIR=$(QUARTUS_ROOTDIR) \
		PATH=$(QUARTUS_ROOTDIR)/bin:$(PD_BIN):$$PATH && \
		$(PD_BIN)/qsys-script --script=e24.tcl --search-path='$(PD_SEARCH)' \
			--quartus-project=none > script.txt 2>&1 || { cat script.txt; exit 1; } && \
		$(PD_BIN)/qsys-generate e24.qsys --simulation=VERILOG --search-path='$(PD_SEARCH)' \
			--quartus-project=none --family='$(PD_FAMILY)' --part=$(PD_PART) \
			> generate.txt 2>&1 || { cat generate.txt; exit 1; }
	@if grep -q 'Error' $(BUILD)/script.txt $(BUILD)/generate.txt; then \
		grep 'Error' $(BUILD)/script.txt $(BUILD)/generate.txt; exit 1; fi
	python3 $(CURDIR)/prep_sources.py $(BUILD) $(BUILD)/vsrc $(BUILD)/files.f
	@touch $@

$(BUILD)/avl/Vtb_avl: $(STAMP) tb_avl.sv sdram_model.sv
	mkdir -p $(BUILD)/avl
	$(VERILATOR) $(VFLAGS) --top-module tb_avl -Mdir $(BUILD)/avl -o Vtb_avl -GTCK_PS=$(TCK_PS) \
		+define+SDRAM_TOP=e24_sdram +define+SDRAM_CORE=sdram \
		$(BUILD)/ip/e24/e24_sdram/altera_avalon_new_sdram_controller_*/sim/*.v \
		$(BUILD)/ip/e24/e24_sdram/sim/e24_sdram.v \
		$(CURDIR)/sdram_model.sv $(CURDIR)/tb_avl.sv \
		> $(BUILD)/avl/verilator.txt 2>&1 || { tail -50 $(BUILD)/avl/verilator.txt; exit 1; }

$(BUILD)/axi/Vtb_axi: $(STAMP) tb_axi.sv sdram_model.sv altera_syncram_dp.v
	mkdir -p $(BUILD)/axi
	$(VERILATOR) $(VFLAGS) --top-module tb_axi -Mdir $(BUILD)/axi -o Vtb_axi \
		-GRD_IC=$(AXI_RD_IC) -GWR_IC=$(AXI_WR_IC) -GCOMB_IC=$(AXI_COMB_IC) -GTCK_PS=$(TCK_PS) \
		$(CURDIR)/altera_syncram_dp.v -f $(BUILD)/files.f $(CURDIR)/sdram_model.sv $(CURDIR)/tb_axi.sv \
		> $(BUILD)/axi/verilator.txt 2>&1 || { tail -50 $(BUILD)/axi/verilator.txt; exit 1; }

e24-avl: $(BUILD)/avl/Vtb_avl
	cd $(BUILD)/avl && ./Vtb_avl +sim_ms=$(SIM_MS) +seed=$(SEED) > sim.txt 2>&1; \
		rc=$$?; cat sim.txt; test $$rc -eq 0
	@grep -q '^E24A RESULT: PASS$$' $(BUILD)/avl/sim.txt

e24-axi: $(BUILD)/axi/Vtb_axi
	cd $(BUILD)/axi && ./Vtb_axi +sim_ms=$(AXI_MS) +seed=$(SEED) > sim.txt 2>&1; \
		rc=$$?; cat sim.txt; test $$rc -eq 0
	@grep -q '^E24X RESULT: PASS$$' $(BUILD)/axi/sim.txt

###################################################################
# SoC: board system + VexiiRiscv + boot ROM memtest
###################################################################
SOC_STAMP   := $(SOC_BUILD)/.generated

$(SOC_STAMP): soc/gen_soc_tcl.py prep_sources.py $(SOC_TCL) $(VEXII_HW) $(BOOTROM)/$(SOC_ROM).hex \
              $(wildcard $(VEXII_IP)/src/*.v $(VEXII_IP)/rtl/*.v) \
              $(wildcard $(SDRAM_IP)/*.tcl $(SDRAM_IP)/*.pm $(SDRAM_IP)/*.pl)
	test -n "$(SOC_BUILD)" && rm -rf "$(SOC_BUILD)/ip" "$(SOC_BUILD)/atum_soc" "$(SOC_BUILD)/vsrc" "$(SOC_BUILD)/obj"
	mkdir -p $(SOC_BUILD)
	python3 soc/gen_soc_tcl.py $(SOC_TCL) $(SOC_BUILD)/atum_soc.tcl
	cp $(BOOTROM)/$(SOC_ROM).hex $(SOC_BUILD)/bootrom.hex
	$(call make_ipsrc,$(SOC_BUILD))
	cd $(SOC_BUILD) && export QUARTUS_ROOTDIR=$(QUARTUS_ROOTDIR) \
		PATH=$(QUARTUS_ROOTDIR)/bin:$(PD_BIN):$$PATH && \
		$(PD_BIN)/qsys-script --cmd='set ::SYS_HZ {$(SYS_HZ)}; set ::BOOTROM_INIT {bootrom.hex}' \
			--script=atum_soc.tcl --search-path='$(SOC_SEARCH)' \
			--quartus-project=none > script.txt 2>&1 || { cat script.txt; exit 1; } && \
		$(PD_BIN)/qsys-generate atum_soc.qsys --simulation=VERILOG --search-path='$(SOC_SEARCH)' \
			--quartus-project=none --family='$(PD_FAMILY)' --part=$(PD_PART) \
			> generate.txt 2>&1 || { cat generate.txt; exit 1; }
	@if grep -q 'Error' $(SOC_BUILD)/script.txt $(SOC_BUILD)/generate.txt; then \
		grep 'Error' $(SOC_BUILD)/script.txt $(SOC_BUILD)/generate.txt; exit 1; fi
	grep -q '^atum_soc: SYS_HZ=$(SYS_HZ) ' $(SOC_BUILD)/script.txt
	python3 $(CURDIR)/prep_sources.py $(SOC_BUILD) $(SOC_BUILD)/vsrc $(SOC_BUILD)/files.f
	@touch $@

$(SOC_BUILD)/obj/Vtb_soc: $(SOC_STAMP) soc/tb_soc.sv soc/soc_mem_models.v sdram_model.sv
	mkdir -p $(SOC_BUILD)/obj
	$(VERILATOR) $(VFLAGS) --top-module tb_soc -Mdir $(SOC_BUILD)/obj -o Vtb_soc -GTCK_PS=$(TCK_PS) \
		$(CURDIR)/soc/soc_mem_models.v -f $(SOC_BUILD)/files.f $(CURDIR)/sdram_model.sv $(CURDIR)/soc/tb_soc.sv \
		> $(SOC_BUILD)/obj/verilator.txt 2>&1 || { tail -50 $(SOC_BUILD)/obj/verilator.txt; exit 1; }

e24-soc: $(SOC_BUILD)/obj/Vtb_soc
	cd $(SOC_BUILD) && ./obj/Vtb_soc +rom=$(BOOTROM)/$(SOC_ROM).mem +maxcyc=$(SOC_MAXCYC) > sim.txt 2>&1; \
		rc=$$?; cat sim.txt; test $$rc -eq 0
	@grep -q '^E24S RESULT: PASS$$' $(SOC_BUILD)/sim.txt
	@grep -qE '^UART @[0-9]+: CPU $(SYS_HZ) Hz, ' $(SOC_BUILD)/sim.txt || \
		{ echo "e24-soc: ROM $(SOC_ROM).mem does not report CPU $(SYS_HZ) Hz"; exit 1; }
	@echo "e24-soc: PASS (SYS_HZ=$(SYS_HZ), TCK_PS=$(TCK_PS), ROM $(SOC_ROM).mem)"

e24-soc-fault: $(SOC_BUILD)/obj/Vtb_soc
	for f in fault_rd_hi fault_wr_hi; do \
		(cd $(SOC_BUILD) && ./obj/Vtb_soc +rom=$(BOOTROM)/$(SOC_ROM).mem +maxcyc=$(SOC_MAXCYC) +$$f > sim-$$f.txt 2>&1); \
		echo "== +$$f"; grep '^UART\|^E24S\|SDRAM monitor' $(SOC_BUILD)/sim-$$f.txt; done

clean:
	test -n "$(BUILD_ROOT)" && rm -rf "$(BUILD_ROOT)/sdram" $(wildcard $(BUILD_ROOT)/sdram-*)
