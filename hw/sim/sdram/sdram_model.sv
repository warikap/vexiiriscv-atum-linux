// Behavioural model of the ISSI IS42VM32160G-6 Mobile SDR SDRAM (x32,
// 4 banks x 8192 rows x 512 columns) with a timing / protocol monitor.
//
// Zero-delay, cycle based: the model and the controller run on the same
// clock edge (no DRAM_CLK phase shift). Commands, addresses, DQM and write
// data are sampled at posedge clk; read data for a READ sampled at edge E
// is driven from edge E+CL-1 to edge E+CL (so the controller samples it at
// edge E+CL).
//
// Mode register: CAS latency 2/3, burst length 1/2/4/8/full page,
// sequential/interleaved, write burst mode (burst / single). A READ, WRITE
// or PRECHARGE terminates a running burst. Extended mode register (BA=10)
// is accepted and recorded (DS / PASR do not affect the model).
//
// Monitor (datasheet, speed grade -6, times in ps, checked on the cycle
// grid of TCK_PS):
//   init : CKE high; only NOP/INHIBIT until T_INIT after the power-up
//          reference (pwr_ok rising, i.e. reset release); then PRECHARGE
//          ALL, >= INIT_REFS AUTO REFRESH, MODE REGISTER SET before any
//          ACTIVE/READ/WRITE; EMRS presence is reported (not an error)
//   ACT  : bank idle, tRP after PRE, tRC after ACT (same bank), tRRD after
//          ACT (other bank), tRFC after REF, tMRD after MRS,
//          tDAL after the last write data in that bank
//   RD/WR: bank active, tRCD after ACT, column < 512, A10 = 0 (the model
//          does not support auto precharge and flags it)
//   PRE  : tRAS (min and max) after ACT, tDPL/tWR after the last write data
//   REF  : all banks idle, tRP after PRE, tRFC after REF, tMRD after MRS
//   MRS  : all banks idle, tRP, tRFC, tMRD; CL legal for TCK_PS (CL2 needs
//          tCK >= 10 ns), reserved fields zero
//   DQ   : controller and model never drive the bus in the same cycle
//   refresh: every row refreshed at least once per tREF, checked as
//          t(REF[k+8192]) - t(REF[k]) <= tREF for every k (8192 REF in
//          every 64 ms window); max gap and mean interval are reported
//
// Error count: 'errors'. Statistics are printed by report().
//
// Diagnostic fault injection (off by default, plusargs), modelling a
// one-beat skew of DQ[31:16] against DQ[15:0] / the command:
//   +fault_rd_hi  read data: DQ[31:16] of a beat come from the next beat of
//                 a read stream (the capture sees the following word)
//   +fault_wr_hi  write data: DQ[31:16] of a WRITE are taken from the bus in
//                 the following cycle when the controller still drives it
`timescale 1ns / 1ps

module sdram_model #(
    parameter int  TCK_PS    = 8000,
    parameter int  T_INIT_PS = 100_000_000,   // 100 us
    parameter int  INIT_REFS = 2,
    parameter int  TRCD_PS   = 18000,
    parameter int  TRP_PS    = 18000,
    parameter int  TRAS_PS   = 42000,
    parameter longint TRAS_MAX_PS = 100_000_000, // 100K ns
    parameter int  TRC_PS    = 60000,
    parameter int  TRRD_PS   = 12000,
    parameter int  TDPL_PS   = 15000,          // tDPL = tWR
    parameter int  TDAL_PS   = 30000,
    parameter int  TRFC_PS   = 80000,
    parameter int  TMRD_CK   = 2,
    parameter longint TREF_PS = 64'd64_000_000_000, // 64 ms
    parameter int  NREF      = 8192,
    parameter int  MAX_ERR_PRINT = 20
) (
    input  wire        clk,
    input  wire        pwr_ok,
    input  wire        cke,
    input  wire        cs_n,
    input  wire        ras_n,
    input  wire        cas_n,
    input  wire        we_n,
    input  wire [1:0]  ba,
    input  wire [12:0] a,
    input  wire [3:0]  dqm,
    inout  wire [31:0] dq,
    input  wire        ctl_oe       // controller output enable (contention check)
);
    // ------------------------------------------------------------------
    // Storage: sparse, word per {bank,row,col}; unwritten words read as a
    // deterministic pattern of their location
    // ------------------------------------------------------------------
    bit [31:0] mem [bit [23:0]];

    function automatic bit [31:0] rd_word(bit [1:0] b, bit [12:0] r, bit [8:0] c);
        bit [23:0] k = {b, r, c};
        if (mem.exists(k)) return mem[k];
        return {8'hA5, k} ^ 32'h1234_5678;
    endfunction

    // ------------------------------------------------------------------
    // State
    // ------------------------------------------------------------------
    longint cyc = 0;            // current edge index
    longint pwr_cyc = -1;       // edge where pwr_ok was first seen high
    int     errors = 0;
    int     warnings = 0;
    longint n_pre_ref_cmds = 0;
    bit     fault_rd_hi = 0, fault_wr_hi = 0;
    bit     wf_pend = 0;          // fault_wr_hi: write waiting for the next cycle
    bit [23:0] wf_k;
    bit [3:0]  wf_m;
    initial begin
        fault_rd_hi = $test$plusargs("fault_rd_hi");
        fault_wr_hi = $test$plusargs("fault_wr_hi");
        if (fault_rd_hi || fault_wr_hi)
            $display("SDRAM model: FAULT INJECTION rd_hi=%0d wr_hi=%0d", fault_rd_hi, fault_wr_hi);
    end

    // init tracking
    bit     init_pre = 0;
    int     init_refs = 0;
    bit     mrs_done = 0;
    bit     emrs_done = 0;
    longint first_cmd_cyc = -1;
    longint mrs_cyc_first = -1;
    bit [12:0] mr_val = '0;
    bit [12:0] emr_val = '0;

    // mode register decoded
    int     cl = 3;
    int     bl = 1;
    bit     bt_il = 0;          // interleaved
    bit     wb_single = 0;

    // per bank
    bit        b_act   [4];
    bit [12:0] b_row   [4];
    longint    b_t_act [4];
    longint    b_t_pre [4];
    longint    b_t_wr  [4];     // last write data edge
    longint    t_act_any = -1000000;
    longint    t_ref = -1000000;
    longint    t_mrs = -1000000;

    // burst engine
    bit        rd_burst = 0, wr_burst = 0;
    int        burst_left = 0, burst_idx = 0;
    bit [1:0]  burst_bank;
    bit [12:0] burst_row;
    bit [8:0]  burst_col0;

    // read data pipeline indexed by the edge at which the data must be
    // valid (sampled by the controller)
    typedef struct { bit v; bit [31:0] d; bit [3:0] m; } rq_t;
    rq_t rpipe [longint];

    // refresh statistics
    longint ref_t [$];          // edges of all REF commands (ring, NREF+1)
    longint n_ref = 0, n_ref_init = 0;
    longint ref_first = -1, ref_last = -1, ref_gap_max = 0;
    longint ref_gap_min = 64'h7fff_ffff_ffff_ffff;
    longint ref_win_max = 0;    // max t(REF[k+NREF]) - t(REF[k])
    longint ref_win_checks = 0;
    longint ref_after_init_first = -1;

    // command statistics
    longint n_act = 0, n_rd = 0, n_wr = 0, n_pre = 0, n_prea = 0, n_mrs = 0, n_emrs = 0;
    // DQ ownership: model drive / controller oe in the previous cycle
    bit     prev_md = 0, prev_co = 0;
    longint n_dq_conflict = 0, n_dq_margin = 0, n_ctl_oe_cycles = 0;
    // WRITE output-enable lead: oe must already be 1 in the cycle before
    // every WRITE; WRITEs classified by what precedes them
    bit [2:0] prev_rcw = 3'b111;     // command of the previous cycle (NOP if deselected)
    bit [2:0] last_cmd = 3'b111;     // last non-NOP command
    longint n_wr_after_act = 0, n_wr_from_open = 0, n_wr_stream = 0, n_wr_other = 0,
            n_wr_oe_late = 0;
    // read/write direction changes (consecutive RD/WR commands)
    bit     rw_seen = 0, rw_last_rd = 0;
    bit [1:0]  rw_last_bank;
    bit [12:0] rw_last_row;
    longint n_r2w_same = 0, n_r2w_diff = 0, n_w2r_same = 0, n_w2r_diff = 0;
    // minimum observed spacings (in cycles) for the report
    longint min_rcd = 1000, min_rp = 1000, min_ras = 1000, min_rc = 1000,
            min_dpl = 1000, min_rfc_any = 1000, min_rfc_ref = 1000, min_mrd = 1000,
            min_rrd = 1000, max_ras = 0;

    // DQ drive
    reg        oe_r = 0;
    reg [31:0] dq_r = '0;
    reg [3:0]  dqz_r = '0;      // read DQM: masked bytes go high-Z
    genvar gi;
    generate
        for (gi = 0; gi < 4; gi++) begin : g_dq
            assign dq[gi*8 +: 8] = (oe_r && !dqz_r[gi]) ? dq_r[gi*8 +: 8] : 8'bz;
        end
    endgenerate

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------
    function automatic longint ck(longint ps);   // ceil(ps / TCK)
        return (ps + TCK_PS - 1) / TCK_PS;
    endfunction

    task automatic err(input string s);
        errors++;
        if (errors <= MAX_ERR_PRINT)
            $display("SDRAM ERROR @%0t (edge %0d): %s", $time, cyc, s);
    endtask

    task automatic need(input string what, input longint since, input longint min_ck);
        if (cyc - since < min_ck)
            err($sformatf("%s: %0d clk < %0d clk", what, cyc - since, min_ck));
    endtask

    function automatic bit [8:0] burst_col(int i);
        bit [8:0] c;
        if (bl >= 512) return burst_col0 + i[8:0];
        if (bt_il) begin
            c = burst_col0 ^ i[8:0];
        end else begin
            c = burst_col0;
            c = (burst_col0 & ~(bl - 1)) | ((burst_col0 + i[8:0]) & (bl - 1));
        end
        return c;
    endfunction

    // ------------------------------------------------------------------
    // Command decode
    // ------------------------------------------------------------------
    wire [2:0] rcw = {ras_n, cas_n, we_n};
    wire       sel = !cs_n;

    always @(posedge clk) begin
        longint e;
        cyc++;
        e = cyc;
        if (pwr_ok && pwr_cyc < 0) pwr_cyc = e;

        // ---- fault_wr_hi: complete the previous WRITE with DQ[31:16] of this cycle ----
        if (wf_pend) begin
            if (ctl_oe)
                for (int i = 2; i < 4; i++)
                    if (!wf_m[i]) mem[wf_k][i*8 +: 8] = dq[i*8 +: 8];
            wf_pend = 0;
        end

        // ---- bus contention (values driven during the cycle before this edge) ----
        // same cycle: hard conflict; adjacent cycle: no turnaround margin
        // (SDRAM tLZ 1 ns after the launching edge, tHZ up to 5.5 ns into
        // the next cycle; FPGA output enable/disable takes several ns)
        if (ctl_oe) n_ctl_oe_cycles++;
        if (oe_r && ctl_oe) begin
            n_dq_conflict++;
            err("DQ contention: SDRAM and controller drive the bus in the same cycle");
        end else if ((oe_r && prev_co) || (prev_md && ctl_oe)) begin
            n_dq_margin++;
            err("DQ turnaround: controller oe in the cycle adjacent to SDRAM read data");
        end

        if (pwr_cyc >= 0 && !cke)
            err("CKE low (power-down / self refresh not expected)");

        // ---- write burst continuation (data sampled at this edge) ----
        if (wr_burst && !(sel && (rcw == 3'b100 || rcw == 3'b101 || rcw == 3'b010))) begin
            do_write_beat(e);
        end else if (wr_burst) begin
            wr_burst = 0;       // terminated by READ/WRITE/PRECHARGE
        end

        // ---- read burst continuation ----
        if (rd_burst && !(sel && (rcw == 3'b100 || rcw == 3'b101 || rcw == 3'b010))) begin
            sched_read_beat(e);
        end else if (rd_burst) begin
            rd_burst = 0;
        end

        // ---- new command ----
        if (sel && pwr_cyc >= 0) begin
            if (rcw != 3'b111) begin
                if (first_cmd_cyc < 0) begin
                    first_cmd_cyc = e;
                    if ((e - pwr_cyc) * TCK_PS < T_INIT_PS)
                        err($sformatf("first command %0d ns after power-up < %0d ns",
                                      (e - pwr_cyc) * TCK_PS / 1000, T_INIT_PS / 1000));
                end
            end
            case (rcw)
                3'b111: ; // NOP
                3'b011: cmd_act(e);
                3'b101: cmd_rd(e);
                3'b100: cmd_wr(e);
                3'b010: cmd_pre(e);
                3'b001: cmd_ref(e);
                3'b000: cmd_mrs(e);
                3'b110: err("BURST TERMINATE not expected");
            endcase
        end else if (sel && pwr_cyc < 0 && rcw != 3'b111) begin
            // before the reference (reset held): the datasheet only asks for
            // NOP/INHIBIT during the last part of the 100 us; counted
            n_pre_ref_cmds++;
        end

        // ---- history for the next edge ----
        prev_md = oe_r;
        prev_co = ctl_oe;
        prev_rcw = (sel && pwr_cyc >= 0) ? rcw : 3'b111;
        if (sel && pwr_cyc >= 0 && rcw != 3'b111) last_cmd = rcw;

        // ---- drive read data valid at edge e+1 ----
        if (rpipe.exists(e + 1)) begin
            oe_r  <= 1'b1;
            dq_r  <= (fault_rd_hi && rpipe.exists(e + 2)) ?
                     {rpipe[e + 2].d[31:16], rpipe[e + 1].d[15:0]} : rpipe[e + 1].d;
            dqz_r <= rpipe[e + 1].m;
            rpipe.delete(e + 1);
        end else begin
            oe_r  <= 1'b0;
            dqz_r <= '0;
        end

        // read DQM (latency 2) applies to data valid at e+2: the entry for
        // e+2 already exists when it was scheduled earlier
        if (rpipe.exists(e + 2)) rpipe[e + 2].m = rpipe[e + 2].m | dqm;
    end

    task automatic do_write_beat(input longint e);
        bit [8:0] c = burst_col(burst_idx);
        bit [23:0] k = {burst_bank, burst_row, c};
        bit [31:0] w = rd_word(burst_bank, burst_row, c);
        for (int i = 0; i < 4; i++)
            if (!dqm[i]) w[i*8 +: 8] = dq[i*8 +: 8];
        mem[k] = w;
        if (fault_wr_hi) begin wf_pend = 1; wf_k = k; wf_m = dqm; end
        b_t_wr[burst_bank] = e;
        burst_idx++;
        if (burst_idx >= burst_left) wr_burst = 0;
    endtask

    task automatic sched_read_beat(input longint e);
        bit [8:0] c = burst_col(burst_idx);
        rq_t q;
        q.v = 1; q.d = rd_word(burst_bank, burst_row, c); q.m = '0;
        rpipe[e + cl] = q;
        burst_idx++;
        if (burst_idx >= burst_left) rd_burst = 0;
    endtask

    function automatic bit init_ok_for_access();
        return init_pre && init_refs >= INIT_REFS && mrs_done;
    endfunction

    task automatic cmd_act(input longint e);
        int b = ba;
        n_act++;
        if (!init_ok_for_access()) err("ACTIVE before the init sequence completed");
        if (b_act[b]) err($sformatf("ACTIVE to active bank %0d", b));
        need("tRP (PRE->ACT)", b_t_pre[b], ck(TRP_PS));
        need("tRC (ACT->ACT same bank)", b_t_act[b], ck(TRC_PS));
        need("tDAL (write data->ACT)", b_t_wr[b], ck(TDAL_PS));
        if (t_act_any >= 0) need("tRRD (ACT->ACT)", t_act_any, ck(TRRD_PS));
        need("tRFC (REF->ACT)", t_ref, ck(TRFC_PS));
        need("tMRD (MRS->ACT)", t_mrs, TMRD_CK);
        if (e - b_t_pre[b] < min_rp) min_rp = e - b_t_pre[b];
        if (e - b_t_act[b] < min_rc) min_rc = e - b_t_act[b];
        if (e - t_ref < min_rfc_any) min_rfc_any = e - t_ref;
        if (e - t_mrs < min_mrd) min_mrd = e - t_mrs;
        if (t_act_any >= 0 && e - t_act_any < min_rrd) min_rrd = e - t_act_any;
        b_act[b] = 1; b_row[b] = a; b_t_act[b] = e; t_act_any = e;
    endtask

    task automatic start_burst(input longint e, input bit rd);
        int b = ba;
        burst_bank = ba; burst_row = b_row[b]; burst_col0 = a[8:0]; burst_idx = 0;
        burst_left = (!rd && wb_single) ? 1 : bl;
        if (a[12:11] != 0 || a[9] != 0)
            err($sformatf("%s column address with A12/A11/A9 set (0x%0h)", rd ? "READ" : "WRITE", a));
        if (a[10]) err("auto precharge (A10=1) not supported by the model");
        if (!init_ok_for_access()) err("READ/WRITE before the init sequence completed");
        if (!b_act[b]) err($sformatf("%s to idle bank %0d", rd ? "READ" : "WRITE", b));
        need("tRCD (ACT->RD/WR)", b_t_act[b], ck(TRCD_PS));
        if (e - b_t_act[b] < min_rcd) min_rcd = e - b_t_act[b];
        if (rw_seen && rw_last_rd != rd) begin
            bit same = (rw_last_bank == ba) && (rw_last_row == b_row[b]);
            if (rw_last_rd) begin if (same) n_r2w_same++; else n_r2w_diff++; end
            else begin if (same) n_w2r_same++; else n_w2r_diff++; end
        end
        rw_seen = 1; rw_last_rd = rd; rw_last_bank = ba; rw_last_row = b_row[b];
        if (rd) begin
            rd_burst = 1; wr_burst = 0;
            sched_read_beat(e);
        end else begin
            wr_burst = 1; rd_burst = 0;
            // classify and check the output-enable lead
            if (prev_rcw == 3'b100) n_wr_stream++;
            else if (last_cmd == 3'b011) n_wr_after_act++;      // WAIT -> WR
            else if (last_cmd == 3'b100) n_wr_from_open++;      // OPEN -> WR
            else n_wr_other++;
            if (!prev_co) begin
                n_wr_oe_late++;
                err("WRITE without controller oe in the previous cycle");
            end
            if (!ctl_oe) err("WRITE without controller oe in the WRITE cycle");
            // write data must not collide with read data still in flight
            if (rpipe.exists(e) || rpipe.exists(e + 1))
                err("WRITE while read data is still on the bus");
            do_write_beat(e);
        end
    endtask

    task automatic cmd_rd(input longint e);
        n_rd++;
        start_burst(e, 1);
    endtask

    task automatic cmd_wr(input longint e);
        n_wr++;
        start_burst(e, 0);
    endtask

    task automatic pre_bank(input longint e, input int b);
        if (b_act[b]) begin
            need($sformatf("tRAS (ACT->PRE bank %0d)", b), b_t_act[b], ck(TRAS_PS));
            if ((e - b_t_act[b]) * longint'(TCK_PS) > TRAS_MAX_PS)
                err($sformatf("tRAS max exceeded on bank %0d", b));
            need($sformatf("tDPL/tWR (write data->PRE bank %0d)", b), b_t_wr[b], ck(TDPL_PS));
            if (e - b_t_act[b] < min_ras) min_ras = e - b_t_act[b];
            if (e - b_t_act[b] > max_ras) max_ras = e - b_t_act[b];
            if (e - b_t_wr[b] < min_dpl) min_dpl = e - b_t_wr[b];
        end
        b_act[b] = 0;
        b_t_pre[b] = e;
    endtask

    task automatic cmd_pre(input longint e);
        if (a[10]) begin
            n_prea++;
            for (int b = 0; b < 4; b++) pre_bank(e, b);
            if (!init_pre) init_pre = 1;
        end else begin
            n_pre++;
            pre_bank(e, ba);
        end
        // a PRECHARGE cuts read data of a running burst after CL-1 edges;
        // single beats already scheduled stay (BL1 needs no cut)
    endtask

    function automatic bit all_idle();
        return !(b_act[0] || b_act[1] || b_act[2] || b_act[3]);
    endfunction

    task automatic cmd_ref(input longint e);
        longint gap;
        if (!init_pre) err("AUTO REFRESH before the init PRECHARGE ALL");
        if (!all_idle()) err("AUTO REFRESH with an active bank");
        for (int b = 0; b < 4; b++) need("tRP (PRE->REF)", b_t_pre[b], ck(TRP_PS));
        need("tRFC (REF->REF)", t_ref, ck(TRFC_PS));
        need("tMRD (MRS->REF)", t_mrs, TMRD_CK);
        if (e - t_ref < min_rfc_ref) min_rfc_ref = e - t_ref;
        if (!mrs_done) begin
            init_refs++;
            n_ref_init++;
        end
        // refresh window bookkeeping
        if (ref_last >= 0) begin
            gap = e - ref_last;
            if (gap > ref_gap_max) ref_gap_max = gap;
            if (gap < ref_gap_min) ref_gap_min = gap;
        end else begin
            ref_first = e;
        end
        if (mrs_done && ref_after_init_first < 0) ref_after_init_first = e;
        ref_last = e;
        n_ref++;
        ref_t.push_back(e);
        if (ref_t.size() > NREF) begin
            longint w = e - ref_t[0];
            ref_win_checks++;
            if (w > ref_win_max) ref_win_max = w;
            if (w * longint'(TCK_PS) > TREF_PS)
                err($sformatf("refresh: %0d REF span %0d ns > tREF %0d ns (REF #%0d)",
                              NREF, w * TCK_PS / 1000, TREF_PS / 1000, n_ref));
            void'(ref_t.pop_front());
        end
        t_ref = e;
    endtask

    task automatic cmd_mrs(input longint e);
        if (!all_idle()) err("MODE REGISTER SET with an active bank");
        for (int b = 0; b < 4; b++) need("tRP (PRE->MRS)", b_t_pre[b], ck(TRP_PS));
        need("tRFC (REF->MRS)", t_ref, ck(TRFC_PS));
        need("tMRD (MRS->MRS)", t_mrs, TMRD_CK);
        if (ba == 2'b00) begin
            n_mrs++;
            if (!init_pre || init_refs < INIT_REFS)
                err($sformatf("MRS before PRECHARGE ALL + %0d REF (refs %0d)", INIT_REFS, init_refs));
            mr_val = a;
            if (a[12:10] != 0 || a[8:7] != 0) err($sformatf("MRS reserved bits set: 0x%0h", a));
            case (a[6:4])
                3'b010: cl = 2;
                3'b011: cl = 3;
                default: begin err($sformatf("MRS reserved CAS latency %0d", a[6:4])); cl = 3; end
            endcase
            if (cl == 2 && TCK_PS < 10000) err("CL2 with tCK < 10 ns (tCK2 min)");
            case (a[2:0])
                3'b000: bl = 1;
                3'b001: bl = 2;
                3'b010: bl = 4;
                3'b011: bl = 8;
                3'b111: begin bl = 512; if (a[3]) err("full page with interleave"); end
                default: err($sformatf("MRS reserved burst length %0d", a[2:0]));
            endcase
            bt_il = a[3];
            wb_single = a[9];
            if (!mrs_done) mrs_cyc_first = e;
            mrs_done = 1;
        end else if (ba == 2'b10) begin
            n_emrs++;
            emrs_done = 1;
            emr_val = a;
            if (a[12:8] != 0 || a[4:3] != 0) err($sformatf("EMRS reserved bits set: 0x%0h", a));
        end else begin
            err($sformatf("MRS with BA=%0b (reserved)", ba));
        end
        t_mrs = e;
    endtask

    initial begin
        for (int b = 0; b < 4; b++) begin
            b_act[b] = 0; b_t_act[b] = -1000000; b_t_pre[b] = -1000000; b_t_wr[b] = -1000000;
        end
    end

    // ------------------------------------------------------------------
    // Report
    // ------------------------------------------------------------------
    task automatic report();
        real tck_ns = TCK_PS / 1000.0;
        $display("SDRAM init: power-up ref edge %0d, first command after %0.3f us, MRS at %0.3f us",
                 pwr_cyc, (first_cmd_cyc - pwr_cyc) * tck_ns / 1000.0,
                 (mrs_cyc_first - pwr_cyc) * tck_ns / 1000.0);
        $display("SDRAM init: %0d non-NOP command edge(s) before the power-up reference", n_pre_ref_cmds);
        $display("SDRAM init: PRECHARGE ALL %0s, init REF %0d (>= %0d), MRS 0x%04h (CL%0d BL%0d %s, WB %s), EMRS %s",
                 init_pre ? "yes" : "NO", n_ref_init, INIT_REFS, mr_val, cl, bl,
                 bt_il ? "interleaved" : "sequential", wb_single ? "single" : "burst",
                 emrs_done ? $sformatf("0x%04h", emr_val) : "not issued");
        $display("SDRAM cmds: ACT %0d RD %0d WR %0d PRE %0d PREALL %0d REF %0d MRS %0d EMRS %0d",
                 n_act, n_rd, n_wr, n_pre, n_prea, n_ref, n_mrs, n_emrs);
        $display("SDRAM min spacing [clk]: tRCD %0d (need %0d), tRP %0d (%0d), tRAS %0d (%0d, max seen %0d), tRC %0d (%0d), tRRD %0d (%0d)",
                 min_rcd, ck(TRCD_PS), min_rp, ck(TRP_PS), min_ras, ck(TRAS_PS), max_ras,
                 min_rc, ck(TRC_PS), min_rrd, ck(TRRD_PS));
        $display("SDRAM min spacing [clk]: tDPL/tWR %0d (%0d), REF->ACT %0d (tRFC %0d), REF->REF %0d (%0d), MRS->ACT %0d (tMRD %0d)",
                 min_dpl, ck(TDPL_PS), min_rfc_any, ck(TRFC_PS), min_rfc_ref, ck(TRFC_PS), min_mrd, TMRD_CK);
        if (n_ref > 1)
            $display("SDRAM refresh: %0d REF, interval min %0d max %0d clk, mean %0.4f us (after init: %0.4f us), %0d windows of %0d REF checked, max span %0.4f ms (tREF %0.1f ms)",
                     n_ref, ref_gap_min, ref_gap_max,
                     (ref_last - ref_first) * tck_ns / 1000.0 / (n_ref - 1),
                     (n_ref - n_ref_init > 1) ? (ref_last - ref_after_init_first) * tck_ns / 1000.0 / (n_ref - n_ref_init - 1) : 0.0,
                     ref_win_checks, NREF, ref_win_max * tck_ns / 1.0e6, TREF_PS / 1.0e9);
        $display("SDRAM DQ: controller oe cycles %0d, same-cycle conflicts %0d, adjacent-cycle (turnaround) %0d",
                 n_ctl_oe_cycles, n_dq_conflict, n_dq_margin);
        $display("SDRAM WRITE oe lead: after ACT (WAIT->WR) %0d, from open row (OPEN->WR) %0d, back-to-back %0d, other %0d; without oe in the previous cycle %0d",
                 n_wr_after_act, n_wr_from_open, n_wr_stream, n_wr_other, n_wr_oe_late);
        $display("SDRAM direction changes: R->W same row %0d, other row %0d; W->R same row %0d, other row %0d",
                 n_r2w_same, n_r2w_diff, n_w2r_same, n_w2r_diff);
        $display("SDRAM monitor: %0d error(s)", errors);
    endtask

    // coverage required by E2.4-R (both WRITE paths, all direction changes)
    function automatic bit coverage_ok();
        bit ok = (n_wr_after_act > 0) && (n_wr_from_open > 0) && (n_r2w_same > 0) &&
                 (n_r2w_diff > 0) && (n_w2r_same > 0) && (n_w2r_diff > 0) && (n_wr_other == 0);
        $display("SDRAM coverage: %s", ok ? "OK" : "MISSING (see the counters above)");
        return ok;
    endfunction
endmodule
