# Atum A3 Nano (Agilex 3) VexiiRiscv boot ROM
#
#   make            build/bootrom.{elf,bin,lst,hex,mem}
#   make info       clock, UART divisor and baud error for CPU_HZ/UART_BAUD
#   make size       section sizes and on-chip memory usage
#   make check-isa  fail if the ELF contains C/F/D instructions
#   make install    copy bootrom.hex / bootrom.mem next to this Makefile,
#                   only when the content differs (keeps the mtime, so no
#                   needless Platform Designer / Quartus rebuild)
#                   (tracked in git, used by the Platform Designer system)
#   make clean
#
# Output formats (32 KiB = 8192 words of 32 bits, word N = bytes 4N..4N+3,
# byte 4N in bits [7:0], i.e. Avalon byte lane 0):
#   bootrom.hex  Intel HEX for intel_onchip_memory (dataWidth 32): one
#                4-byte record per word, record address = word address,
#                data bytes most significant first (the layout Quartus
#                uses for a 32-bit wide memory, cf. the IP's
#                init_mem.hex.terp)
#   bootrom.mem  $readmemh (one 32-bit word per line, "@00000000" first)
#                for the Verilator model (hw/sim)
#
# The Platform Designer system initialises the on-chip memory from the
# TRACKED hw/bootrom/bootrom.hex, not from build/. 'make all' alone does
# not update it: after every change of the ROM sources run
# 'make all check-isa install' and commit the sources together with the
# new bootrom.hex/.mem in ONE commit, before the FPGA build.
#
# Options: MEMTEST_SIZE=<bytes> (default 1 MB, quick test at boot),
#          CPU_HZ=<Hz> (default 133333333: the single system clock; the
#          125000000 fallback image is built by variants.mk, 'hex125';
#          166666667 later, stage 5b),
#          UART_BAUD=<bd> (default 921600, the console rate of the whole
#          system: OpenSBI CONSOLE_BAUD, Yocto ATUM_CONSOLE_BAUD,
#          tools/uart_load.py; the 125 MHz image of variants.mk uses
#          460800; divisor = round(CPU_HZ / 16 / UART_BAUD): 9 at
#          133.33 MHz / 921600 bd (925926 bd, +0.47 %), 17 at 125 MHz /
#          460800 bd (459559 bd, -0.27 %); 'make info' prints it),
#          QSPI_CHUNK_WORDS=<n> (default 1024: words per SDM QSPI_READ
#          command of the flash boot path, 8..1024; when the first READ
#          larger than 256 words fails, the boot path retries once with
#          256 words per READ, see flashboot.c),
#          BOOTROM_VERSION=<string>, BUILD_DATE=<string>
#
# BOOTROM_VERSION defaults to "src-" + the first 8 hex digits of a sha256
# over the ROM sources (sorted relative names + contents of *.c *.h *.S *.ld
# Makefile scripts/*; bootrom.hex/.mem, build/ and examples/ excluded).
# It does not use git, so the same sources always give a byte-identical
# bootrom.hex, in or outside the repository. BUILD_DATE is empty by default
# (banner without a date); set it explicitly to embed one.

CROSS_COMPILE ?= riscv64-unknown-elf-
CC      := $(CROSS_COMPILE)gcc
OBJCOPY := $(CROSS_COMPILE)objcopy
OBJDUMP := $(CROSS_COMPILE)objdump
SIZE    := $(CROSS_COMPILE)size

BUILD   := build
TARGET  := $(BUILD)/bootrom

ROM_BYTES := 32768
ROM_WORDS := $(shell echo $$(($(ROM_BYTES) / 4)))
# Image (text + rodata) limit: the last 4 KiB hold .bss and the stack
ROM_IMAGE_MAX := 28672

