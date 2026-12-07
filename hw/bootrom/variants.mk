# Clock variants of the boot ROM image (stage 5b)
#
#   make -C hw/bootrom -f variants.mk hex125   -> bootrom-125.hex / bootrom-125.mem
#   make -C hw/bootrom -f variants.mk info125  -> clock / UART divisor report
#   make -C hw/bootrom -f variants.mk clean
#
# The default image (bootrom.hex, plain 'make all check-isa install' in
# Makefile) runs at 133.33 MHz. The 125 MHz image is the fallback for a
# bitstream built with SYS_HZ=125000000 (if 133.33 MHz stops closing timing).
#
# Each variant is the regular Makefile build with another CPU_HZ, in its own
# build directory (build/<variant>/, ignored like build/), copied next to the
# Makefile only when the content differs (keeps the mtime).
#
# This file is deliberately separate from the Makefile: the Makefile is part
# of the source hash behind BOOTROM_VERSION, so editing it would change the
# default bootrom.hex. *.mk files are not hashed, so the variant image
# carries the same "src-xxxxxxxx" version as bootrom.hex built from the same
# sources and differs from it only by CPU_HZ (UART divisor, loader timeouts,
# memtest timing, banner).

VARIANT_125_HZ := 125000000

.PHONY: hex125 info125 clean

hex125:
	$(MAKE) -f Makefile CPU_HZ=$(VARIANT_125_HZ) BUILD=build/125 all check-isa
	@for f in hex mem; do \
	  if cmp -s build/125/bootrom.$$f bootrom-125.$$f; then echo "hex125: bootrom-125.$$f unchanged"; \
	  else cp build/125/bootrom.$$f bootrom-125.$$f && echo "hex125: bootrom-125.$$f updated"; fi; \
	done

info125:
	@$(MAKE) -s -f Makefile CPU_HZ=$(VARIANT_125_HZ) BUILD=build/125 info

clean:
	rm -rf build/125
