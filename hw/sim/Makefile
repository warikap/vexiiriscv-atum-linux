###################################################################
#
# Simulation targets
#
#   e12-pd   E1.2-V: vexii_axi Platform Designer component in a PD test
#            system, simulated with Verilator: the CPU netlist + wrapper and
#            the generated PD interconnect (AXI4 master NI, burst adapter,
#            AXI4-Lite NI, IRQ mapper, reset controllers) and the real
#            altera_16550_uart; on-chip memories use a behavioural
#            altera_syncram (e12/altera_syncram_model.v).
#            The system is hw/ip/vexii/test/pd_check.tcl renamed to pd_sim
#            with a 64 KiB RAM on m_axi_mem (more than the 8 KiB D$, so
#            that lines are evicted), generated with
#            qsys-generate --simulation=VERILOG into build/e12/.
#            Exit code 0 = PASS.
#   e12-gen  only (re)generate the PD simulation model
#   clean    remove the build products of this Makefile (build/sdram* of
#            hw/sim/sdram are not touched)
#
# E2.3: SoC model on the component top vexii_axi (tb/tb_soc.cpp), C++
# slave models on the Atum memory map: on-chip ROM/RAM 32 KiB @ 0 (init
# from hw/bootrom/bootrom.mem), altera_16550_uart @ 0x9200_0000 (+0,
# stride 4, level irq -> PLIC #1), PIO in/out @ 0x9400_0000/0x9401_0000
# (bit 3 = soft reset -> SoC reset model), SDR SDRAM 64 MiB @ 0x8000_0000
# (AXI4, in-order responses as behind the PD Avalon slave).
#   model-soc      build build/model_soc/Vvexii_axi
#   rom            boot ROM rebuilt from hw/bootrom into build/rom (only
#                  to compare with the tracked ROM image; the tests run the
#                  tracked image). ROM_CPU_HZ / ROM_UART_BAUD (empty = the
#                  bootrom Makefile defaults) select the clock / console
#                  rate of the rebuild
#   rom-var        boot ROM with CPU_HZ=$(VAR_HZ) UART_BAUD=$(VAR_BAUD) into
#                  build/rom-<VAR_HZ>-<VAR_BAUD> (test-rom-variants)
#   hello          hw/bootrom/examples/hello built into build/hello
#   soc-progs      bare-metal test programs tests/{timer,plic,mtopi}
#   test           every test of TESTS (rc 0 = PASS), logs build/logs/
#   test-qspi      E6.2/E6.4 QSPI boot tests QSPI_TESTS (tests/qspi.sh):
#                  qspi-boot qspi-chunk qspi-diag qspi-empty qspi-err-open qspi-timeout qspi-badcrc qspi-sw0
#                  qspi-nodev qspi-preopen qspi-opensbi; mailbox / SDM /
#                  flash model in tb/tb_soc.cpp (+flash=, +sw=, +mbx_*)
#   mbx-progs      mailbox model self-test programs (tests/mbx, test-mbx-model,
#                  part of TESTS)
#   run-rom        interactive run: SW=<n> FLASH=<image> FLASH_OFF=<offset>
#                  RUN_ARGS=<plusargs> MAX_CYCLES=<n>
#   test-<name>    one test (tests/run.sh <name>): rom-banner rom-hello
#                  rom-neg rom-load rom-reset axi-w-before-aw timer plic
#                  mtopi opensbi opensbi-reboot (E4-VS),
#                  rom-variants (not in TESTS: ROM clock / console rate
#                  variants ROM_VARIANTS, see tests/run.sh)
#   opensbi-stub   stub ROMs of test-opensbi* (tests/opensbi/stub.S)
#   opensbi-variants  OpenSBI built from a copy of sw/opensbi in
#                  build/osbi-copy: default options (reproducibility of
#                  OSBI_FW) and PAYLOAD_SRST=reboot (test-opensbi-reboot)
# Parameters: TESTS="...", JITTER=1 (random AXI ready/valid delays in all
# runs), TRACE=1 (FST per run), ROM_IMG=<file>, OSBI_FW=<fw_payload.bin>,
# OSBI_VARIANTS="base jitter ooo jitter-ooo" (bus variants of
# test-opensbi), ROM_CPU_HZ=<Hz> ROM_UART_BAUD=<bd> (clock / console rate
# the ROM image ROM_IMG was built for; default: the bootrom Makefile
# defaults, or variants.mk VARIANT_125_* for bootrom-125.mem),
# ROM_VARIANTS="<Hz>:<bd> ..." (test-rom-variants), OSBI_DTB=<dtb> (DTB
# embedded in OSBI_FW, default <OpenSBI build>/atum-vexii.dtb: timer and
# console expectations of test-opensbi), OSBI_MAX_CYCLES=<n> (timeout per OpenSBI run, default
# 200000000), OSBI_TX_CYCLES=<n> (fast console: fixed UART character time
# in cycles instead of 16 x divisor x 10; the divisor programmed by
# OpenSBI is still checked)
#
###################################################################

