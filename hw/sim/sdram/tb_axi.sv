// E2.4 testbench (b): AXI4 master -> generated Platform Designer
// interconnect (AXI master NI, router, burst adapter, slave agent with
// rsp / rdata FIFOs) -> sdr_ctrl s1 (Avalon bursts) -> sdram_model. System e24
// (hw/sim/sdram/e24.tcl): the AXI master port axi_tb_port has the
// m_axi_mem interface properties of vexii_axi (ID 4, issuing capabilities
// taken from hw/ip/vexii/vexii_axi_hw.tcl by the Makefile: parameters
// RD_IC / WR_IC / COMB_IC, at most 8; at the time of E2.4 the capability
// 4, bursts up to 16 beats); SDRAM window 0x8000_0000, 64 MiB.
//
// Master (models the VexiiRiscv mBus behaviour and more):
//   - at most COMB_IC transactions in flight in total (RD_IC reads,
//     WR_IC writes), IDs unique among the transactions in flight and
//     shared by reads and writes (ID[2:0] = slot, ID[3] random)
//   - INCR, size 4 B; 64-byte lines (len 15, aligned), single beats
//     (len 0) and other lengths 2..16 inside one 64-byte block
//   - W beats may start before the AW handshake; random valid delays
//   - random R / B backpressure (rready / bready low)
//   - no two transactions in flight touch the same 64-byte line, so the
//     expected read data is defined (the shadow memory is updated when the
//     write is issued)
// Checks: R data against the shadow (and the model fill pattern for never
// written bytes), RLAST position, RID / BID belong to a transaction in
// flight, RESP OKAY, beat counts; outstanding read bursts at s1 <=
// MAXPEND_DECL (declared maximumPendingReadTransactions of sdr_ctrl, from
// the Makefile; 0 = no check); sdram_model timing monitor.
// Measurements (directed phase, no backpressure): 64-byte line read
// latency AR handshake -> first / last R beat after idle, 4 lines back to
// back (4 outstanding), write line then read line.
//
// Plusargs: +sim_ms=<n> (default 20), +seed=<n>
`timescale 1ns / 1ps

module tb_axi #(
    parameter int RD_IC = 4,
    parameter int WR_IC = 4,
    parameter int COMB_IC = 4,
    parameter int TCK_PS = 8000,        // clock period in ps (Makefile -G, from SYS_HZ)
    parameter int MAXPEND_DECL = 0      // declared maximumPendingReadTransactions of s1 (0 = no check)
);
    localparam [31:0] BASE = 32'h8000_0000;

    reg clk = 1'b0;
    reg rst_n = 1'b1;
    always #(TCK_PS / 2000.0) clk = ~clk;   // TCK_PS (default 8000 ps = 125 MHz)
    initial #1 rst_n = 1'b0;

    // AXI
    reg  [3:0]  awid = 0;  reg [31:0] awaddr = 0; reg [7:0] awlen = 0; reg awvalid = 0;
    wire        awready;
    reg  [31:0] wdata = 0; reg [3:0] wstrb = 0; reg wlast = 0; reg wvalid = 0;
    wire        wready;
    wire [3:0]  bid; wire [1:0] bresp; wire bvalid; reg bready = 0;
    reg  [3:0]  arid = 0;  reg [31:0] araddr = 0; reg [7:0] arlen = 0; reg arvalid = 0;
    wire        arready;
    wire [3:0]  rid; wire [31:0] rdata; wire [1:0] rresp; wire rlast; wire rvalid; reg rready = 0;

    wire [12:0] zs_addr; wire [1:0] zs_ba; wire zs_cas_n, zs_cke, zs_cs_n, zs_ras_n, zs_we_n;
    wire [31:0] zs_dq; wire [3:0] zs_dqm;

    e24 dut (
        .tb_awid(awid), .tb_awaddr(awaddr), .tb_awlen(awlen), .tb_awsize(3'd2), .tb_awburst(2'b01),
        .tb_awvalid(awvalid), .tb_awready(awready),
        .tb_wdata(wdata), .tb_wstrb(wstrb), .tb_wlast(wlast), .tb_wvalid(wvalid), .tb_wready(wready),
        .tb_bid(bid), .tb_bresp(bresp), .tb_bvalid(bvalid), .tb_bready(bready),
        .tb_arid(arid), .tb_araddr(araddr), .tb_arlen(arlen), .tb_arsize(3'd2), .tb_arburst(2'b01),
        .tb_arvalid(arvalid), .tb_arready(arready),
        .tb_rid(rid), .tb_rdata(rdata), .tb_rresp(rresp), .tb_rlast(rlast), .tb_rvalid(rvalid),
        .tb_rready(rready),
        .clk_clk(clk), .reset_reset_n(rst_n),
        .sdram_wire_addr(zs_addr), .sdram_wire_ba(zs_ba), .sdram_wire_cas_n(zs_cas_n),
        .sdram_wire_cke(zs_cke), .sdram_wire_cs_n(zs_cs_n), .sdram_wire_dq(zs_dq),
        .sdram_wire_dqm(zs_dqm), .sdram_wire_ras_n(zs_ras_n), .sdram_wire_we_n(zs_we_n)
    );

    sdram_model #(.TCK_PS(TCK_PS)) u_mem (
        .clk(clk), .pwr_ok(rst_n), .cke(zs_cke), .cs_n(zs_cs_n), .ras_n(zs_ras_n),
        .cas_n(zs_cas_n), .we_n(zs_we_n), .ba(zs_ba), .a(zs_addr), .dqm(zs_dqm),
        .dq(zs_dq), .ctl_oe(dut.sdram.sdram.dq_oe)
    );

    // ------------------------------------------------------------------
    // Shadow memory (word address inside the 64 MiB window)
    // ------------------------------------------------------------------
    bit [31:0] rmem [int];
    bit [3:0]  rval [int];

    function automatic bit [31:0] fill(bit [23:0] wa);
        return {8'hA5, wa[10:9], wa[23:11], wa[8:0]} ^ 32'h1234_5678;   // model key {bank, row, col} of sdr_ctrl {row, bank, col}
    endfunction

    function automatic bit [31:0] expect_word(bit [23:0] wa);
        bit [31:0] f = fill(wa);
        bit [31:0] r;
        if (!rval.exists(wa)) return f;
        r = rmem[wa];
        for (int i = 0; i < 4; i++)
            if (!rval[wa][i]) r[i*8 +: 8] = f[i*8 +: 8];
        return r;
    endfunction

    // ------------------------------------------------------------------
    // Transactions in flight (slot = ID[2:0])
    // ------------------------------------------------------------------
    typedef struct {
        bit        busy;
        bit        rd;
        bit [3:0]  id;
        bit [23:0] wa;          // first word address
        int        len;         // beats
        int        beat;        // R beats received / W beats sent
        longint    t_issue;     // AR / AW handshake edge
        longint    t_first;
        int        tag;
        longint    seq;         // issue order (responses in order per ID)
        longint    nref;
        bit [31:0] wd [16];
        bit [3:0]  ws [16];
    } tx_t;
    tx_t slot [8];
    int  n_rd_busy = 0, n_wr_busy = 0, max_rd_busy = 0, max_wr_busy = 0, max_busy = 0;
    int  n_busy = 0;

    longint seq_cnt = 0;
    // oldest transaction in flight with this ID and direction (-1: none)
    function automatic int find_slot(bit rd, bit [3:0] id);
        int f = -1;
        for (int s = 0; s < 8; s++)
            if (slot[s].busy && slot[s].rd == rd && slot[s].id == id && (f < 0 || slot[s].seq < slot[f].seq))
                f = s;
        return f;
    endfunction

    function automatic bit line_free(bit [23:0] wa);
        for (int s = 0; s < 8; s++)
            if (slot[s].busy && slot[s].wa[23:4] == wa[23:4]) return 0;
        return 1;
    endfunction

    // hot lines
    bit [23:0] hot [64];

    // stats
    longint cyc = 0, n_err = 0, n_rbeats = 0, n_wbeats = 0, n_rtx = 0, n_wtx = 0;
    longint n_rstall = 0, n_bstall = 0, n_wzero = 0;
    longint sim_end_cyc;
    int     seed = 1;
    longint tr_t0 = 0, tr_n = 0;
    // directed-phase measurements
    localparam int T_IDLE_LINE = 1, T_B2B_LINE = 2, T_WR_LINE = 3, T_RD_AFTER_WR = 4, T_B2B8 = 5;
    longint m_first_min [int], m_first_max [int], m_last_min [int], m_last_max [int], m_n [int];
    // 4 line reads back to back: first AR handshake -> last RLAST per group
    // groups: [0] 4 lines, [1] 8 lines
    longint b2b_t0 [2] = '{-1, -1}, b2b_min [2] = '{1 << 30, 1 << 30}, b2b_max [2] = '{0, 0},
            b2b_n [2] = '{0, 0}, b2b_ref [2] = '{0, 0};
    int     b2b_inflight [2] = '{0, 0};
    // s1 side (sdr_ctrl_avalon ports): outstanding read words / bursts
    int     s1_pend = 0, s1_pend_max = 0, s1_pend_b_max = 0;
    int     s1_bq [$];                 // remaining words of the outstanding read bursts
    longint s1_rd = 0, s1_wr = 0;

    task automatic meas(input int tag, input longint first, input longint last);
        if (!m_n.exists(tag)) begin
            m_n[tag] = 0; m_first_min[tag] = 1 << 30; m_first_max[tag] = 0;
            m_last_min[tag] = 1 << 30; m_last_max[tag] = 0;
        end
        m_n[tag]++;
        if (first < m_first_min[tag]) m_first_min[tag] = first;
        if (first > m_first_max[tag]) m_first_max[tag] = first;
        if (last < m_last_min[tag]) m_last_min[tag] = last;
        if (last > m_last_max[tag]) m_last_max[tag] = last;
    endtask

    // ------------------------------------------------------------------
    // Request generator
    // ------------------------------------------------------------------
    typedef struct { bit rd; bit [23:0] wa; int len; int tag; int gap; bit drain; bit rnd_strb; int fid; bit pat; } req_t;
    req_t q [$];

    task automatic gen_directed();
        req_t r;
        // boot ROM memtest mt_walking as seen on the mBus: 4 dirty lines
        // written back (AW ID 2) right after each other, then refilled
        // (AR IDs 0 / 3) in the order of the verify loop (p[i], p[32+i]:
        // lines 0, 2, then 1, 3); 64-word blocks at the window start,
        // the window end and random places
        for (int k = 0; k < 24; k++) begin
            bit [23:0] b = (k == 0) ? 24'h0 : (k == 1) ? 24'hFFFFC0 : (k == 2) ? 24'h7FFFC0 :
                           {18'($urandom), 6'h0};
            for (int l = 0; l < 4; l++) begin
                r = '{0, b + 24'(16 * l), 16, 0, (l == 0) ? 40 : 0, l == 0, 0, 2, 1};
                q.push_back(r);
            end
            for (int l = 0; l < 4; l++) begin
                int ln = (k % 2) ? l : ((l == 0) ? 0 : (l == 1) ? 2 : (l == 2) ? 1 : 3);
                r = '{1, b + 24'(16 * ln), 16, 0, 0, 0, 0, (l % 2) ? 3 : 0, 0};
                q.push_back(r);
            end
        end
        // idle line reads
        for (int i = 0; i < 8; i++) begin
            r = '{1, {2'(i), 13'(1000 + i), 9'(16 * i)} , 16, T_IDLE_LINE, 60, 1, 0, -1, 0};
            q.push_back(r);
        end
        // line reads back to back (up to RD_IC outstanding), 4 groups of 4
        for (int k = 0; k < 4; k++)
            for (int i = 0; i < 4; i++) begin
                r = '{1, {1'b0, 13'(1100 + k), 1'b0, 9'(64 * k + 16 * i)}, 16, T_B2B_LINE, (i == 0) ? 60 : 0, i == 0, 0, -1, 0};
                q.push_back(r);
            end
        // 8 line reads back to back (RD_IC >= 8: 8 outstanding), 4 groups
        for (int k = 0; k < 4; k++)
            for (int i = 0; i < 8; i++) begin
                r = '{1, {1'b1, 13'(1150 + k), 1'b0, 9'(128 * (k % 4) + 16 * i)}, 16, T_B2B8, (i == 0) ? 60 : 0, i == 0, 0, -1, 0};
                q.push_back(r);
            end
        // write line, then read it back
        for (int i = 0; i < 8; i++) begin
            r = '{0, {2'(i), 13'(1200 + i), 9'(16 * i)}, 16, T_WR_LINE, 60, 1, 0, -1, 0};
            q.push_back(r);
            r = '{1, {2'(i), 13'(1200 + i), 9'(16 * i)}, 16, T_RD_AFTER_WR, 0, 0, 0, -1, 0};
            q.push_back(r);
        end
    endtask

    task automatic gen_random();
        req_t r;
        int k = $urandom_range(0, 99);
        bit [23:0] wa = ($urandom_range(0, 9) == 0) ? 24'($urandom) : hot[$urandom_range(0, 63)];
        r.rd = $urandom_range(0, 1);
        r.tag = 0;
        r.drain = 0;
        r.fid = -1;
        r.pat = 0;
        r.gap = ($urandom_range(0, 2) == 0) ? $urandom_range(0, 40) : 0;
        r.rnd_strb = $urandom_range(0, 3) == 0;
        if (k < 60) begin                       // cache line
            r.wa = {wa[23:4], 4'h0}; r.len = 16;
        end else if (k < 85) begin              // single beat
            r.wa = wa; r.len = 1; r.rnd_strb = 1;
        end else begin                          // other lengths inside the 64-byte block
            r.len = $urandom_range(2, 16);
            r.wa = {wa[23:4], 4'($urandom_range(0, 16 - r.len))};
        end
        q.push_back(r);
    endtask

    // ------------------------------------------------------------------
    // Master
    // ------------------------------------------------------------------
    bit     cur_v = 0;
    req_t   cur;
    int     gap_cnt = 0;
    bit     done = 0;
    // write data channel: slot whose W beats are being sent (FIFO of slots)
    int     wq [$];
    int     aw_slot = -1, ar_slot = -1;

    always @(posedge clk) begin
        cyc++;
        if (rst_n) begin
            // ---------------- s1 monitor ----------------
            if (dut.sdram.sdram.avs_readdatavalid) begin
                if (s1_bq.size() == 0) begin
                    n_err++; $display("TB ERROR @%0t: s1 readdatavalid without a pending read", $time);
                end else begin
                    s1_bq[0]--;
                    if (s1_bq[0] == 0) void'(s1_bq.pop_front());
                end
                s1_pend--;
            end
            if (!dut.sdram.sdram.avs_waitrequest && dut.sdram.sdram.avs_read) begin
                int bc = dut.sdram.sdram.avs_burstcount;
                s1_pend += bc; s1_rd += bc; s1_bq.push_back(bc);
            end
            if (!dut.sdram.sdram.avs_waitrequest && dut.sdram.sdram.avs_write) s1_wr++;
            if (s1_pend > s1_pend_max) s1_pend_max = s1_pend;
            if (s1_bq.size() > s1_pend_b_max) s1_pend_b_max = s1_bq.size();

            // optional per-cycle trace of s1 (+trace=<first edge>,<count>)
            if (tr_n > 0 && cyc >= tr_t0 && cyc < tr_t0 + tr_n)
                $display("TRACE %0d: ar %0b/%0b r %0b/%0b/%0b s1 rd %0b wr %0b bc %0d wait %0b valid %0b a %06h cmd %0d",
                         cyc, arvalid, arready, rvalid, rready, rlast,
                         dut.sdram.sdram.avs_read, dut.sdram.sdram.avs_write, dut.sdram.sdram.avs_burstcount,
                         dut.sdram.sdram.avs_waitrequest, dut.sdram.sdram.avs_readdatavalid,
                         dut.sdram.sdram.avs_address, {zs_cs_n, zs_ras_n, zs_cas_n, zs_we_n});

            // ---------------- R ----------------
            if (rvalid && !rready) n_rstall++;
            if (rvalid && rready) begin
                int s = find_slot(1, rid);
                n_rbeats++;
                if (s < 0) begin
                    n_err++; $display("TB ERROR @%0t: R beat with unexpected RID %0h", $time, rid);
                end else begin
                    bit [23:0] a = slot[s].wa + slot[s].beat;
                    bit [31:0] e = expect_word(a);
                    if (slot[s].beat == 0) slot[s].t_first = cyc;
                    if (rdata !== e) begin
                        n_err++;
                        if (n_err <= 20) $display("TB ERROR @%0t: R 0x%08h got 0x%08h exp 0x%08h", $time,
                                                  BASE + 4 * a, rdata, e);
                    end
                    if (rresp != 2'b00) begin n_err++; $display("TB ERROR @%0t: RRESP %0d", $time, rresp); end
                    if (rlast != (slot[s].beat == slot[s].len - 1)) begin
                        n_err++; $display("TB ERROR @%0t: RLAST %0b at beat %0d of %0d", $time, rlast, slot[s].beat, slot[s].len);
                    end
                    slot[s].beat++;
                    if (slot[s].beat == slot[s].len) begin
                        if (slot[s].tag != 0 && u_mem.n_ref == slot[s].nref)
                            meas(slot[s].tag, slot[s].t_first - slot[s].t_issue, cyc - slot[s].t_issue);
                        if (slot[s].tag == T_B2B_LINE || slot[s].tag == T_B2B8) begin
                            int g = (slot[s].tag == T_B2B8);
                            b2b_inflight[g]--;
                            if (b2b_inflight[g] == 0 && u_mem.n_ref == b2b_ref[g]) begin
                                longint d = cyc - b2b_t0[g];
                                b2b_n[g]++;
                                if (d < b2b_min[g]) b2b_min[g] = d;
                                if (d > b2b_max[g]) b2b_max[g] = d;
                            end
                        end
                        slot[s].busy = 0; n_busy--; n_rd_busy--;
                    end
                end
            end

            // ---------------- B ----------------
            if (bvalid && !bready) n_bstall++;
            if (bvalid && bready) begin
                int s = find_slot(0, bid);
                if (s < 0 || slot[s].beat != slot[s].len) begin
                    n_err++; $display("TB ERROR @%0t: B with unexpected BID %0h", $time, bid);
                end else begin
                    if (bresp != 2'b00) begin n_err++; $display("TB ERROR @%0t: BRESP %0d", $time, bresp); end
                    if (slot[s].tag != 0) meas(slot[s].tag, 0, cyc - slot[s].t_issue);
                    slot[s].busy = 0; n_busy--; n_wr_busy--;
                end
            end

            // ---------------- AR / AW handshakes ----------------
            if (arvalid && arready) begin
                slot[ar_slot].t_issue = cyc; slot[ar_slot].nref = u_mem.n_ref;
                if (slot[ar_slot].tag == T_B2B_LINE || slot[ar_slot].tag == T_B2B8) begin
                    int g = (slot[ar_slot].tag == T_B2B8);
                    if (b2b_inflight[g] == 0) begin b2b_t0[g] = cyc; b2b_ref[g] = u_mem.n_ref; end
                    b2b_inflight[g]++;
                end
                ar_slot = -1; n_rtx++;
            end
            if (awvalid && awready) begin
                slot[aw_slot].t_issue = cyc; aw_slot = -1; n_wtx++;
            end
            // ---------------- W ----------------
            if (wvalid && wready) begin
                int s = wq[0];
                n_wbeats++;
                if (wstrb == 4'h0) n_wzero++;
                slot[s].beat++;
                if (slot[s].beat == slot[s].len) void'(wq.pop_front());
            end

            // ---------------- new transaction ----------------
            if (!cur_v && !done) begin
                if (q.size() == 0) begin
                    if (cyc >= sim_end_cyc) done = 1;
                    else gen_random();
                end
                if (q.size() != 0) begin cur = q.pop_front(); cur_v = 1; gap_cnt = cur.gap; end
            end
            if (cur_v && !(cur.drain && n_busy != 0)) begin
                if (gap_cnt > 0) gap_cnt--;
                else if (n_busy < COMB_IC && (cur.rd ? n_rd_busy < RD_IC : n_wr_busy < WR_IC) && line_free(cur.wa) && !(cur.rd && ar_slot >= 0) && !(!cur.rd && aw_slot >= 0)) begin
                    int s = 0;
                    while (slot[s].busy) s++;
                    slot[s].busy = 1; slot[s].rd = cur.rd; slot[s].id = (cur.fid >= 0) ? 4'(cur.fid) : {1'($urandom), 3'(s)};
                    slot[s].seq = seq_cnt++;
                    slot[s].wa = cur.wa; slot[s].len = cur.len; slot[s].beat = 0; slot[s].tag = cur.tag;
                    n_busy++;
                    if (cur.rd) n_rd_busy++; else n_wr_busy++;
                    if (n_busy > max_busy) max_busy = n_busy;
                    if (n_rd_busy > max_rd_busy) max_rd_busy = n_rd_busy;
                    if (n_wr_busy > max_wr_busy) max_wr_busy = n_wr_busy;
                    if (cur.rd) begin
                        ar_slot = s;
                    end else begin
                        for (int i = 0; i < cur.len; i++) begin
                            bit [23:0] a = cur.wa + i;
                            bit [31:0] w = rval.exists(a) ? rmem[a] : '0;
                            bit [3:0]  v = rval.exists(a) ? rval[a] : '0;
                            if (cur.pat) begin
                                // memtest mt_walking: word w of the 64-word block
                                int w = (cur.wa + i) & 63;
                                slot[s].wd[i] = (w < 32) ? (32'd1 << w) : ~(32'd1 << (w - 32));
                            end else
                                slot[s].wd[i] = $urandom;
                            slot[s].ws[i] = (cur.rnd_strb && !cur.pat) ? 4'($urandom) : 4'hf;
                            for (int j = 0; j < 4; j++)
                                if (slot[s].ws[i][j]) w[j*8 +: 8] = slot[s].wd[i][j*8 +: 8];
                            rmem[a] = w; rval[a] = v | slot[s].ws[i];
                        end
                        aw_slot = s;
                        wq.push_back(s);
                    end
                    cur_v = 0;
                end
            end

            // ---------------- drive (NBA) ----------------
            if (ar_slot >= 0 && (arvalid || $urandom_range(0, 3) != 0 || q.size() == 0 || cur.tag != 0)) begin
                arvalid <= 1'b1; arid <= slot[ar_slot].id;
                araddr <= BASE + 4 * slot[ar_slot].wa; arlen <= 8'(slot[ar_slot].len - 1);
            end else begin
                arvalid <= 1'b0; araddr <= $urandom;
            end
            if (aw_slot >= 0 && (awvalid || $urandom_range(0, 3) != 0 || slot[aw_slot].tag != 0)) begin
                awvalid <= 1'b1; awid <= slot[aw_slot].id;
                awaddr <= BASE + 4 * slot[aw_slot].wa; awlen <= 8'(slot[aw_slot].len - 1);
            end else begin
                awvalid <= 1'b0; awaddr <= $urandom;
            end
            if (wq.size() != 0 && (wvalid || $urandom_range(0, 4) != 0 || slot[wq[0]].tag != 0)) begin
                int s = wq[0];
                wvalid <= 1'b1;
                wdata <= slot[s].wd[slot[s].beat];
                wstrb <= slot[s].ws[slot[s].beat];
                wlast <= (slot[s].beat == slot[s].len - 1);
            end else begin
                wvalid <= 1'b0; wdata <= $urandom; wlast <= 1'b0;
            end
            // backpressure only in the random phase
            rready <= (cyc < sim_end_cyc / 8 && q.size() != 0) ? 1'b1 : ($urandom_range(0, 3) != 0);
            bready <= ($urandom_range(0, 3) != 0);
        end
    end

    // directed phase has rready = 1: keep it while directed requests remain
    // (the expression above uses q.size() != 0 during the directed phase)

    // ------------------------------------------------------------------
    // Control
    // ------------------------------------------------------------------
    function automatic string mline(int tag, string name);
        if (!m_n.exists(tag)) return $sformatf("  %-36s n=0", name);
        return $sformatf("  %-36s n=%0d first beat %0d..%0d clk, last beat %0d..%0d clk (%0.1f..%0.1f ns)", name,
                         m_n[tag], m_first_min[tag], m_first_max[tag], m_last_min[tag], m_last_max[tag],
                         m_last_min[tag] * TCK_PS / 1000.0, m_last_max[tag] * TCK_PS / 1000.0);
    endfunction

    bit cov_ok;
    initial begin
        int sim_ms = 20;
        if ($value$plusargs("sim_ms=%d", sim_ms)) ;
        if ($value$plusargs("seed=%d", seed)) ;
        if ($value$plusargs("trace_t0=%d", tr_t0)) ;
        if ($value$plusargs("trace_n=%d", tr_n)) ;
        void'($urandom(seed));
        sim_end_cyc = longint'(sim_ms) * 1_000_000_000 / TCK_PS;
        for (int i = 0; i < 64; i++) hot[i] = $urandom;
        for (int s = 0; s < 8; s++) slot[s].busy = 0;
        gen_directed();
        $display("E24X: %0d ms simulated (%0d clk), seed %0d", sim_ms, sim_end_cyc, seed);
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        wait (done);
        repeat (500) @(posedge clk);
        if (n_busy != 0) begin
            $display("TB ERROR: %0d transaction(s) never completed", n_busy); n_err++;
        end
        $display("E24X traffic: %0d read / %0d write transactions, %0d R / %0d W beats; s1: %0d read words %0d write beats",
                 n_rtx, n_wtx, n_rbeats, n_wbeats, s1_rd, s1_wr);
        $display("E24X W beats with WSTRB = 0: %0d (s1 writes + these = %0d, W beats %0d)", n_wzero, s1_wr + n_wzero, n_wbeats);
        $display("E24X backpressure: %0d R beats stalled by rready=0, %0d B stalled by bready=0", n_rstall, n_bstall);
        $display("E24X master: issuing capability read %0d write %0d combined %0d; max in flight read %0d write %0d total %0d",
                 RD_IC, WR_IC, COMB_IC, max_rd_busy, max_wr_busy, max_busy);
        $display("E24X s1: max outstanding read bursts %0d (declared maximumPendingReadTransactions %0d), words %0d",
                 s1_pend_b_max, MAXPEND_DECL, s1_pend_max);
        if (s1_pend != 0 || s1_bq.size() != 0) begin
            n_err++; $display("TB ERROR: %0d s1 read words never returned", s1_pend);
        end
        if (MAXPEND_DECL > 0 && s1_pend_b_max > MAXPEND_DECL) begin
            n_err++; $display("TB ERROR: %0d outstanding read bursts at s1 > declared %0d", s1_pend_b_max, MAXPEND_DECL);
        end
        $display("E24X latency from the AR/AW handshake edge (1 clk = %0.3f ns, rready = 1):", TCK_PS / 1000.0);
        $display("%s", mline(T_IDLE_LINE,   "line read (16 beats) after idle"));
        $display("%s", mline(T_B2B_LINE,    "line read, 4 lines back to back"));
        $display("%s", mline(T_B2B8,        "line read, 8 lines back to back"));
        $display("%s", mline(T_WR_LINE,     "line write (AW -> B)"));
        $display("%s", mline(T_RD_AFTER_WR, "line read right after a line write"));
        for (int g = 0; g < 2; g++)
            if (b2b_n[g] > 0)
                $display("E24X %0d lines (%0d B) back to back: first AR -> last RLAST %0d..%0d clk (%0d groups, %0.1f MB/s at the best)",
                         4 << g, 256 << g, b2b_min[g], b2b_max[g], b2b_n[g], (256.0 * (1 << g)) * (1.0e6 / TCK_PS) / b2b_min[g]);
        u_mem.report();
        // coverage as in hw/sim/sdrc/tb_sdrc.sv: WRITE after ACT and from an
        // open row, R->W / W->R in the same and another row, one complete
        // 8192-REF window (sdram_model coverage_ok() also requires
        // n_wr_other == 0, a property of the previous controller's command
        // pattern, not a requirement of the SDRAM)
        cov_ok = u_mem.n_wr_after_act > 0 && u_mem.n_wr_from_open > 0 &&
                 u_mem.n_r2w_same > 0 && u_mem.n_r2w_diff > 0 && u_mem.n_w2r_same > 0 &&
                 u_mem.n_w2r_diff > 0 && u_mem.ref_win_checks > 0;
        $display("E24X coverage: %s", cov_ok ? string'("OK") : string'("MISSING (see the SDRAM counters above)"));
        if (n_err == 0 && u_mem.errors == 0 && cov_ok) begin
            $display("E24X RESULT: PASS");
            $finish;
        end else begin
            $display("E24X RESULT: FAIL (tb errors %0d, monitor errors %0d)", n_err, u_mem.errors);
            $fatal(1, "E24X FAIL");
        end
    end
endmodule
