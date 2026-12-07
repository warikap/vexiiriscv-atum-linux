# Benchmark platform: VexiiRiscv on the Arty A7-35 (included by bench/Makefile)
PLATFORM_NAME  := vexii
CPU_HZ         := 81250000
# Run lengths: >= 10 s up to about 2.0 DMIPS/MHz and 3.5 CoreMark/MHz
DHRY_RUNS      ?= 3000000
CM_ITERATIONS  ?= 3000
# The boot ROM loads segmented images; the benchmarks are one frame anyway
LOAD_FLAGS     :=