REPO        := $(abspath $(CURDIR)/../..)
VEXII_IP    := $(REPO)/hw/ip/vexii
BUILD       := $(CURDIR)/build

QUARTUS_ROOTDIR ?= $(HOME)/altera_pro/26.3/quartus
PD_BIN      := $(abspath $(QUARTUS_ROOTDIR)/../qsys/bin)
PD_FAMILY   ?= Agilex 3
PD_PART     ?= A3CZ135BB18AE7S

VERILATOR   ?= verilator
CROSS       ?= riscv64-unknown-elf-
MARCH       := -march=rv32ima_zicsr_zifencei -mabi=ilp32

E12         := $(BUILD)/e12
E12_SYS     := pd_sim
E12_RAM     := 65536
E12_STAMP   := $(E12)/.generated
E12_MAXCYC  ?= 3000000

.PHONY: e12-pd e12-gen clean

###################################################################
# E1.2-V
###################################################################

e12-gen: $(E12_STAMP)

# pd_check.tcl with the system renamed and the RAM size changed (the only
# two differences; both edits are checked)
$(E12_STAMP): $(VEXII_IP)/test/pd_check.tcl $(VEXII_IP)/vexii_axi_hw.tcl \
              $(VEXII_IP)/src/vexii_axi.v $(VEXII_IP)/src/vexii_rams.v \
              $(VEXII_IP)/rtl/VexiiAtum.v
	rm -rf $(E12)
	mkdir -p $(E12)
	sed -e 's/pd_check/$(E12_SYS)/g' \
	    -e 's/^\(set_instance_parameter_value ram memorySize\) 4096$$/\1 $(E12_RAM)/' \
	    $(VEXII_IP)/test/pd_check.tcl > $(E12)/$(E12_SYS).tcl
	grep -q '^set_instance_parameter_value ram memorySize $(E12_RAM)$$' $(E12)/$(E12_SYS).tcl
	grep -q '^create_system $(E12_SYS)$$' $(E12)/$(E12_SYS).tcl
	cd $(E12) && export QUARTUS_ROOTDIR=$(QUARTUS_ROOTDIR) \
		PATH=$(QUARTUS_ROOTDIR)/bin:$(PD_BIN):$$PATH && \
		$(PD_BIN)/qsys-script --script=$(E12)/$(E12_SYS).tcl --search-path='$(VEXII_IP),$$' \
			--quartus-project=none > script.txt 2>&1 || { cat script.txt; exit 1; } && \
		$(PD_BIN)/qsys-generate $(E12_SYS).qsys --simulation=VERILOG --search-path='$(VEXII_IP),$$' \
			--quartus-project=none --family='$(PD_FAMILY)' --part=$(PD_PART) \
			> generate.txt 2>&1 || { cat generate.txt; exit 1; }
	@if grep -q 'Error' $(E12)/script.txt $(E12)/generate.txt; then \
		grep 'Error' $(E12)/script.txt $(E12)/generate.txt; exit 1; fi
	@touch $@

# Test program (runs from the "ROM" at 0)
$(E12)/test.elf: e12/test.S e12/link.ld $(E12_STAMP)
	$(CROSS)gcc $(MARCH) -nostdlib -nostartfiles -T e12/link.ld -o $@ e12/test.S
	$(CROSS)objdump -d $@ > $(E12)/test.lst

$(E12)/test.hex: $(E12)/test.elf
	$(CROSS)objcopy -O binary $< $(E12)/test.bin
	od -An -v -tx4 -w4 $(E12)/test.bin | tr -d ' ' > $@

# Verilator model: generated simulation sources (sim/ directories, one copy
# of each file name, see e12/prep_sources.py), the behavioural
# altera_syncram / altsyncram and the testbench. --assert keeps the
# assertions of the PD master NIs (issuing capability) active.
$(E12)/obj/Vtb_top: $(E12_STAMP) e12/tb_top.sv e12/altera_syncram_model.v e12/prep_sources.py
	rm -rf $(E12)/vsrc $(E12)/obj
	python3 e12/prep_sources.py $(E12) $(E12)/vsrc $(E12)/files.f
	$(VERILATOR) --binary --timing -j 0 -O2 --assert -Wno-fatal -Wno-lint -Wno-style \
		-Wno-TIMESCALEMOD -Wno-MULTIDRIVEN -Wno-INITIALDLY -Wno-SYMRSVDWORD \
		--top-module tb_top -Mdir $(E12)/obj -o Vtb_top \
		$(CURDIR)/e12/altera_syncram_model.v -f $(E12)/files.f $(CURDIR)/e12/tb_top.sv \
		> $(E12)/verilator.txt 2>&1 || { tail -50 $(E12)/verilator.txt; exit 1; }