MEMTEST_SIZE    ?= 0x100000
# Words per SDM QSPI_READ command (8..1024; see mbox.h)
QSPI_CHUNK_WORDS ?= 1024
CPU_HZ          ?= 133333333
UART_BAUD       ?= 921600
SRC_HASH_FILES   = $(sort $(wildcard *.c *.h *.S *.ld) Makefile \
                   $(filter-out %.pyc scripts/__pycache__,$(wildcard scripts/*)))
BOOTROM_VERSION ?= src-$(shell sha256sum $(SRC_HASH_FILES) | sha256sum | cut -c1-8)
BUILD_DATE      ?=

# Core ISA: RV32IMA + Zicsr + Zifencei, no C/F/D
ARCH_FLAGS := -march=rv32ima_zicsr_zifencei -mabi=ilp32
CFLAGS  := $(ARCH_FLAGS) -Os -g -ffreestanding -nostdlib -fno-builtin \
           -ffunction-sections -fdata-sections -fno-common \
           -Wall -Wextra -Werror -std=gnu11 \
           -DCRC32_TABLES_IN_DDR -DMEMTEST_SIZE=$(MEMTEST_SIZE)u -DCPU_HZ=$(CPU_HZ)u -DUART_BAUD=$(UART_BAUD)u \
           -DQSPI_CHUNK_WORDS=$(QSPI_CHUNK_WORDS)u \
           -DBOOTROM_VERSION='"$(BOOTROM_VERSION)"' \
           $(if $(BUILD_DATE),-DBUILD_DATE='"$(BUILD_DATE)"')
ASFLAGS := $(ARCH_FLAGS) -g
LDFLAGS := $(ARCH_FLAGS) -nostdlib -nostartfiles -static -T bootrom.ld \
           -Wl,--gc-sections -Wl,-Map,$(TARGET).map -Wl,--no-warn-rwx-segments
# libgcc: the multilib selected for rv32ima/ilp32 by the Ubuntu toolchain
LIBS    := -lgcc

SRCS_C  := main.c uart.c crc32.c memtest.c string.c image.c mbox.c flashboot.c
SRCS_S  := start.S
OBJS    := $(addprefix $(BUILD)/,$(SRCS_S:.S=.o) $(SRCS_C:.c=.o))

.PHONY: all info size check-isa install clean

all: $(TARGET).elf $(TARGET).bin $(TARGET).lst $(BUILD)/bootrom.hex $(BUILD)/bootrom.mem

$(BUILD):
	mkdir -p $@

# Rebuild when version/date/options change
$(BUILD)/flags: FORCE | $(BUILD)
	@echo '$(CFLAGS)' | cmp -s - $@ || echo '$(CFLAGS)' > $@

$(BUILD)/%.o: %.c $(wildcard *.h) $(BUILD)/flags | $(BUILD)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD)/%.o: %.S | $(BUILD)
	$(CC) $(ASFLAGS) -c $< -o $@

$(TARGET).elf: $(OBJS) bootrom.ld
	$(CC) $(LDFLAGS) $(OBJS) $(LIBS) -o $@

$(TARGET).bin: $(TARGET).elf
	$(OBJCOPY) -O binary $< $@

$(TARGET).lst: $(TARGET).elf
	$(OBJDUMP) -d -S -M no-aliases $< > $@

# Grouped target: one bin2mem.py run writes both files
$(BUILD)/bootrom.hex $(BUILD)/bootrom.mem &: $(TARGET).bin scripts/bin2mem.py
	python3 scripts/bin2mem.py $< --words $(ROM_WORDS) --max-image $(ROM_IMAGE_MAX) \
		--hex $(BUILD)/bootrom.hex --mem $(BUILD)/bootrom.mem

info:
	@awk -v hz=$(CPU_HZ) -v bd=$(UART_BAUD) 'BEGIN { \
	    div = int((hz + 8 * bd) / (16 * bd)); act = hz / (16 * div); \
	    printf "CPU_HZ    %d Hz\n", hz; \
	    printf "UART_BAUD %d bd\n", bd; \
	    printf "divisor   %d = round(%d / 16 / %d) = round(%.3f)\n", div, hz, bd, hz / 16 / bd; \
	    printf "actual    %.0f bd, error %+.2f %%\n", act, 100 * (act - bd) / bd }'
	@echo "version   $(BOOTROM_VERSION)"

size: $(TARGET).elf
	$(SIZE) -A -x $<
	@$(CROSS_COMPILE)nm $< | python3 scripts/romsize.py $(TARGET).bin $(ROM_BYTES)

check-isa: $(TARGET).elf
	sh scripts/check_isa.sh $(OBJDUMP) $<

install: $(BUILD)/bootrom.hex $(BUILD)/bootrom.mem
	@for f in bootrom.hex bootrom.mem; do \
	  if cmp -s $(BUILD)/$$f $$f; then echo "install: $$f unchanged"; \
	  else cp $(BUILD)/$$f $$f && echo "install: $$f updated"; fi; \
	done

clean:
	rm -rf $(BUILD)

FORCE:
