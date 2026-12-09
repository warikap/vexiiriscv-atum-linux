# SDR SDRAM interface timing: ISSI IS42VM32160G-6 (x32, 1.8-V LVCMOS),
# controller sdr_ctrl (../../../ip/sdr_ctrl/sdr_ctrl.v, header 'Pipeline
# and I/O timing': every pin from an I/O cell register, read capture
# register in the I/O cells at T + 4 tCK) on sys_clk (IOPLL outclk0, 0 deg),
# DRAM_CLK forwarded through a DDIO output register clocked by IOPLL
# outclk1 (same frequency, phase DRAM_PHASE_PS, see ../../Makefile).
#
# I/O banks (board pinout, fixed; all three are HVIO banks at 1.8 V):
# - 6A: DRAM_CLK, CS_N, RAS_N, WE_N, BA[1], ADDR[12:10], ADDR[8:0]
# - 6B: CAS_N, CKE, BA[0], ADDR[9], DQ[15:0]
# - 6F: DQ[31:16], DQM[3:0] (6F sits on another edge of the die,
#   I/O cells at X121/Y7 against X107-108/Y2 for 6A/6B)
# DQ[15:0] and DQ[31:16] are therefore launched from different I/O banks
# and sampled with the commands from bank 6A/6B. In the timing analysis
# of the rev100 build (DRAM_PHASE_PS = -4200) the 6F outputs leave the
# FPGA 0.35-0.55 ns earlier than the 6A/6B outputs (shorter clock network
# to the 6F I/O registers, about 0.38 ns, and a slightly faster output
# buffer); the read capture of DQ[31:16] is the setup-critical one for
# the same reason. That skew is modelled. The board traces are not
# (no data from Terasic), see the trace_* values below.

# Relations (tCK = 7.5 ns at the default 133.33 MHz, 8 ns at the 125 MHz
# fallback; x = -DRAM_PHASE_PS, 0 < x < tCK: the DRAM_CLK edges are x
# earlier than the sys_clk edges at the PLL; the clocks come from the
# IOPLL SDC, so nothing below depends on the frequency by a constant):
# - Write / command: launched by sys_clk at T from the I/O output
#   registers, sampled by the SDRAM at the DRAM_CLK edge T + tCK - x
#   (default single cycle relation, setup tCK - x, hold -x).
# - Read (CAS latency 3, I/O input register): READ launched at T, sampled at
#   T + tCK - x; the data of the edge E = T + 3 tCK - x is valid from
#   E + tAC until E + tCK + tOH and is captured by the I/O input register
#   at T + 4 tCK, i.e. tCK + x after the launching DRAM_CLK edge:
#   multicycle setup 2 below (the default hold edge is then x after the
#   launch, the real one).
# - The forwarded clock reaches the pin through the DDIO and the HVIO
#   output buffer, the address/command/data through an I/O output
#   register and the same buffer: these delays cancel for the writes, but
#   the read data arrives one round trip (clock out + tAC + data in) later
#   than the system clock at the capture register. A larger x moves the
#   read window back into the capture cycle and shifts the write window
#   by the same amount.
#
# Phase vs. the model: each ns of x adds 1 ns to the write hold and the
# read setup and takes 1 ns from the write setup and the read hold (all
# SDRAM paths are I/O cell registers, so the slacks are linear in x).
# Without a board term the model balances the windows at x = 4.2 ns
# (DRAM_PHASE_PS = -4200); the board does not work there (see below).
#
# Datasheet (-6, CL3): tAC 5.5 ns, tOH 2.5 ns, input setup tCMS/tAS/tDS
# 1.5 ns, hold tCMH/tAH/tDH 1.0 ns.
# Board (no trace data from Terasic): every SDRAM trace (clock and
# signals) assumed 0.5 ns +/- 0.1 ns. The signals are grouped by bank
# (commands/address 6A+6B, DQ[15:0] 6B, DQ[31:16]+DQM 6F), so that a
# measured or derived trace skew of one group can be entered on its own;
# today all groups use the same values.
#
# Board calibration at 125 MHz (fallback build, DRAM_PHASE_PS = -6800;
# E3.5-F sweep, memtest of the boot ROM, 3 runs per point, fully
# repeatable; phase mod tCK, -1000 = -9000 etc.; measured with the
# controller used before stage 10, which had the same pin registers and
# the same capture cycle; the sdr_ctrl sweep at 133.33 MHz (E10.6) put
# -6950 inside its window again):
#   DRAM_PHASE_PS  result
#   -4200          FAIL  63 errors, write: DQ[31:16] take the next beat
#   -4500 -4800 -5400 -6000 -6600 -7400
#   -8200 (-200)  -9000 (-1000)
#                  PASS  (Linux 6.6 boots at -6600)
#   -9400 (-1400) -9800 (-1800) -10000 (-2000) -11000 (-3000)
#   -11600 (-3600) FAIL  ~458k errors, read returns the next word
# Window edges: about -4350 and -9200 ps, width about 4.85 ns, centre
# about -6775 ps. Mechanisms:
# - -4350 edge: write hold of bank 6F (DQ[31:16] are the earliest
#   outputs, 0.35-0.55 ns before 6A/6B); the SDRAM samples them with the
#   data of the next cycle.
# - -9200 edge: hold of the commands; the SDRAM samples READ one
#   DRAM_CLK edge earlier, the data return one cycle early and the capture register
#   (fixed at T + 4 tCK) captures the next beat.
# Both edges say that DRAM_CLK reaches the SDRAM later than the model
# predicts, relative to the signals; the model cannot tell where this
# comes from (no trace data, output load 0 pF in the analysis, DDIO
# clock output path). It is entered as one extra DRAM_CLK delay,
# dram_clk_board_extra, chosen so that the write and the read window of
# the analysis are centred on the measured centre: with 2.6 ns both are
# balanced at DRAM_PHASE_PS = -6800, i.e. exactly as the plain model is
# at -4200 (write setup/hold about +0.8/+1.3 ns, read about +0.5/+0.5 ns).
# The board margin to the measured edges is about +/-2.4 ns, larger
# than these slacks (corner and on-chip variation pessimism); the edges
# themselves are not reproduced by a zero slack, only the centre.
# At -6800 the relations above still hold: the SDRAM samples the
# command at T + tCK - x = T + 1.2 ns (same edge as the analysis) and
# the capture register samples tCK + x after the data edge (multicycle 2). They
# would be one cycle off only for phases near the -9200 edge, where the
# command is sampled one edge earlier (not used).
#
# 133.33 MHz (tCK = 7.5 ns, default since stage 5b, DRAM_PHASE_PS =
# -6950), prediction from the 125 MHz sweep:
# - the -4350 edge (write hold of 6F) is a hold relation, independent of
#   tCK: it stays at x = 4.35 ns;
# - the -9200 edge (command setup to the earlier DRAM_CLK edge, x - tCK
#   = 1.2 ns) moves with tCK: x = 7.5 + 1.25 = 8.75 ns (-8750 = -1250);
#   if it were the read hold instead it would stay at 9.2 ns.
#   Predicted board window about [-4350 ... -8750], centre about -6550.
# - the analysis (same model, dram_clk_board_extra unchanged) loses 0.5 ns
#   on the write setup and on the read setup: it passes only for
#   DRAM_PHASE_PS about -6800 ... -7100 (read setup of DQ[31:16] and
#   write setup of DQ[15:0] about 0 at the ends), balanced at about -6950
#   (+/-0.15 ns), 0.4 ns later than the predicted board centre.
# - board result (E5b.0 sweep, rev102 at -6950 boots Linux): PASS from
#   about -4300 (+/-300) to beyond -8800, i.e. the lower edge as
#   predicted and -6950 well inside the window; dram_clk_board_extra is
#   kept at 2.6 ns.

set sdram_tac   5.5
set sdram_toh   2.5
set sdram_tsu   1.5
set sdram_th    1.0

set trace_clk_min  0.4
set trace_clk_max  0.6
# extra DRAM_CLK delay at the SDRAM found on the board (see above)
set dram_clk_board_extra 2.6
set clk_board_min [expr {$trace_clk_min + $dram_clk_board_extra}]
set clk_board_max [expr {$trace_clk_max + $dram_clk_board_extra}]
# commands and address (banks 6A/6B)
set trace_cmd_min  0.4
set trace_cmd_max  0.6
# DQ[15:0] (bank 6B)
set trace_dql_min  0.4
set trace_dql_max  0.6
# DQ[31:16] and DQM[3:0] (bank 6F)
set trace_dqh_min  0.4
set trace_dqh_max  0.6

# Forwarded clock on the DRAM_CLK pin: source = clock input of the DDIO
# output cell (IOPLL outclk1); the analyser adds the DDIO and output
# buffer delay between the source and the pin.
set dram_ddio_ck [get_pins -compatibility_mode {*dram_clk_out*fr_out_data_ddio|clk}]
create_generated_clock -name DRAM_CLK -source $dram_ddio_ck [get_ports {DRAM_CLK}]

set sdram_cmd [get_ports {DRAM_CKE DRAM_CS_N DRAM_RAS_N DRAM_CAS_N DRAM_WE_N DRAM_BA[*] DRAM_ADDR[*]}]
set sdram_dql [get_ports {DRAM_DQ[0] DRAM_DQ[1] DRAM_DQ[2] DRAM_DQ[3] DRAM_DQ[4] DRAM_DQ[5] DRAM_DQ[6] DRAM_DQ[7] DRAM_DQ[8] DRAM_DQ[9] DRAM_DQ[10] DRAM_DQ[11] DRAM_DQ[12] DRAM_DQ[13] DRAM_DQ[14] DRAM_DQ[15]}]
set sdram_dqh [get_ports {DRAM_DQ[16] DRAM_DQ[17] DRAM_DQ[18] DRAM_DQ[19] DRAM_DQ[20] DRAM_DQ[21] DRAM_DQ[22] DRAM_DQ[23] DRAM_DQ[24] DRAM_DQ[25] DRAM_DQ[26] DRAM_DQ[27] DRAM_DQ[28] DRAM_DQ[29] DRAM_DQ[30] DRAM_DQ[31]}]
set sdram_dqm [get_ports {DRAM_DQM[*]}]

# Outputs, relative to DRAM_CLK at the FPGA pin:
#   max = tS + data trace max - clock delay min
#   min = -tH + data trace min - clock delay max
# (clock delay = clock trace + dram_clk_board_extra)
foreach {ports tmin tmax} [list \
        $sdram_cmd $trace_cmd_min $trace_cmd_max \
        $sdram_dql $trace_dql_min $trace_dql_max \
        $sdram_dqh $trace_dqh_min $trace_dqh_max \
        $sdram_dqm $trace_dqh_min $trace_dqh_max] {
    set_output_delay -clock DRAM_CLK -max [expr {$sdram_tsu + $tmax - $clk_board_min}] $ports
    set_output_delay -clock DRAM_CLK -min [expr {-$sdram_th + $tmin - $clk_board_max}] $ports
}

# Inputs, relative to DRAM_CLK at the FPGA pin:
#   max = clock delay max + tAC + data trace max
#   min = clock delay min + tOH + data trace min
foreach {ports tmin tmax} [list \
        $sdram_dql $trace_dql_min $trace_dql_max \
        $sdram_dqh $trace_dqh_min $trace_dqh_max] {
    set_input_delay -clock DRAM_CLK -max [expr {$clk_board_max + $sdram_tac + $tmax}] $ports
    set_input_delay -clock DRAM_CLK -min [expr {$clk_board_min + $sdram_toh + $tmin}] $ports
}

# Read capture one cycle later than the default relation (see above)
set_multicycle_path -from [get_clocks {DRAM_CLK}] -setup -end 2
set_multicycle_path -from [get_clocks {DRAM_CLK}] -hold -end 0

# DQ output enable (sdr_ctrl.v, header 'Pipeline and I/O timing'): the
# enable register oe_p sits in the I/O cells (FAST_OUTPUT_ENABLE_REGISTER,
# duplicated per DQ pin, no clock enable).
# Setup: it rises one cycle before the first WRITE on the pins and stays
# high through consecutive writes: multicycle setup 2 (latch edge
# k + 2 tCK - x for the launch edge k).
# Hold: it falls two cycles after the last WRITE on the pins at the
# earliest (last WRITE launched at k - 2 tCK, sampled by the SDRAM at
# k - tCK - x). The hold check is therefore moved to that sampling edge,
# two periods before the setup latch edge: -hold -end 2. A rising enable
# has no earlier sampled DQ word to disturb (no write before it, read
# data captured at least one cycle before, see 'DQ output enable /
# read to write turnaround'). The path is analysed, not cut.
# Known Design Assistant finding, intended: TMC-20020 (Low, "setup
# multicycle equal to or less than hold multicycle") on this pair. The
# rule assumes the usual hold multicycle = setup multicycle - 1; here the
# hold edge is the real last sampling edge of the write data, one period
# earlier than that (with -hold -end 1 the hold check would be one period
# too late and fail by about 0.8 ns). -hold -start 2 is reported the
# same way. A DESIGN_ASSISTANT_WAIVER_FILE with ::drc::add_waiver for
# TMC-20020 (queries on Assignment / Location, with and without -stages)
# did not waive it in the signoff run of quartus_sta 26.3, so the finding
# is documented here instead.
set sdrc_oe [get_registers {u_soc|sdram|*u_core|oe_p*}]
set_multicycle_path -setup -end 2 -from $sdrc_oe -to [get_ports {DRAM_DQ[*]}]
set_multicycle_path -hold  -end 2 -from $sdrc_oe -to [get_ports {DRAM_DQ[*]}]
