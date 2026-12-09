###################################################################
#
# E2.4 / E10.8: simulation of the SDR SDRAM controller sdr_ctrl
# (hw/ip/sdr_ctrl) in Platform Designer systems.
# The controller alone on its Avalon slave is tested by hw/sim/sdrc.
#
#   e24       = e24-axi; exit code 0 = PASS
#   e24-axi   AXI4 master (vexii_axi m_axi_mem properties) through the
#             generated PD interconnect (AXI NI, burst adapter, slave
#             agent) to sdr_ctrl (tb_axi.sv) + sdram_model.sv
#             (IS42VM32160G-6 + timing monitor), AXI_MS of traffic; the
#             M20K FIFOs of the interconnect use the behavioural
#             altera_syncram_dp.v
#   e24-gen   only (re)generate the e24 PD simulation model
#   e24-soc   the board PD system (hw/AtumVexii/src/qsys/system.tcl without
#             IOPLL / Reset Release / DRAM_CLK DDIO / SDM mailbox, see
#             soc/gen_soc_tcl.py) with VexiiRiscv, the boot ROM
#             hw/bootrom/<SOC_ROM>.mem and sdram_model.sv: runs the boot
#             memtest (soc/tb_soc.sv)
#   e24-soc-fault  diagnostic: e24-soc with the model fault injections
#             +fault_rd_hi and +fault_wr_hi (DQ[31:16] one beat off),
#             prints the memtest lines, always succeeds
#   e24-soc-osbi  OpenSBI boot on the board PD system: stub ROM of
#             hw/sim/tests/opensbi (make -C hw/sim opensbi-stub), OSBI_FW
#             (default sw/opensbi fw_payload.bin) preloaded into the SDRAM
#             model, runs to "SRST returned" of the test payload
#             (soc/tb_soc.sv +osbi, "E24O RESULT: PASS"); SOC_OSBI_MAXCYC
#   clean
#
# Controller parameters of e24: the 'set_instance_parameter_value sdram'
# lines after 'add_instance sdram sdr_ctrl' in the board system script
# (sdram_params.tcl, extracted here), so e24 and the board use the same
# controller settings.
# The AXI issuing capabilities of axi_tb_port (read / write / combined)
# are taken from m_axi_mem in hw/ip/vexii/vexii_axi_hw.tcl; the testbench
# master uses the same limits (Verilator -G).
# AXI_IC=<n>: experiment, read and combined issuing capability <n> instead
# (build/sdram-f<SYS_HZ>-ic<n>/).
# The systems are generated with qsys-generate --simulation=VERILOG; the
# sources are copied to vsrc/ by prep_sources.py (copy of
# hw/sim/e12/prep_sources.py: removes the awlock/arlock concurrent
# assertion of the AXI master NI, unsupported by Verilator 5.020).
#
# Variables: AXI_MS (axi run length, ms), SEED,
#            SYS_HZ (system clock in Hz; default: the default of
#            hw/AtumVexii/src/qsys/system.tcl, 'env_or SYS_HZ <n>'): clock
#            rate of the controller (e24.tcl clock bridge, the board system
#            via qsys-script --cmd 'set ::SYS_HZ'), testbench clock period
#            and sdram_model TCK_PS = round(1e12 / SYS_HZ); build
#            directories get the suffix -f<SYS_HZ>.
#            e24-soc boot ROM: bootrom-125.{hex,mem} for SYS_HZ=125000000,
#            else bootrom.{hex,mem} (override: SOC_ROM=<name without
#            extension in hw/bootrom>); the ROM banner must report CPU_HZ =
#            SYS_HZ.
#
###################################################################

