// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026 Marcin Zaremba
//-----------------------------------------------------------------
// sdr_ctrl - portable single data rate (SDR) SDRAM controller
//
// Written from the SDRAM datasheet (ISSI IS42VM32160G) and the Avalon
// Memory-Mapped interface specification. Plain Verilog-2001, no vendor
// primitives; I/O cell register placement is requested with synthesis
// attributes only (other tools ignore them).
//
// Modules (both in this file):
//   sdr_ctrl_core    command engine with a generic word interface
//                    (valid/ready command, read data + valid) and split
//                    DQ signals dq_o / dq_oe / dq_i
//   sdr_ctrl_avalon  Avalon-MM slave (pipelined, linear bursts) around
//                    sdr_ctrl_core, with the tri-state DQ bus
//
// Single clock domain: every register runs on 'clk'. 'reset' is active
// high and synchronous to 'clk'. The SDRAM clock pin is not driven here:
// the board top forwards a clock of the same frequency (DDIO output
// register, optionally phase shifted) to the SDRAM.
//
//-----------------------------------------------------------------
// Parameters (sdr_ctrl_avalon; sdr_ctrl_core has the same ones except
// BURST_W and MAX_RD_BURSTS)
//
//   CLK_HZ     clock frequency in Hz (cycle counts below are derived
//              from it at elaboration)
//   CAS_LAT    CAS latency written to the mode register (2 or 3)
//   DQ_W       data width (multiple of 8)
//   ROW_W      row address width (>= 11, A10 is the precharge-all bit)
//   COL_W      column address width (<= 10)
//   BANK_W     bank address width (>= 2 when EMRS_EN = 1, checked at
//              elaboration)
//   BURST_W    Avalon burstcount width (bursts of 1 .. 2**(BURST_W-1))
//   MAX_RD_BURSTS  most read bursts (Avalon read transactions) in flight
//              at the Avalon slave, see 'Pending reads' (>= 1)
//   T_*_PS     SDRAM timings in ps: tRCD, tRP, tRAS (min), tRC, tRRD,
//              tRFC, tWR (= tDPL), tREFI (average refresh interval,
//              64 ms / 8192 rows = 7.8125 us; 7.8 us leaves margin),
//              T_INIT_PS power-up delay before the first command
//              (100 us for the IS42VM32160G)
//   T_MRD_CK   tMRD in clock cycles
//   INIT_REFS  AUTO REFRESH commands in the initialisation (>= 2)
//   EMRS_EN    1: write the extended mode register (BA = 2'b10) after
//              the mode register (mobile SDRAM: drive strength, PASR)
//   EMRS_VAL   value put on A[ROW_W-1:0] for that EMRS
//   RD_IOREG   1: read capture register in the I/O cells (default),
//              0: in the core (see 'Read capture placement')
//
// A time t is converted to cycles as ceil(t_ps * CLK_HZ / 1e12),
// minimum 1, except tREFI which is rounded down. tRAS is raised to
// tRC - tRP if needed, so that ACTIVE -> PRECHARGE -> ACTIVE of one bank
// always respects tRC.
//
//-----------------------------------------------------------------
// Address mapping (word address, DQ_W bits per word)
//
//   addr = { row[ROW_W-1:0], bank[BANK_W-1:0], col[COL_W-1:0] }
//
// Sequential words fill one row of one bank, then continue in the same
// row of the next bank (a linear burst crossing the end of a row moves
// on to the next bank, the controller opens that row as for any other
// access). For the IS42VM32160G (x32): 13 + 2 + 9 = 24 bits, 64 MiB.
//
//-----------------------------------------------------------------
// Operation
//
// Mode register: burst length 1, sequential, CAS latency CAS_LAT,
// standard operation, write burst mode = programmed burst length (1).
// Every data word is one READ or WRITE command; consecutive words in
// an open row go out one per clock cycle.
//
// Open row policy: each bank keeps its row open after an access. An
// access to a closed bank issues ACTIVE, an access to another row of an
// open bank issues PRECHARGE (that bank) and ACTIVE. Rows are closed
// only by a row miss and by the refresh (PRECHARGE ALL).
//
// Timing enforcement (all counts in clock cycles between commands):
//   - after PRECHARGE / ACTIVE / AUTO REFRESH / MODE REGISTER SET no
//     command is issued for tRP / tRCD / tRFC / tMRD (one shared wait
//     counter, conservative across banks);
//   - PRECHARGE (one bank or all) waits for tRAS after the last ACTIVE
//     and for tWR after the last WRITE (global, conservative);
//   - ACTIVE waits for tRRD after the last ACTIVE;
//   - PRECHARGE may follow READ in the next cycle (burst length 1);
//   - read to write and write to read turnaround, see 'DQ output
//     enable'.
//
// Initialisation (after reset): CKE high, NOP for T_INIT_PS (counted in
// refresh intervals), PRECHARGE ALL, INIT_REFS x AUTO REFRESH, MODE
// REGISTER SET, optional EXTENDED MODE REGISTER SET, then normal
// operation. Commands are accepted (queued) during initialisation and
// served afterwards.
//
// Refresh: a free-running counter requests one AUTO REFRESH every tREFI.
// A pending request is served before the next command unless a burst
// is in progress (last word of the command not yet taken, cmd_last) and
// its next word is already waiting; it is therefore deferred by at most
// the rest of one burst (<= 2**(BURST_W-1) words, plus one PRECHARGE /
// ACTIVE pair at a row crossing): about 40 cycles, 0.3 us at 133 MHz.
// The counter does not restart at the refresh, so the delays do not
// add up: 8192 refreshes take 8192 x tREFI + 0.3 us = 63.9 ms < 64 ms
// with tREFI = 7.8 us. Open rows are closed by PRECHARGE ALL first.
//
//-----------------------------------------------------------------
// Pipeline and I/O timing (relations for the SDC)
//
// The command decision (cycle j) is registered in the core (cycle j+1)
// and once more in the I/O output registers (cycle j+2):
//   - every SDRAM output (CKE, CS_N, RAS_N, CAS_N, WE_N, BA, ADDR, DQM,
//     DQ data, DQ output enable) comes straight from a register marked
//     as an I/O cell register; no combinational path from the Avalon
//     inputs or the decision logic reaches a pin;
//   - the DQ data output register and the output enable register have
//     no clock enable and no reset (Agilex 3 HVIO cells share one clock
//     enable between the two); the pin registers power up (declaration
//     initialisers) as NOP with CS_N high, DQM low and DQ released, so
//     the pins carry no command before the reset values arrive;
//   - the read data enter through an I/O input register (RD_IOREG = 1).
//
// With T = the clk edge that puts a command on the pins:
//   write / command: launched at T, the SDRAM samples it at the next
//     DRAM_CLK edge (default single cycle setup / hold relation against
//     the forwarded clock);
//   read: READ launched at T, the data of the SDRAM clock edge T + CL
//     are captured by the I/O input register at the clk edge
//     T + CAS_LAT + 1 (multicycle setup 2 from DRAM_CLK to the capture
//     register when DRAM_CLK leads clk), then registered once more in
//     the core (rd_data / avs_readdata);
//   DQ output enable: the enable register rises one cycle before the
//     first WRITE on the pins and stays high through consecutive writes
//     and the gaps between them (until a READ is next). The enable to
//     DQ path therefore has two cycles: SDC multicycle setup 2 from the
//     output enable register to DRAM_DQ[*]. It falls two cycles after
//     the last WRITE on the pins at the earliest, so the drivers stay on
//     a whole cycle beyond the SDRAM sampling edge of the last write
//     word: SDC hold multicycle 2 (-end) from the output enable
//     register to DRAM_DQ[*], i.e. the hold is checked against the
//     sampling edge of the last write word (no false path needed).
//
// Read capture placement (RD_IOREG): on Agilex 3 HVIO banks the path
// from the I/O input register to the next core register (rd_data_q)
// takes about 6.6 ns in the slow corner (register clock-to-out in the
// I/O cell ~2.5 ns, periphery to core ~2.3 ns, routing, later clock at
// the I/O cell): it meets 133.33 MHz (7.5 ns) but not 166.67 MHz.
// With RD_IOREG = 0 the capture register is a core register fed
// straight from the pin: that hop disappears and the pin to register
// delay becomes part of the read window (input delay / DRAM_CLK phase
// in the board SDC); the capture cycle stays T + CAS_LAT + 1.
//
// DQ output enable / read to write turnaround: writes are issued only
// in "write mode". Entering write mode needs CAS_LAT + 3 cycles after
// the last READ decision, so the FPGA drivers turn on one cycle after
// the capture of the last read word (the SDRAM releases DQ tHZ after
// its last data edge). Write to read: a read at the head first leaves
// write mode (one cycle without command), the READ follows W2R cycles
// later (W2R = 1 for CAS_LAT 3, 2 for CAS_LAT 2). With the last WRITE
// on the pins at T, the output enable falls at T + 2 and the READ is on
// the pins at T + 1 + W2R at the earliest; the SDRAM samples it at the
// next DRAM_CLK edge and turns its drivers on tLZ after the following
// CAS_LAT - 1 edge, at T + 1 + W2R + CAS_LAT - x + tLZ = T + 5 - x + tLZ
// for both CAS latencies (x = DRAM_CLK lead, < tCK): three clock
// periods after the falling enable edge, minus x.
//
// Read latency (Avalon): read accepted in cycle a, first READ decision
// in a+1 at the earliest, readdatavalid in cycle j + CAS_LAT + 4 for the
// READ decided in cycle j: 8 cycles from the accepting edge at CL3 for
// an open row (ACTIVE adds tRCD + 1, a row miss tRP + tRCD + 2).
//
// Pending reads (Avalon maximumPendingReadTransactions): sdr_ctrl_avalon
// counts the read bursts accepted (first beat) and not yet answered by
// the readdatavalid of their last word, and holds waitrequest while
// MAX_RD_BURSTS of them are in flight, unless the last word of one of
// them is returned in that very cycle. The component declares
// maximumPendingReadTransactions = MAX_RD_BURSTS, counted in bursts
// (transactions), not in words; Platform Designer sizes the response
// FIFOs of the slave agent from it (Quartus Pro 26.3: response FIFO
// MAX_RD_BURSTS + 1 entries, read data FIFO (MAX_RD_BURSTS + 1) times
// the largest burst, rounded up to a power of 2: 8 -> 9 / 256 words,
// 7 -> 8 / 128, 4 -> 5 / 128 for bursts of 16). Without the limit the
// queue and the read pipeline could hold up to CAS_LAT + 7 single-word
// bursts. With burstcount 1 and an open row a word accepted in cycle a
// returns in cycle a + 8 (CL3), so 8 bursts in flight keep one word per
// cycle: MAX_RD_BURSTS = 8 (the default) costs no throughput for any
// burst length. Bursts of 16 words need only 2 (the next burst is
// accepted while the previous one is still in flight); fewer than 8
// only slow down streams of short read bursts (burstcount 1 with 4:
// half the rate). A held waitrequest stalls writes as well (single
// waitrequest, function of registers only).
//
//-----------------------------------------------------------------
// sdr_ctrl_core command interface (all synchronous to clk)
//
//   cmd_valid  a command word is waiting
//   cmd_ready  the word is taken in this cycle (combinational from the
//              state and cmd_*; drive cmd_* from registers)
//   cmd_we     1 = write, 0 = read
//   cmd_addr   word address {row, bank, col}
//   cmd_wdata  write data (DQ_W)
//   cmd_be     byte enables of the write (1 = write the byte)
//   cmd_last   last word of a burst (refresh may be served after it)
//   rd_data    read data, valid while rd_valid is high; read words
//   rd_valid   return in command order, rd_valid is never stalled
//   rd_last    with rd_valid: the word was queued with cmd_last
//
// sdr_ctrl_avalon: Avalon-MM slave, word addressing, pipelined reads,
// linear bursts (burstcount 1 .. 2**(BURST_W-1), never 0), byteenable
// for writes (reads return the whole word), waitrequest is a function of
// registers only, no wrapping bursts, at most MAX_RD_BURSTS read bursts
// in flight.
//-----------------------------------------------------------------
`default_nettype none
/* verilator lint_off DECLFILENAME */

module sdr_ctrl_core #(
    parameter CLK_HZ     = 133333333,
    parameter CAS_LAT    = 3,
    parameter DQ_W       = 32,
    parameter ROW_W      = 13,
    parameter COL_W      = 9,
    parameter BANK_W     = 2,
    parameter T_RCD_PS   = 18000,
    parameter T_RP_PS    = 18000,
    parameter T_RAS_PS   = 42000,
    parameter T_RC_PS    = 60000,
    parameter T_RRD_PS   = 12000,
    parameter T_RFC_PS   = 80000,
    parameter T_WR_PS    = 15000,
    parameter T_MRD_CK   = 2,
    parameter T_REFI_PS  = 7800000,
    parameter T_INIT_PS  = 100000000,
    parameter INIT_REFS  = 2,
    parameter EMRS_EN    = 0,
    parameter EMRS_VAL   = 0,
    parameter RD_IOREG   = 1
) (
    input  wire                            clk,
    input  wire                            reset,

    // command words
    input  wire                            cmd_valid,
    output wire                            cmd_ready,
    input  wire                            cmd_we,
    input  wire [ROW_W+BANK_W+COL_W-1:0]   cmd_addr,
    input  wire [DQ_W-1:0]                 cmd_wdata,
    input  wire [DQ_W/8-1:0]               cmd_be,
    input  wire                            cmd_last,

    // read data
    output wire [DQ_W-1:0]                 rd_data,
    output wire                            rd_valid,
    output wire                            rd_last,

    // SDRAM pins (all from I/O output registers)
    output wire                            sdram_cke,
    output wire                            sdram_cs_n,
    output wire                            sdram_ras_n,
    output wire                            sdram_cas_n,
    output wire                            sdram_we_n,
    output wire [BANK_W-1:0]               sdram_ba,
    output wire [ROW_W-1:0]                sdram_addr,
    output wire [DQ_W/8-1:0]               sdram_dqm,
    output wire [DQ_W-1:0]                 dq_o,
    output wire                            dq_oe,
    input  wire [DQ_W-1:0]                 dq_i
);

    localparam BE_W = DQ_W / 8;
    localparam NB   = 1 << BANK_W;

    //-------------------------------------------------------------
    // Cycle counts
    //-------------------------------------------------------------
    function integer ps_to_ck;          // ceil(ps * CLK_HZ / 1e12), >= 1
        input integer ps;
        reg [63:0] t;
        begin
            t = {32'd0, ps};
            t = (t * CLK_HZ + 64'd999999999999) / 64'd1000000000000;
            if (t == 64'd0)
                t = 64'd1;
            ps_to_ck = t[31:0];
        end
    endfunction

    function integer ps_to_ck_floor;    // floor(ps * CLK_HZ / 1e12), >= 1
        input integer ps;
        reg [63:0] t;
        begin
            t = {32'd0, ps};
            t = (t * CLK_HZ) / 64'd1000000000000;
            if (t == 64'd0)
                t = 64'd1;
            ps_to_ck_floor = t[31:0];
        end
    endfunction

    function integer bits_for;          // bits to hold 0 .. v (>= 1)
        input integer v;
        integer n;
        begin
            n = 1;
            while ((1 << n) <= v)
                n = n + 1;
            bits_for = n;
        end
    endfunction

    localparam TRCD   = ps_to_ck(T_RCD_PS);
    localparam TRP    = ps_to_ck(T_RP_PS);
    localparam TRAS0  = ps_to_ck(T_RAS_PS);
    localparam TRC    = ps_to_ck(T_RC_PS);
    localparam TRAS   = (TRC - TRP > TRAS0) ? TRC - TRP : TRAS0;
    localparam TRRD   = ps_to_ck(T_RRD_PS);
    localparam TRFC   = ps_to_ck(T_RFC_PS);
    localparam TWR    = ps_to_ck(T_WR_PS);
    localparam TMRD   = (T_MRD_CK < 1) ? 1 : T_MRD_CK;
    localparam TREFI  = ps_to_ck_floor(T_REFI_PS);
    localparam TINIT  = ps_to_ck(T_INIT_PS);
    // power-up delay in whole refresh intervals
    localparam INIT_TICKS = (TINIT + TREFI - 1) / TREFI;
    // READ decision -> earliest decision that enters write mode
    localparam RD2WR  = CAS_LAT + 3;
    // READ decision -> rd_valid
    localparam RD_LAT = CAS_LAT + 4;

    localparam W1 = (TRFC > TRCD) ? TRFC : TRCD;
    localparam W2 = (TRP  > TMRD) ? TRP  : TMRD;
    localparam WAIT_MAX = (W1 > W2) ? W1 : W2;
    localparam WAIT_W = bits_for(WAIT_MAX);
    localparam RAS_W  = bits_for(TRAS);
    localparam RRD_W  = bits_for(TRRD);
    localparam WR_W   = bits_for(TWR);
    localparam RW_W   = bits_for(RD2WR);
    // write mode left -> earliest READ decision (DQ turnaround, see header)
    localparam W2R    = (CAS_LAT >= 3) ? 1 : 2;
    localparam WO_W   = bits_for(W2R);
    localparam REF_W  = bits_for(TREFI);
    localparam INI_MAX = (INIT_TICKS > INIT_REFS) ? INIT_TICKS : INIT_REFS;
    localparam INI_W  = bits_for(INI_MAX);

    // counter load values (cycles - 1), sized to their counters
    localparam integer M_RP   = TRP - 1;
    localparam integer M_RCD  = TRCD - 1;
    localparam integer M_RFC  = TRFC - 1;
    localparam integer M_MRD  = TMRD - 1;
    localparam integer M_RAS  = TRAS - 1;
    localparam integer M_RRD  = TRRD - 1;
    localparam integer M_WR   = TWR - 1;
    localparam integer M_RW   = RD2WR - 1;
    localparam integer M_WO   = W2R - 1;
    localparam integer M_REFI = TREFI - 1;
    localparam integer M_INIT = INIT_TICKS;
    localparam integer M_IREF = INIT_REFS;
    localparam [WAIT_W-1:0] LD_RP   = M_RP[WAIT_W-1:0];
    localparam [WAIT_W-1:0] LD_RCD  = M_RCD[WAIT_W-1:0];
    localparam [WAIT_W-1:0] LD_RFC  = M_RFC[WAIT_W-1:0];
    localparam [WAIT_W-1:0] LD_MRD  = M_MRD[WAIT_W-1:0];
    localparam [RAS_W-1:0]  LD_RAS  = M_RAS[RAS_W-1:0];
    localparam [RRD_W-1:0]  LD_RRD  = M_RRD[RRD_W-1:0];
    localparam [WR_W-1:0]   LD_WR   = M_WR[WR_W-1:0];
    localparam [RW_W-1:0]   LD_RW   = M_RW[RW_W-1:0];
    localparam [WO_W-1:0]   LD_WO   = M_WO[WO_W-1:0];
    localparam [REF_W-1:0]  LD_REFI = M_REFI[REF_W-1:0];
    localparam [INI_W-1:0]  LD_INIT = M_INIT[INI_W-1:0];
    localparam [INI_W-1:0]  LD_IREF = M_IREF[INI_W-1:0];

    // SDRAM commands {RAS_N, CAS_N, WE_N} (CS_N low)
    localparam [2:0] C_NOP = 3'b111;
    localparam [2:0] C_ACT = 3'b011;
    localparam [2:0] C_RD  = 3'b101;
    localparam [2:0] C_WR  = 3'b100;
    localparam [2:0] C_PRE = 3'b010;
    localparam [2:0] C_REF = 3'b001;
    localparam [2:0] C_MRS = 3'b000;

    // mode register: write burst mode 0, standard operation,
    // CAS latency, sequential, burst length 1
    localparam integer     MRS_INT = (CAS_LAT % 8) * 16;
    localparam integer     EMRS_INT = EMRS_VAL;
    localparam [ROW_W-1:0] MRS_VAL = MRS_INT[ROW_W-1:0];
    localparam [ROW_W-1:0] EMRS_A  = EMRS_INT[ROW_W-1:0];
    // extended mode register: BA = 2'b10 (truncated, so that BANK_W = 1
    // elaborates without EMRS; the check below rejects EMRS_EN there)
    localparam integer      EMRS_BA_INT = 2;
    localparam [BANK_W-1:0] EMRS_BA = EMRS_BA_INT[BANK_W-1:0];

    // elaboration check: an unknown module stops the elaboration of an
    // unsupported setting (Verilog-2001 has no $error)
    generate
        if (EMRS_EN != 0 && BANK_W < 2) begin : g_err_emrs
            sdr_ctrl_error_EMRS_EN_needs_BANK_W_2 u_err ();
        end
    endgenerate

    // controller states
    localparam [2:0] S_PWR  = 3'd0;     // power-up delay (NOP)
    localparam [2:0] S_PALL = 3'd1;     // PRECHARGE ALL
    localparam [2:0] S_IREF = 3'd2;     // initial AUTO REFRESH
    localparam [2:0] S_MRS  = 3'd3;     // MODE REGISTER SET
    localparam [2:0] S_EMRS = 3'd4;     // EXTENDED MODE REGISTER SET
    localparam [2:0] S_RUN  = 3'd5;     // normal operation

    //-------------------------------------------------------------
    // State
    //-------------------------------------------------------------
    reg [2:0]          state;
    reg [INI_W-1:0]    ini_cnt;         // power-up intervals / init refreshes
    reg [WAIT_W-1:0]   wait_cnt;        // cycles until the next command
    reg [RAS_W-1:0]    ras_cnt;         // ACTIVE -> PRECHARGE
    reg [RRD_W-1:0]    rrd_cnt;         // ACTIVE -> ACTIVE
    reg [WR_W-1:0]     wr_cnt;          // WRITE -> PRECHARGE
    reg [RW_W-1:0]     rw_cnt;          // READ -> write mode
    reg [REF_W-1:0]    ref_cnt;         // refresh interval
    reg                ref_pend;        // refresh requested
    reg                in_burst;        // burst started, last word not taken
    reg                wmode   = 1'b0;  // write mode (DQ driven)
    reg                wmode_q = 1'b0;  // wmode one cycle later
    reg [WO_W-1:0]     wo_cnt;          // write mode left -> READ
    reg [NB-1:0]       open_v;          // bank has an open row
    reg [NB*ROW_W-1:0] open_row;        // open row of each bank
    reg [RD_LAT-1:0]   rd_pipe;         // READ decisions in flight
    reg [RD_LAT-1:0]   rl_pipe;         // ... that carried cmd_last

    // command stage (core registers)
    reg                cs_n_c = 1'b1;  // power-up values as reset
    reg [2:0]          cmd_c  = 3'b111;
    reg [BANK_W-1:0]   ba_c;
    reg [ROW_W-1:0]    a_c;
    reg [BE_W-1:0]     dqm_c;
    reg [DQ_W-1:0]     dq_c;

    // I/O cell registers (no reset, no clock enable); power-up values
    // (declaration initialisers): NOP with CS_N high until the reset
    // values of the command stage arrive, DQ drivers off
    (* altera_attribute = "-name FAST_OUTPUT_REGISTER ON", IOB = "TRUE" *)
    reg                cke_p  = 1'b1;
    (* altera_attribute = "-name FAST_OUTPUT_REGISTER ON", IOB = "TRUE" *)
    reg                cs_n_p = 1'b1;
    (* altera_attribute = "-name FAST_OUTPUT_REGISTER ON", IOB = "TRUE" *)
    reg [2:0]          cmd_p  = 3'b111;
    (* altera_attribute = "-name FAST_OUTPUT_REGISTER ON", IOB = "TRUE" *)
    reg [BANK_W-1:0]   ba_p   = {BANK_W{1'b0}};
    (* altera_attribute = "-name FAST_OUTPUT_REGISTER ON", IOB = "TRUE" *)
    reg [ROW_W-1:0]    a_p    = {ROW_W{1'b0}};
    (* altera_attribute = "-name FAST_OUTPUT_REGISTER ON", IOB = "TRUE" *)
    reg [BE_W-1:0]     dqm_p  = {BE_W{1'b0}};
    (* altera_attribute = "-name FAST_OUTPUT_REGISTER ON", IOB = "TRUE" *)
    reg [DQ_W-1:0]     dq_p;
    (* altera_attribute = "-name FAST_OUTPUT_ENABLE_REGISTER ON", IOB = "TRUE" *)
    reg                oe_p   = 1'b0;
    wire [DQ_W-1:0]    dq_i_p;          // read capture register
    reg [DQ_W-1:0]     rd_data_q;

    //-------------------------------------------------------------
    // Head word
    //-------------------------------------------------------------
    wire [COL_W-1:0]  h_col  = cmd_addr[COL_W-1:0];
    wire [BANK_W-1:0] h_bank = cmd_addr[COL_W +: BANK_W];
    wire [ROW_W-1:0]  h_row  = cmd_addr[COL_W+BANK_W +: ROW_W];

    reg [NB-1:0] row_hit;
    integer b;
    always @(*) begin
        for (b = 0; b < NB; b = b + 1)
            row_hit[b] = open_v[b] && (open_row[b*ROW_W +: ROW_W] == h_row);
    end

    wire h_open  = open_v[h_bank];
    wire h_hit   = row_hit[h_bank];
    wire wait_z  = (wait_cnt == {WAIT_W{1'b0}});
    wire pre_ok  = (ras_cnt == {RAS_W{1'b0}}) && (wr_cnt == {WR_W{1'b0}});
    wire act_ok  = (rrd_cnt == {RRD_W{1'b0}});
    wire rw_ok   = (rw_cnt == {RW_W{1'b0}});
    wire wo_ok   = (wo_cnt == {WO_W{1'b0}});
    // the head is a read: leave write mode first
    wire w_leave = (state == S_RUN) && cmd_valid && !cmd_we && wmode;
    wire ref_tick = (ref_cnt == {REF_W{1'b0}});
    wire ref_go  = ref_pend && !(in_burst && cmd_valid);

    //-------------------------------------------------------------
    // Command decision
    //-------------------------------------------------------------
    reg [2:0]          d_cmd;
    reg [BANK_W-1:0]   d_ba;
    reg [ROW_W-1:0]    d_a;
    reg [WAIT_W-1:0]   d_wait;          // wait after the command - 1
    reg                d_pop, d_rd, d_wr, d_act, d_pre, d_pall, d_ref, d_mrs;

    always @(*) begin
        d_cmd  = C_NOP;
        d_ba   = h_bank;
        d_a    = {ROW_W{1'b0}};
        d_wait = {WAIT_W{1'b0}};
        d_pop  = 1'b0;
        d_rd   = 1'b0;
        d_wr   = 1'b0;
        d_act  = 1'b0;
        d_pre  = 1'b0;
        d_pall = 1'b0;
        d_ref  = 1'b0;
        d_mrs  = 1'b0;
        if (wait_z) begin
            case (state)
            S_PALL: begin
                d_cmd  = C_PRE;
                d_a[10] = 1'b1;
                d_pall = 1'b1;
                d_wait = LD_RP;
            end
            S_IREF: begin
                d_cmd  = C_REF;
                d_ref  = 1'b1;
                d_wait = LD_RFC;
            end
            S_MRS: begin
                d_cmd  = C_MRS;
                d_ba   = {BANK_W{1'b0}};
                d_a    = MRS_VAL;
                d_mrs  = 1'b1;
                d_wait = LD_MRD;
            end
            S_EMRS: begin
                d_cmd  = C_MRS;
                d_ba   = EMRS_BA;
                d_a    = EMRS_A;
                d_mrs  = 1'b1;
                d_wait = LD_MRD;
            end
            S_RUN: begin
                if (ref_go) begin
                    if (|open_v) begin
                        if (pre_ok) begin
                            d_cmd  = C_PRE;
                            d_a[10] = 1'b1;
                            d_pall = 1'b1;
                            d_wait = LD_RP;
                        end
                    end else begin
                        d_cmd  = C_REF;
                        d_ref  = 1'b1;
                        d_wait = LD_RFC;
                    end
                end else if (cmd_valid) begin
                    if (h_hit) begin
                        d_a[COL_W-1:0] = h_col;
                        if (!cmd_we) begin
                            if (!wmode && wo_ok) begin
                                d_cmd = C_RD;
                                d_rd  = 1'b1;
                                d_pop = 1'b1;
                            end
                        end else if (wmode) begin
                            d_cmd = C_WR;
                            d_wr  = 1'b1;
                            d_pop = 1'b1;
                        end
                    end else if (h_open) begin
                        if (pre_ok) begin
                            d_cmd  = C_PRE;
                            d_pre  = 1'b1;
                            d_wait = LD_RP;
                        end
                    end else if (act_ok) begin
                        d_cmd  = C_ACT;
                        d_a    = h_row;
                        d_act  = 1'b1;
                        d_wait = LD_RCD;
                    end
                end
            end
            default: ;
            endcase
        end
    end

    assign cmd_ready = d_pop;

    //-------------------------------------------------------------
    // Control registers
    //-------------------------------------------------------------
    always @(posedge clk) begin
        if (reset) begin
            state    <= S_PWR;
            ini_cnt  <= LD_INIT;
            wait_cnt <= {WAIT_W{1'b0}};
            ras_cnt  <= {RAS_W{1'b0}};
            rrd_cnt  <= {RRD_W{1'b0}};
            wr_cnt   <= {WR_W{1'b0}};
            rw_cnt   <= {RW_W{1'b0}};
            ref_cnt  <= LD_REFI;
            ref_pend <= 1'b0;
            in_burst <= 1'b0;
            wmode    <= 1'b0;
            wmode_q  <= 1'b0;
            wo_cnt   <= {WO_W{1'b0}};
            open_v   <= {NB{1'b0}};
            rd_pipe  <= {RD_LAT{1'b0}};
            rl_pipe  <= {RD_LAT{1'b0}};
            cs_n_c   <= 1'b1;
            cmd_c    <= C_NOP;
            dqm_c    <= {BE_W{1'b0}};
        end else begin
            // initialisation sequence
            case (state)
            S_PWR:
                if (ref_tick) begin
                    ini_cnt <= ini_cnt - 1'b1;
                    if (ini_cnt == 1)
                        state <= S_PALL;
                end
            S_PALL:
                if (d_pall) begin
                    ini_cnt <= LD_IREF;
                    state   <= S_IREF;
                end
            S_IREF:
                if (d_ref) begin
                    ini_cnt <= ini_cnt - 1'b1;
                    if (ini_cnt == 1)
                        state <= S_MRS;
                end
            S_MRS:
                if (d_mrs)
                    state <= (EMRS_EN != 0) ? S_EMRS : S_RUN;
            S_EMRS:
                if (d_mrs)
                    state <= S_RUN;
            default: ;
            endcase

            // timers
            if (d_cmd != C_NOP)
                wait_cnt <= d_wait;
            else if (!wait_z)
                wait_cnt <= wait_cnt - 1'b1;

            if (d_act)
                ras_cnt <= LD_RAS;
            else if (ras_cnt != {RAS_W{1'b0}})
                ras_cnt <= ras_cnt - 1'b1;

            if (d_act)
                rrd_cnt <= LD_RRD;
            else if (!act_ok)
                rrd_cnt <= rrd_cnt - 1'b1;

            if (d_wr)
                wr_cnt <= LD_WR;
            else if (wr_cnt != {WR_W{1'b0}})
                wr_cnt <= wr_cnt - 1'b1;

            if (d_rd)
                rw_cnt <= LD_RW;
            else if (!rw_ok)
                rw_cnt <= rw_cnt - 1'b1;

            // refresh interval (free running)
            if (ref_tick)
                ref_cnt <= LD_REFI;
            else
                ref_cnt <= ref_cnt - 1'b1;

            if (ref_tick)
                ref_pend <= 1'b1;
            else if (d_ref)
                ref_pend <= 1'b0;

            // burst tracking for the refresh deferral
            if (d_pop)
                in_burst <= !cmd_last;

            // write mode: left when the head is a read (the READ follows
            // W2R cycles later), entered for a waiting write once the
            // read data are off the bus
            if (w_leave)
                wmode <= 1'b0;
            else if (state == S_RUN && cmd_valid && cmd_we && rw_ok)
                wmode <= 1'b1;
            wmode_q <= wmode;

            if (w_leave)
                wo_cnt <= LD_WO;
            else if (!wo_ok)
                wo_cnt <= wo_cnt - 1'b1;

            // bank state
            if (d_pall)
                open_v <= {NB{1'b0}};
            if (d_pre)
                open_v[h_bank] <= 1'b0;
            if (d_act)
                open_v[h_bank] <= 1'b1;

            rd_pipe <= {rd_pipe[RD_LAT-2:0], d_rd};
            rl_pipe <= {rl_pipe[RD_LAT-2:0], d_rd & cmd_last};

            // command stage
            cs_n_c <= 1'b0;
            cmd_c  <= d_cmd;
            dqm_c  <= d_wr ? ~cmd_be : {BE_W{1'b0}};
        end
    end

    // data path registers without reset
    always @(posedge clk) begin
        if (d_act)
            open_row[h_bank*ROW_W +: ROW_W] <= h_row;
        ba_c <= d_ba;
        a_c  <= d_a;
        dq_c <= cmd_wdata;
    end

    //-------------------------------------------------------------
    // I/O registers
    //-------------------------------------------------------------
    always @(posedge clk) begin
        cke_p     <= 1'b1;
        cs_n_p    <= cs_n_c;
        cmd_p     <= cmd_c;
        ba_p      <= ba_c;
        a_p       <= a_c;
        dqm_p     <= dqm_c;
        dq_p      <= dq_c;
        oe_p      <= wmode | wmode_q;
        rd_data_q <= dq_i_p;
    end

    // Read capture register: in the I/O cells (RD_IOREG = 1) or in the
    // core (RD_IOREG = 0, see the header)
    generate
        if (RD_IOREG != 0) begin : g_cap_io
            (* altera_attribute = "-name FAST_INPUT_REGISTER ON", IOB = "TRUE" *)
            reg [DQ_W-1:0] cap;
            always @(posedge clk)
                cap <= dq_i;
            assign dq_i_p = cap;
        end else begin : g_cap_core
            (* altera_attribute = "-name FAST_INPUT_REGISTER OFF", IOB = "FALSE" *)
            reg [DQ_W-1:0] cap;
            always @(posedge clk)
                cap <= dq_i;
            assign dq_i_p = cap;
        end
    endgenerate

    assign sdram_cke   = cke_p;
    assign sdram_cs_n  = cs_n_p;
    assign sdram_ras_n = cmd_p[2];
    assign sdram_cas_n = cmd_p[1];
    assign sdram_we_n  = cmd_p[0];
    assign sdram_ba    = ba_p;
    assign sdram_addr  = a_p;
    assign sdram_dqm   = dqm_p;
    assign dq_o        = dq_p;
    assign dq_oe       = oe_p;

    assign rd_data  = rd_data_q;
    assign rd_valid = rd_pipe[RD_LAT-1];
    assign rd_last  = rl_pipe[RD_LAT-1];

endmodule


//-----------------------------------------------------------------
// sdr_ctrl_avalon - Avalon-MM slave around sdr_ctrl_core
//
// Accepted words go through a two-entry queue (head = entry 0) into the
// core. A read burst is expanded into one word per cycle by an address
// counter, waitrequest stays high until its last word is queued. A write
// burst is accepted word by word (the address counter supplies the
// addresses after the first one). waitrequest is a function of
// registers only: queue full, a read burst being expanded, or
// MAX_RD_BURSTS read bursts in flight (see 'Pending reads').
//-----------------------------------------------------------------
module sdr_ctrl_avalon #(
    parameter CLK_HZ     = 133333333,
    parameter CAS_LAT    = 3,
    parameter DQ_W       = 32,
    parameter ROW_W      = 13,
    parameter COL_W      = 9,
    parameter BANK_W     = 2,
    parameter BURST_W    = 5,
    parameter MAX_RD_BURSTS = 8,
    parameter T_RCD_PS   = 18000,
    parameter T_RP_PS    = 18000,
    parameter T_RAS_PS   = 42000,
    parameter T_RC_PS    = 60000,
    parameter T_RRD_PS   = 12000,
    parameter T_RFC_PS   = 80000,
    parameter T_WR_PS    = 15000,
    parameter T_MRD_CK   = 2,
    parameter T_REFI_PS  = 7800000,
    parameter T_INIT_PS  = 100000000,
    parameter INIT_REFS  = 2,
    parameter EMRS_EN    = 0,
    parameter EMRS_VAL   = 0,
    parameter RD_IOREG   = 1
) (
    input  wire                            clk,
    input  wire                            reset,

    // Avalon-MM slave
    input  wire [ROW_W+BANK_W+COL_W-1:0]   avs_address,
    input  wire                            avs_read,
    input  wire                            avs_write,
    input  wire [DQ_W-1:0]                 avs_writedata,
    input  wire [DQ_W/8-1:0]               avs_byteenable,
    input  wire [BURST_W-1:0]              avs_burstcount,
    output wire                            avs_waitrequest,
    output wire [DQ_W-1:0]                 avs_readdata,
    output wire                            avs_readdatavalid,

    // SDRAM
    output wire [ROW_W-1:0]                sdram_addr,
    output wire [BANK_W-1:0]               sdram_ba,
    output wire                            sdram_cas_n,
    output wire                            sdram_cke,
    output wire                            sdram_cs_n,
    inout  wire [DQ_W-1:0]                 sdram_dq,
    output wire [DQ_W/8-1:0]               sdram_dqm,
    output wire                            sdram_ras_n,
    output wire                            sdram_we_n
);

    localparam AW   = ROW_W + BANK_W + COL_W;
    localparam BE_W = DQ_W / 8;
    // queue entry: {we, last, be, addr, data}
    localparam QW   = 2 + BE_W + AW + DQ_W;

    function integer bits_for;          // bits to hold 0 .. v (>= 1)
        input integer v;
        integer n;
        begin
            n = 1;
            while ((1 << n) <= v)
                n = n + 1;
            bits_for = n;
        end
    endfunction

    localparam RB_W = bits_for(MAX_RD_BURSTS);
    localparam integer      RB_MAX_INT = MAX_RD_BURSTS;
    localparam [RB_W-1:0]   RB_MAX = RB_MAX_INT[RB_W-1:0];

    generate
        if (MAX_RD_BURSTS < 1) begin : g_err_rdb
            sdr_ctrl_error_MAX_RD_BURSTS_below_1 u_err ();
        end
    endgenerate

    //-------------------------------------------------------------
    // Burst address counter and queue input
    //-------------------------------------------------------------
    reg [1:0]          q_cnt;           // words in the queue (0..2)
    reg [QW-1:0]       q0, q1;          // q0 = head
    reg [AW-1:0]       bx_addr;         // address of the next burst word
    reg [BURST_W-1:0]  bx_left;         // words left in the burst (0: none)
    reg                bx_rd;           // read burst being expanded
    reg [RB_W-1:0]     rb_cnt;          // read bursts in flight
    wire               rd_last;         // last word of a read burst out

    wire q_full   = q_cnt[1];
    // read burst limit; a burst ending in this cycle frees its slot
    wire rb_full  = (rb_cnt == RB_MAX) & ~rd_last;
    assign avs_waitrequest = q_full | bx_rd | rb_full;

    wire               acc     = (avs_read | avs_write) & ~avs_waitrequest;
    wire               first   = (bx_left == {BURST_W{1'b0}});
    wire [AW-1:0]      in_addr = first ? avs_address : bx_addr;
    wire [BURST_W-1:0] in_left = first ? avs_burstcount : bx_left;
    wire               in_last = (in_left == {{(BURST_W-1){1'b0}}, 1'b1});
    wire               in_we   = ~bx_rd & avs_write;
    wire               push    = acc | (bx_rd & ~q_full);
    wire [QW-1:0]      q_in    = {in_we, in_last, avs_byteenable, in_addr, avs_writedata};

    wire               pop;

    always @(posedge clk) begin
        if (reset) begin
            q_cnt   <= 2'd0;
            bx_left <= {BURST_W{1'b0}};
            bx_rd   <= 1'b0;
            rb_cnt  <= {RB_W{1'b0}};
        end else begin
            q_cnt  <= q_cnt + {1'b0, push} - {1'b0, pop};
            if ((acc & avs_read) & ~rd_last)
                rb_cnt <= rb_cnt + 1'b1;
            else if (~(acc & avs_read) & rd_last)
                rb_cnt <= rb_cnt - 1'b1;
            if (push) begin
                bx_left <= in_left - 1'b1;
                bx_rd   <= (acc ? avs_read : bx_rd) & ~in_last;
            end
        end
    end

    // data registers without reset
    always @(posedge clk) begin
        if (push)
            bx_addr <= in_addr + 1'b1;
        if (pop || q_cnt == 2'd0)
            q0 <= q_full ? q1 : q_in;
        if (!q_full)
            q1 <= q_in;
    end

    //-------------------------------------------------------------
    // Core
    //-------------------------------------------------------------
    wire [DQ_W-1:0] dq_o;
    wire            dq_oe;

    sdr_ctrl_core #(
        .CLK_HZ    (CLK_HZ),
        .CAS_LAT   (CAS_LAT),
        .DQ_W      (DQ_W),
        .ROW_W     (ROW_W),
        .COL_W     (COL_W),
        .BANK_W    (BANK_W),
        .T_RCD_PS  (T_RCD_PS),
        .T_RP_PS   (T_RP_PS),
        .T_RAS_PS  (T_RAS_PS),
        .T_RC_PS   (T_RC_PS),
        .T_RRD_PS  (T_RRD_PS),
        .T_RFC_PS  (T_RFC_PS),
        .T_WR_PS   (T_WR_PS),
        .T_MRD_CK  (T_MRD_CK),
        .T_REFI_PS (T_REFI_PS),
        .T_INIT_PS (T_INIT_PS),
        .INIT_REFS (INIT_REFS),
        .EMRS_EN   (EMRS_EN),
        .EMRS_VAL  (EMRS_VAL),
        .RD_IOREG  (RD_IOREG)
    ) u_core (
        .clk         (clk),
        .reset       (reset),
        .cmd_valid   (q_cnt != 2'd0),
        .cmd_ready   (pop),
        .cmd_we      (q0[QW-1]),
        .cmd_last    (q0[QW-2]),
        .cmd_be      (q0[AW+DQ_W +: BE_W]),
        .cmd_addr    (q0[DQ_W +: AW]),
        .cmd_wdata   (q0[DQ_W-1:0]),
        .rd_data     (avs_readdata),
        .rd_valid    (avs_readdatavalid),
        .rd_last     (rd_last),
        .sdram_cke   (sdram_cke),
        .sdram_cs_n  (sdram_cs_n),
        .sdram_ras_n (sdram_ras_n),
        .sdram_cas_n (sdram_cas_n),
        .sdram_we_n  (sdram_we_n),
        .sdram_ba    (sdram_ba),
        .sdram_addr  (sdram_addr),
        .sdram_dqm   (sdram_dqm),
        .dq_o        (dq_o),
        .dq_oe       (dq_oe),
        .dq_i        (sdram_dq)
    );

    assign sdram_dq = dq_oe ? dq_o : {DQ_W{1'bz}};

endmodule

`default_nettype wire
