# Benchmark platform: VexiiRiscv on the Atum A3 Nano (included by bench/Makefile)
PLATFORM_NAME  := atum
# The system clock is 50 MHz * 8 / 3 = 133333333.3 Hz; the HAL needs a
# multiple of 8 (tick = cycles / 8), the nearest one is 133333336
# (+2e-8, far below the clock tolerance). DTS/OpenSBI use 133333333.
CPU_HZ         := 133333336
# Run lengths: >= 10 s up to about 2.1 DMIPS/MHz and 3.75 CoreMark/MHz
# (the reference 3000000 / 3000 at 81.25 MHz scaled to 133.33 MHz)
DHRY_RUNS      ?= 5000000
CM_ITERATIONS  ?= 5000
# The boot ROM loads segmented images; the benchmarks are one frame anyway
LOAD_FLAGS     :=
