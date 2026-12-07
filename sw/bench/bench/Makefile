###############################################################################
# Bare-metal Dhrystone 2.1 and CoreMark for RISC-V soft cores on FPGA boards.
# Images are linked for cached memory at 0x80000000 and loaded by the boot ROM
# of the SoC over the UART (tools/uart_load.py).
#
#   PLATFORM=<board>/<core>   e.g. arty-a7-35/vexiiriscv (boards/<board>/<core>/)
#   PLATFORM=vexii            alias of arty-a7-35/vexiiriscv (81.25 MHz, UART16550)
#   PLATFORM=brisv            alias of arty-a7-35/biriscv (40.625 MHz, UART-Lite)
#
#   make [PLATFORM=...]       fetch + all images + check-isa + frames
#   make both                 the same for both Arty A7-35 platforms
#   make fetch                upstream sources into upstream/ (pinned)
#   make check-isa            no C/F/D/A in the ELF files
#   make frames               uart_load.py --dry-run: one frame each
#   make clean | distclean    remove build/ | build/ and upstream/
#
# Images (build/<platform name>/):
#   dhrystone.elf         -O2 -fno-inline  standard (Weicker ground rules:
#                                          no procedure merging)
#   dhrystone_inline.elf  -O2              GCC inlines Proc_*/Func_* within
#                                          dhry_1.c / dhry_2.c (not compliant)
#   dhrystone_o3.elf      -O3 -fno-inline
#   coremark.elf          -O2              standard
#   coremark_o3.elf       -O3
# Every image prints a final machine-readable line
#   BENCH: name=... platform=... variant=... cycles=... iters=... hz=...
#          secs=... result=... (dmips=... dmips_mhz=... | cm_mhz=...)
#          valid=0|1 time_ok=0|1 flags="..."
#
# Load (boot ROM waiting on the UART):
#   tools/uart_load.py --term bench/build/vexii/coremark.elf
#   tools/uart_load.py --single --term bench/build/brisv/coremark.elf
#
# Options:
#   DHRY_RUNS=<n>         Dhrystone runs (default per platform, >= 10 s)
#   CM_ITERATIONS=<n>     CoreMark iterations (default per platform)
#   CROSS_COMPILE=riscv64-unknown-elf-
###############################################################################

TOP            := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
REPO           := $(abspath $(TOP)/..)
UPSTREAM       := $(TOP)/upstream

PLATFORM       ?= vexii

# Short aliases of the Arty A7-35 platforms
PLATFORM_ALIAS_vexii := arty-a7-35/vexiiriscv
PLATFORM_ALIAS_brisv := arty-a7-35/biriscv
PLATFORM_PATH  := $(or $(PLATFORM_ALIAS_$(PLATFORM)),$(PLATFORM))
BOARD_DIR      := $(REPO)/boards/$(PLATFORM_PATH)

ifeq ($(wildcard $(BOARD_DIR)/platform.mk),)
$(error PLATFORM=$(PLATFORM): no $(BOARD_DIR)/platform.mk (use vexii, brisv or <board>/<core>))
endif
# PLATFORM_NAME, CPU_HZ, DHRY_RUNS ?=, CM_ITERATIONS ?=, LOAD_FLAGS
include $(BOARD_DIR)/platform.mk
PLAT_DEF       := -I$(BOARD_DIR)

BUILD          ?= $(TOP)/build/$(PLATFORM_NAME)

CROSS_COMPILE  ?= riscv64-unknown-elf-
CC             := $(CROSS_COMPILE)gcc
OBJCOPY        := $(CROSS_COMPILE)objcopy
OBJDUMP        := $(CROSS_COMPILE)objdump
SIZE           := $(CROSS_COMPILE)size
READELF        := $(CROSS_COMPILE)readelf

# Common code generation flags of all cores (A is not used by the
# benchmarks, biRISC-V has no A): -O2 -march=rv32im_zicsr -mabi=ilp32
ARCH           := -march=rv32im_zicsr -mabi=ilp32

# Pinned upstream sources
# CoreMark: github.com/eembc/coremark "update files md5" (2022-06-15,
# v1.01-56), the last commit whose coremark.md5 matches the core files
# ('make check' of the EEMBC run rules); later commits change only docs,
# CI and a comment in coremark.h
CM_URL         := https://github.com/eembc/coremark.git
CM_SHA         := 9d07b05523c16754a214a40224018a4ee908e091
CM_SRC         := $(UPSTREAM)/coremark
CM_PATCHES     := $(sort $(wildcard $(TOP)/patches/coremark/*.patch))
CM_STAMP       := $(UPSTREAM)/.coremark-$(CM_SHA)
# Dhrystone 2.1 (C), Reinhold P. Weicker, netlib shell archive
DHRY_URL       := https://www.netlib.org/benchmark/dhry-c
DHRY_SHA256    := 038a7e9169787125c3451a6c941f3aca5db2d2f3863871afcdce154ef17f4e3e
DHRY_SRC       := $(UPSTREAM)/dhrystone
DHRY_STAMP     := $(UPSTREAM)/.dhrystone-$(DHRY_SHA256)

# HAL and mini libc: always -O2, freestanding (strcpy/strcmp/memcpy are
# called from the measured Dhrystone loop, the same code on every core)
HAL_CFLAGS     := $(ARCH) -O2 -g -ffreestanding -fno-builtin \
                  -fno-tree-loop-distribute-patterns -std=gnu11 \
                  -Wall -Wextra -Werror $(PLAT_DEF) -DCPU_HZ=$(CPU_HZ)u \
                  -I$(TOP)/common
ASFLAGS        := $(ARCH) -g
LDFLAGS        := $(ARCH) -nostdlib -nostartfiles -static \
                  -T $(TOP)/common/bench.ld -Wl,--gc-sections \
                  -Wl,--no-warn-rwx-segments

HAL_SRCS       := $(TOP)/common/hal.c $(TOP)/common/libc.c
HAL_OBJS       := $(BUILD)/hal/start.o $(BUILD)/hal/hal.o $(BUILD)/hal/libc.o

CHECK_ISA      := $(TOP)/scripts/check_isa.sh
UNSHAR         := $(TOP)/scripts/unshar_dhry.py
UART_LOAD      := $(REPO)/tools/uart_load.py

DHRY_C         := $(DHRY_SRC)/dhry_1.c $(DHRY_SRC)/dhry_2.c
DHRY_PORT      := $(TOP)/dhrystone/dhry_port.c
CM_C           := $(addprefix $(CM_SRC)/,core_list_join.c core_main.c \
                    core_matrix.c core_state.c core_util.c)
CM_PORT        := $(TOP)/coremark/core_portme.c $(CM_SRC)/barebones/ee_printf.c

IMAGES         := dhrystone dhrystone_inline dhrystone_o3 coremark coremark_o3
ELFS           := $(foreach i,$(IMAGES),$(BUILD)/$(i).elf)
BINS           := $(ELFS:.elf=.bin)
FRAMES         := $(ELFS:.elf=.frame)

.PHONY: all both fetch images check-isa frames sizes clean distclean

all: images check-isa frames sizes

both:
	$(MAKE) -C $(TOP) PLATFORM=vexii all
	$(MAKE) -C $(TOP) PLATFORM=brisv all

images: $(ELFS) $(BINS)

###############################################################################
# Upstream sources
###############################################################################
fetch: $(CM_STAMP) $(DHRY_STAMP)

$(CM_STAMP): $(CM_PATCHES)
	rm -rf $(CM_SRC) $(UPSTREAM)/.coremark-*
	mkdir -p $(CM_SRC)
	git -C $(CM_SRC) init -q
	git -C $(CM_SRC) fetch -q --depth 1 $(CM_URL) $(CM_SHA)
	git -C $(CM_SRC) checkout -q --detach FETCH_HEAD
	test "$$(git -C $(CM_SRC) rev-parse HEAD)" = "$(CM_SHA)"
	cd $(CM_SRC) && md5sum -c coremark.md5
	for p in $(CM_PATCHES); do git -C $(CM_SRC) apply --verbose $$p || exit 1; done
	touch $@

$(DHRY_STAMP): $(UNSHAR)
	rm -rf $(DHRY_SRC) $(UPSTREAM)/.dhrystone-*
	mkdir -p $(DHRY_SRC)
	curl -sSfL -o $(DHRY_SRC)/dhry-c $(DHRY_URL)
	echo "$(DHRY_SHA256)  $(DHRY_SRC)/dhry-c" | sha256sum -c -
	python3 -I $(UNSHAR) $(DHRY_SRC)/dhry-c $(DHRY_SRC) \
	    dhry.h dhry_1.c dhry_2.c RATIONALE README_C
	touch $@

$(DHRY_C) $(DHRY_SRC)/dhry.h: $(DHRY_STAMP)
$(CM_C) $(CM_SRC)/barebones/ee_printf.c $(CM_SRC)/coremark.h: $(CM_STAMP)

###############################################################################
# HAL (shared by all images of a platform)
###############################################################################
$(BUILD)/hal/start.o: $(TOP)/common/start.S
	@mkdir -p $(@D)
	$(CC) $(ASFLAGS) -c $< -o $@

$(BUILD)/hal/%.o: $(TOP)/common/%.c $(TOP)/common/hal.h $(BOARD_DIR)/platform.h
	@mkdir -p $(@D)
	$(CC) $(HAL_CFLAGS) -c $< -o $@

###############################################################################
# Benchmarks: $(call bench_rules,image,opt flags,variant name)
###############################################################################
# Dhrystone: the unmodified netlib sources, K&R C (gnu89, warnings off),
# replacement <stdio.h>/<sys/times.h> from dhrystone/include, HZ = ticks/s
DHRY_CFLAGS     = $(ARCH) -g -std=gnu89 -w $(PLAT_DEF) -DCPU_HZ=$(CPU_HZ)u \
                  -DHZ=$$(( $(CPU_HZ) / 8 )) -DDHRY_RUNS=$(DHRY_RUNS) \
                  -I$(TOP)/dhrystone/include -I$(DHRY_SRC) -I$(TOP)/common
DHRY_PORT_FLAGS = $(ARCH) -O2 -g -std=gnu11 -Wall -Werror $(PLAT_DEF) \
                  -DCPU_HZ=$(CPU_HZ)u -DDHRY_RUNS=$(DHRY_RUNS) \
                  -I$(TOP)/dhrystone/include -I$(DHRY_SRC) -I$(TOP)/common
# CoreMark: upstream core files untouched, port in coremark/
CM_CFLAGS       = $(ARCH) -g -std=gnu11 $(PLAT_DEF) -DCPU_HZ=$(CPU_HZ)u \
                  -DITERATIONS=$(CM_ITERATIONS) -DTOTAL_DATA_SIZE=2000 \
                  -I$(TOP)/coremark -I$(CM_SRC) -I$(TOP)/common

define dhry_rules
$(BUILD)/$(1)/%.o: $(DHRY_SRC)/%.c $(DHRY_STAMP) $(TOP)/Makefile
	@mkdir -p $$(@D)
	$$(CC) $(2) $$(DHRY_CFLAGS) -c $$< -o $$@

$(BUILD)/$(1)/dhry_port.o: $(DHRY_PORT) $(DHRY_STAMP) $(TOP)/common/hal.h $(TOP)/Makefile
	@mkdir -p $$(@D)
	$$(CC) $$(DHRY_PORT_FLAGS) -DBENCH_VARIANT='"$(3)"' \
	    -DBENCH_FLAGS='"$(2) $(ARCH) (libc/HAL -O2)"' -c $$< -o $$@

$(BUILD)/$(1).elf: $(HAL_OBJS) $(BUILD)/$(1)/dhry_1.o $(BUILD)/$(1)/dhry_2.o \
                   $(BUILD)/$(1)/dhry_port.o $(TOP)/common/bench.ld
	$$(CC) $$(LDFLAGS) -Wl,-Map,$(BUILD)/$(1).map $$(filter %.o,$$^) -lgcc -o $$@
endef

define cm_rules
$(BUILD)/$(1)/%.o: $(CM_SRC)/%.c $(CM_STAMP) $(TOP)/coremark/core_portme.h $(TOP)/Makefile
	@mkdir -p $$(@D)
	$$(CC) $(2) $$(CM_CFLAGS) -DFLAGS_STR='"$(2) $(ARCH)"' -c $$< -o $$@

$(BUILD)/$(1)/ee_printf.o: $(CM_SRC)/barebones/ee_printf.c $(CM_STAMP) $(TOP)/coremark/core_portme.h $(TOP)/Makefile
	@mkdir -p $$(@D)
	$$(CC) $(2) $$(CM_CFLAGS) -DFLAGS_STR='"$(2) $(ARCH)"' -c $$< -o $$@

$(BUILD)/$(1)/core_portme.o: $(TOP)/coremark/core_portme.c $(CM_STAMP) $(TOP)/coremark/core_portme.h $(TOP)/common/hal.h $(TOP)/Makefile
	@mkdir -p $$(@D)
	$$(CC) -O2 $$(CM_CFLAGS) -Wall -Werror -DBENCH_VARIANT='"$(3)"' \
	    -DFLAGS_STR='"$(2) $(ARCH)"' -c $$< -o $$@

$(BUILD)/$(1).elf: $(HAL_OBJS) $(addprefix $(BUILD)/$(1)/,core_list_join.o \
                   core_main.o core_matrix.o core_state.o core_util.o \
                   ee_printf.o core_portme.o) $(TOP)/common/bench.ld
	$$(CC) $$(LDFLAGS) -Wl,-Map,$(BUILD)/$(1).map $$(filter %.o,$$^) -lgcc -o $$@
endef

$(eval $(call dhry_rules,dhrystone,-O2 -fno-inline,O2-noinline))
$(eval $(call dhry_rules,dhrystone_inline,-O2,O2-inline))
$(eval $(call dhry_rules,dhrystone_o3,-O3 -fno-inline,O3-noinline))
$(eval $(call cm_rules,coremark,-O2,O2))
$(eval $(call cm_rules,coremark_o3,-O3,O3))

$(BUILD)/%.bin: $(BUILD)/%.elf
	$(OBJCOPY) -O binary $< $@

$(BUILD)/%.lst: $(BUILD)/%.elf
	$(OBJDUMP) -d -M no-aliases $< > $@

###############################################################################
# Checks
###############################################################################
check-isa: $(ELFS)
	sh $(CHECK_ISA) $(OBJDUMP) $(ELFS)

# The boot ROM frame(s) as uart_load.py would send them; every image must
# be a single frame (the biRISC-V ROM has no segment support)
$(BUILD)/%.frame: $(BUILD)/%.elf $(UART_LOAD)
	python3 $(UART_LOAD) $(LOAD_FLAGS) --dry-run $@ $< 2>&1 | tee $@.log
	grep -q ' 1 segment(s)' $@.log

frames: $(FRAMES)

sizes: $(ELFS)
	@$(SIZE) $(ELFS)
	@ls -l $(BINS) | awk '{ printf "%10d  %s\n", $$5, $$9 }'

clean:
	rm -rf $(TOP)/build

distclean: clean
	rm -rf $(UPSTREAM)