REPO        := $(abspath $(CURDIR)/../../..)
BUILD_ROOT  := $(REPO)/hw/sim/build
SOC_TCL     := $(REPO)/hw/AtumVexii/src/qsys/system.tcl
SYS_HZ_DEF  := $(shell sed -nE 's/^set SYS_HZ +\[env_or SYS_HZ ([0-9]+)\].*/\1/p' $(SOC_TCL))
SYS_HZ      ?= $(SYS_HZ_DEF)
TCK_PS      := $(shell awk 'BEGIN { printf "%d", 1e12 / $(SYS_HZ) + 0.5 }')
SOC_ROM     ?= $(if $(filter 125000000,$(SYS_HZ)),bootrom-125,bootrom)
AXI_IC      ?=
VEXII_HW    := $(REPO)/hw/ip/vexii/vexii_axi_hw.tcl
ic_prop      = $(shell sed -n 's/^set_interface_property m_axi_mem $(1)IssuingCapability \([0-9]*\)$$/\1/p' $(VEXII_HW))
AXI_RD_IC   := $(or $(AXI_IC),$(call ic_prop,read))
AXI_WR_IC   := $(call ic_prop,write)
AXI_COMB_IC := $(or $(AXI_IC),$(call ic_prop,combined))
BUILD       := $(BUILD_ROOT)/sdram-f$(SYS_HZ)$(if $(AXI_IC),-ic$(AXI_IC))
SDRC_IP     := $(REPO)/hw/ip/sdr_ctrl
SDRC_HW     := $(SDRC_IP)/sdr_ctrl_hw.tcl
SOC_BUILD   := $(BUILD_ROOT)/sdram-soc-f$(SYS_HZ)
BOOTROM     := $(REPO)/hw/bootrom
VEXII_IP    := $(REPO)/hw/ip/vexii
SOC_MAXCYC  ?= 60000000

QUARTUS_ROOTDIR ?= $(HOME)/altera_pro/26.3/quartus
PD_BIN      := $(abspath $(QUARTUS_ROOTDIR)/../qsys/bin)
PD_FAMILY   ?= Agilex 3
PD_PART     ?= A3CZ135BB18AE7S
PD_SEARCH   := $(BUILD)/axi_tb_port,$(SDRC_IP),$$
SOC_SEARCH  := $(VEXII_IP),$(SDRC_IP),$$
# sdr_ctrl parameter lines of the board system (block after
# 'add_instance sdram sdr_ctrl', up to the first line of another kind)
SDRAM_PARAMS_AWK := '/^add_instance sdram sdr_ctrl *$$/ { on = 1; next } \
	on && /^set_instance_parameter_value sdram / { print; next } \
	on && !/^[ \t]*(\#.*)?$$/ { on = 0 }'

VERILATOR   ?= verilator
VFLAGS      := --binary --timing -j 0 -O2 --assert -Wno-fatal -Wno-lint -Wno-style \
               -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN -Wno-INITIALDLY -Wno-SYMRSVDWORD

AXI_MS      ?= 66
SEED        ?= 1

STAMP       := $(BUILD)/.generated

ifeq ($(SYS_HZ_DEF),)
$(error SYS_HZ default not found in $(SOC_TCL))
endif
ifeq ($(filter-out 0,$(TCK_PS)),)
$(error bad SYS_HZ=$(SYS_HZ))
endif

.PHONY: e24 e24-axi e24-gen e24-soc e24-soc-fault e24-soc-osbi clean

e24: e24-axi

e24-gen: $(STAMP)

$(STAMP): e24.tcl prep_sources.py $(SOC_TCL) $(VEXII_HW) axi_tb_port/axi_tb_port_hw.tcl axi_tb_port/axi_tb_port.v \
          $(SDRC_IP)/sdr_ctrl.v $(SDRC_HW)
	test -n "$(BUILD)" && rm -rf "$(BUILD)/ip" "$(BUILD)/e24" "$(BUILD)/vsrc" "$(BUILD)/axi"
	mkdir -p $(BUILD)
	awk $(SDRAM_PARAMS_AWK) $(SOC_TCL) > $(BUILD)/sdram_params.tcl
	grep -q '^set_instance_parameter_value sdram CAS_LAT ' $(BUILD)/sdram_params.tcl
	sed 's/^\(set_instance_parameter_value clk EXPLICIT_CLOCK_RATE\) 125000000$$/\1 $(SYS_HZ)/' e24.tcl > $(BUILD)/e24.tcl
	grep -q '^set_instance_parameter_value clk EXPLICIT_CLOCK_RATE $(SYS_HZ)$$' $(BUILD)/e24.tcl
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
	grep -q '/sdr_ctrl.v$$' $(BUILD)/files.f
	@touch $@

# declared maximumPendingReadTransactions of s1 for the e24 instance
# (../scripts/sdrc_maxpend.py; 0 = form not recognised, check off);
# expanded in the recipe, after sdram_params.tcl exists
MAXPEND_DECL = $(shell python3 $(REPO)/hw/sim/scripts/sdrc_maxpend.py $(SDRC_HW) $(wildcard $(BUILD)/sdram_params.tcl))

$(BUILD)/axi/Vtb_axi: $(STAMP) tb_axi.sv sdram_model.sv altera_syncram_dp.v
	mkdir -p $(BUILD)/axi
	$(VERILATOR) $(VFLAGS) --top-module tb_axi -Mdir $(BUILD)/axi -o Vtb_axi \
		-GRD_IC=$(AXI_RD_IC) -GWR_IC=$(AXI_WR_IC) -GCOMB_IC=$(AXI_COMB_IC) -GTCK_PS=$(TCK_PS) \
		-GMAXPEND_DECL=$(MAXPEND_DECL) \
		$(CURDIR)/altera_syncram_dp.v -f $(BUILD)/files.f $(CURDIR)/sdram_model.sv $(CURDIR)/tb_axi.sv \
		> $(BUILD)/axi/verilator.txt 2>&1 || { tail -50 $(BUILD)/axi/verilator.txt; exit 1; }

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
              $(SDRC_IP)/sdr_ctrl.v $(SDRC_HW)
	test -n "$(SOC_BUILD)" && rm -rf "$(SOC_BUILD)/ip" "$(SOC_BUILD)/atum_soc" "$(SOC_BUILD)/vsrc" "$(SOC_BUILD)/obj"
	mkdir -p $(SOC_BUILD)
	python3 soc/gen_soc_tcl.py $(SOC_TCL) $(SOC_BUILD)/atum_soc.tcl
	cp $(BOOTROM)/$(SOC_ROM).hex $(SOC_BUILD)/bootrom.hex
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
	grep -q '/sdr_ctrl.v$$' $(SOC_BUILD)/files.f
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

# OpenSBI boot on the board PD system (stub ROM + preloaded fw_payload)
OSBI_FW         ?= $(REPO)/sw/opensbi/build/platform/generic/firmware/fw_payload.bin
OSBI_STUB       := $(REPO)/hw/sim/build/prog/opensbi_stub.bin
SOC_OSBI_MAXCYC ?= 40000000

$(OSBI_STUB): $(REPO)/hw/sim/tests/opensbi/stub.S
	$(MAKE) -C $(REPO)/hw/sim opensbi-stub

$(SOC_BUILD)/opensbi_stub.mem: $(OSBI_STUB)
	{ echo '@0'; od -An -v -tx4 -w4 $< | tr -d ' '; } > $@

e24-soc-osbi: $(SOC_BUILD)/obj/Vtb_soc $(SOC_BUILD)/opensbi_stub.mem
	test -f $(OSBI_FW)
	cd $(SOC_BUILD) && ./obj/Vtb_soc +rom=$(SOC_BUILD)/opensbi_stub.mem +osbi +ddr_load=$(OSBI_FW) \
		+maxcyc=$(SOC_OSBI_MAXCYC) > sim-osbi.txt 2>&1; \
		rc=$$?; cat sim-osbi.txt; test $$rc -eq 0
	@grep -q '^E24O RESULT: PASS$$' $(SOC_BUILD)/sim-osbi.txt
	@echo "e24-soc-osbi: PASS (SYS_HZ=$(SYS_HZ), fw $(OSBI_FW))"

clean:
	test -n "$(BUILD_ROOT)" && rm -rf "$(BUILD_ROOT)/sdram" $(wildcard $(BUILD_ROOT)/sdram-*)