# Issuing capabilities declared by the component (checked against the
# peaks measured by the testbench)
HW_TCL      := $(VEXII_IP)/vexii_axi_hw.tcl
hw_prop      = $(shell sed -n 's/^set_interface_property $(1) $(2) \([0-9]*\)$$/\1/p' $(HW_TCL))
E12_CAPS     = +mcap_rd=$(call hw_prop,m_axi_mem,readIssuingCapability) \
               +mcap_wr=$(call hw_prop,m_axi_mem,writeIssuingCapability) \
               +mcap_tot=$(call hw_prop,m_axi_mem,combinedIssuingCapability) \
               +pcap_rd=$(call hw_prop,m_axi_periph,readIssuingCapability) \
               +pcap_wr=$(call hw_prop,m_axi_periph,writeIssuingCapability)

# Assertion failures of the PD IP are logged, not fatal (+verilator+error+limit),
# and counted: PASS needs the testbench PASS and no assertion failure.
e12-pd: $(E12)/obj/Vtb_top $(E12)/test.hex
	cd $(E12) && ./obj/Vtb_top +verilator+error+limit+1000000 +rom=$(E12)/test.hex \
		+maxcyc=$(E12_MAXCYC) $(E12_CAPS) 2>&1 | tee $(E12)/sim.txt
	@n=$$(grep -c 'Assertion failed' $(E12)/sim.txt); \
	echo "PD IP assertion failures: $$n"; \
	if [ $$n -ne 0 ]; then grep -m1 'Assertion failed' $(E12)/sim.txt; fi; \
	if [ $$n -eq 0 ] && grep -q '^E12 RESULT: PASS$$' $(E12)/sim.txt; then \
		echo "e12-pd: PASS"; else echo "e12-pd: FAIL"; exit 1; fi

clean:
	rm -rf $(BUILD)/e12 $(BUILD)/model_soc $(BUILD)/model_soc.build.log $(BUILD)/prog \
		$(BUILD)/rom $(BUILD)/rom-133 $(BUILD)/rom-[0-9]* $(BUILD)/hello $(BUILD)/logs $(BUILD)/frames $(BUILD)/osbi-copy

###################################################################
# E2.3: SoC model (tb/tb_soc.cpp) and tests (tests/run.sh)
###################################################################

SHELL       := /bin/bash
ROM_SRC     := $(REPO)/hw/bootrom
NETLIST     := $(VEXII_IP)/rtl/VexiiAtum.v
RAMS        := $(VEXII_IP)/src/vexii_rams.v
WRAPPER     := $(VEXII_IP)/src/vexii_axi.v
SOC_DIR     := $(BUILD)/model_soc
SOC_MODEL   := $(SOC_DIR)/Vvexii_axi
JITTER      ?= 0
TRACE       ?= 0
ROM_IMG     ?= $(ROM_SRC)/bootrom.mem
ROM_CPU_HZ  ?=
ROM_UART_BAUD ?=
ROM_VARIANTS ?=
VAR_HZ      ?=
VAR_BAUD    ?=
OSBI_DTB    ?=
OSBI_FW     ?= $(REPO)/sw/opensbi/build/platform/generic/firmware/fw_payload.bin
OSBI_VARIANTS ?=
OSBI_MAX_CYCLES ?=
OSBI_TX_CYCLES ?=
TESTS       ?= rom-banner rom-hello rom-neg rom-load rom-reset axi-w-before-aw timer plic mtopi opensbi opensbi-reboot \
               mbx-model
QSPI_TESTS  ?= qspi-boot qspi-chunk qspi-diag qspi-empty qspi-err-open qspi-timeout qspi-badcrc qspi-sw0 qspi-nodev qspi-preopen qspi-opensbi
TEST_NAMES  := $(sort $(TESTS) rom-banner rom-hello rom-neg rom-load rom-reset axi-w-before-aw \
               timer plic mtopi opensbi opensbi-reboot rom-variants mbx-model $(QSPI_TESTS))

SOC_VFLAGS  := --cc --exe --build -j 0 -O3 --x-assign fast --x-initial fast \
               --trace-fst --top-module vexii_axi -Wno-fatal -Wno-lint -Wno-style \
               -CFLAGS "-O2 -std=c++17" -Mdir $(SOC_DIR) -o Vvexii_axi

.PHONY: model-soc rom rom-var hello soc-progs opensbi-stub test FORCE

model-soc: $(SOC_MODEL)

$(SOC_MODEL): tb/tb_soc.cpp $(NETLIST) $(RAMS) $(WRAPPER)
	@mkdir -p $(SOC_DIR)
	$(VERILATOR) $(SOC_VFLAGS) $(RAMS) $(NETLIST) $(WRAPPER) $(CURDIR)/tb/tb_soc.cpp > $(SOC_DIR).build.log 2>&1 \
		|| { tail -40 $(SOC_DIR).build.log; exit 1; }
	@echo "model: $@"

# Boot ROM rebuilt from the sources into build/ (hw/bootrom is not written)
rom: FORCE
	$(MAKE) -s -C $(ROM_SRC) BUILD=$(BUILD)/rom \
		$(if $(ROM_CPU_HZ),CPU_HZ=$(ROM_CPU_HZ)) $(if $(ROM_UART_BAUD),UART_BAUD=$(ROM_UART_BAUD)) \
		$(BUILD)/rom/bootrom.elf $(BUILD)/rom/bootrom.bin $(BUILD)/rom/bootrom.mem

ROM_VAR_DIR := $(BUILD)/rom-$(VAR_HZ)-$(VAR_BAUD)
rom-var: FORCE
	@test -n "$(VAR_HZ)" -a -n "$(VAR_BAUD)" || { echo "rom-var: VAR_HZ and VAR_BAUD required"; exit 1; }
	$(MAKE) -s -C $(ROM_SRC) BUILD=$(ROM_VAR_DIR) CPU_HZ=$(VAR_HZ) UART_BAUD=$(VAR_BAUD) \
		$(ROM_VAR_DIR)/bootrom.elf $(ROM_VAR_DIR)/bootrom.bin $(ROM_VAR_DIR)/bootrom.mem

hello: FORCE
	$(MAKE) -s -C $(ROM_SRC)/examples/hello BUILD=$(BUILD)/hello $(BUILD)/hello/hello.elf $(BUILD)/hello/hello.bin

SOC_PROGS   := timer plic mtopi
SOC_PFLAGS  := $(MARCH) -nostdlib -nostartfiles -static -T tests/soc.ld -Wl,--no-warn-rwx-segments

define SOC_PROG_RULE
$(BUILD)/prog/$(1).bin: tests/$(1)/$(1).S tests/soc.inc tests/soc.ld
	@mkdir -p $(BUILD)/prog
	$(CROSS)gcc $(SOC_PFLAGS) tests/$(1)/$(1).S -o $(BUILD)/prog/$(1).elf
	$(CROSS)objcopy -O binary $(BUILD)/prog/$(1).elf $$@
	$(CROSS)objdump -d -M no-aliases $(BUILD)/prog/$(1).elf > $(BUILD)/prog/$(1).lst
endef
$(foreach p,$(SOC_PROGS),$(eval $(call SOC_PROG_RULE,$(p))))

soc-progs: $(foreach p,$(SOC_PROGS),$(BUILD)/prog/$(p).bin)

# E6.2: self-test of the mailbox / SDM / QSPI flash model (tests/mbx), one
# build per QSPI_READ limit (MAX_WORDS = +mbx_max_words of the run)
MBX_CFLAGS  := $(MARCH) -O2 -ffreestanding -nostdlib -nostartfiles -static -T tests/mbx/mbx.ld \
               -Wl,--no-warn-rwx-segments -Wall -Wextra
$(BUILD)/prog/mbx-%.bin: tests/mbx/mbx.c tests/mbx/start.S tests/mbx/mbx.ld
	@mkdir -p $(BUILD)/prog
	$(CROSS)gcc $(MBX_CFLAGS) -DMAX_WORDS=$*u tests/mbx/start.S tests/mbx/mbx.c -o $(BUILD)/prog/mbx-$*.elf
	$(CROSS)objcopy -O binary $(BUILD)/prog/mbx-$*.elf $@
mbx-progs: $(BUILD)/prog/mbx-256.bin $(BUILD)/prog/mbx-1024.bin

opensbi-stub: $(BUILD)/prog/opensbi_stub.bin $(BUILD)/prog/opensbi_stub_led.bin

$(BUILD)/prog/opensbi_stub.bin: tests/opensbi/stub.S tests/soc.ld
	@mkdir -p $(BUILD)/prog
	$(CROSS)gcc $(SOC_PFLAGS) $< -o $(BUILD)/prog/opensbi_stub.elf
	$(CROSS)objcopy -O binary $(BUILD)/prog/opensbi_stub.elf $@

# Stub that leaves LED[3:1] = 0b101 in the output PIO before the jump
$(BUILD)/prog/opensbi_stub_led.bin: tests/opensbi/stub.S tests/soc.ld
	@mkdir -p $(BUILD)/prog
	$(CROSS)gcc $(SOC_PFLAGS) -DSTUB_PIO_OUT=0x5 $< -o $(BUILD)/prog/opensbi_stub_led.elf
	$(CROSS)objcopy -O binary $(BUILD)/prog/opensbi_stub_led.elf $@

# OpenSBI variants for test-opensbi-reboot, built from a copy of sw/opensbi
# (+ sw/dts, tools/uart_load.py) in build/osbi-copy: the patch step of
# sw/opensbi/Makefile checks out its upstream/ tree, so sw/ is never built
# in place. Two builds of the copy:
#   build-shutdown  default options: must be byte-identical to OSBI_FW
#                   (the copy reproduces the image under test)
#   build-reboot    PAYLOAD_SRST=reboot (payload ends with SBI SRST cold reboot)
OSBI_COPY   := $(BUILD)/osbi-copy
.PHONY: opensbi-variants
opensbi-variants:
	rm -rf $(OSBI_COPY)
	mkdir -p $(OSBI_COPY)/sw $(OSBI_COPY)/tools
	rsync -a --exclude=/build $(REPO)/sw/opensbi/ $(OSBI_COPY)/sw/opensbi/
	cp -a $(REPO)/sw/dts $(OSBI_COPY)/sw/dts
	cp -a $(REPO)/tools/uart_load.py $(OSBI_COPY)/tools/
	$(MAKE) -C $(OSBI_COPY)/sw/opensbi BUILD=$(OSBI_COPY)/build-shutdown opensbi check-isa
	$(MAKE) -C $(OSBI_COPY)/sw/opensbi BUILD=$(OSBI_COPY)/build-reboot PAYLOAD_SRST=reboot opensbi check-isa

# Every test runs to the end; the target fails if any test failed
test: model-soc
	@rc=0; for t in $(TESTS); do \
		$(MAKE) --no-print-directory test-$$t JITTER=$(JITTER) TRACE=$(TRACE) || { rc=1; echo "*** test-$$t: FAIL"; }; \
	done; \
	if [ $$rc -eq 0 ]; then echo "test (JITTER=$(JITTER)): PASS"; else echo "test (JITTER=$(JITTER)): FAIL"; exit 1; fi

# E6.2: QSPI boot tests of the boot ROM (QSPI_TESTS, tests/qspi.sh)
.PHONY: test-qspi run-rom
test-qspi: model-soc
	@rc=0; for t in $(QSPI_TESTS); do \
		$(MAKE) --no-print-directory test-$$t || { rc=1; echo "*** test-$$t: FAIL"; }; \
	done; \
	if [ $$rc -eq 0 ]; then echo "test-qspi: PASS"; else echo "test-qspi: FAIL"; exit 1; fi

# Interactive run of a ROM image on the SoC model: SW=<SW[1:0]>,
# FLASH=<file> loaded at FLASH_OFF (default 0x400000), RUN_ARGS=<plusargs>
SW          ?= 0
FLASH       ?=
FLASH_OFF   ?= 0x400000
RUN_ARGS    ?=
run-rom: model-soc
	$(SOC_MODEL) +rom=$(ROM_IMG) +sw=$(SW) $(if $(FLASH),+flash=$(FLASH)@$(FLASH_OFF)) \
		+max_cycles=$(or $(MAX_CYCLES),100000000) +expect=__never__ $(RUN_ARGS)

$(addprefix test-,$(TEST_NAMES)): test-%: FORCE
	BUILD="$(BUILD)" MAKE="$(MAKE)" CROSS="$(CROSS)" JITTER=$(JITTER) TRACE=$(TRACE) ROM_IMG="$(ROM_IMG)" \
	ROM_CPU_HZ="$(ROM_CPU_HZ)" ROM_UART_BAUD="$(ROM_UART_BAUD)" ROM_VARIANTS="$(ROM_VARIANTS)" OSBI_DTB="$(OSBI_DTB)" \
	OSBI_FW="$(OSBI_FW)" OSBI_VARIANTS="$(OSBI_VARIANTS)" OSBI_MAX_CYCLES="$(OSBI_MAX_CYCLES)" \
	OSBI_TX_CYCLES="$(OSBI_TX_CYCLES)" tests/run.sh $*

FORCE:
