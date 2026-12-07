###############################################################################
# Dhrystone 2.1 / CoreMark on the Atum A3 Nano VexiiRiscv SoC.
#
# bench/ is an unmodified copy of bench/ of riscv-softcore-bench (see
# README.md); this file only selects the platforms:
#
#   make            Atum A3 Nano images (build/atum/): fetch, images,
#                   check-isa, frames, sizes
#   make both       the Atum images and the Arty A7-35 VexiiRiscv reference
#                   images (build/vexii/) from the same sources, to compare
#   make ref        only the Arty A7-35 reference images
#   make sha256     sha256 of the Atum images
#   make clean | distclean
#
# DHRY_RUNS=<n> / CM_ITERATIONS=<n> are passed through to bench/Makefile.
###############################################################################
TOP       := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
ATUM      := atum-a3-nano/vexiiriscv
REF       := arty-a7-35/vexiiriscv
BENCH_MK  := $(MAKE) -C $(TOP)/bench

.PHONY: all atum ref both sha256 clean distclean

all: atum

atum:
	$(BENCH_MK) PLATFORM=$(ATUM) all

ref:
	$(BENCH_MK) PLATFORM=$(REF) all

both: atum ref

sha256:
	cd $(TOP)/bench/build/atum && sha256sum *.elf *.bin

clean:
	$(BENCH_MK) PLATFORM=$(ATUM) clean

distclean:
	$(BENCH_MK) PLATFORM=$(ATUM) distclean
