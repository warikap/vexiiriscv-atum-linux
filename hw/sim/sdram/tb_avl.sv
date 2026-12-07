// E2.4 testbench (a): generated SDRAM controller (Platform Designer IP
// <SYS>_sdram, the same parameters as hw/ip/sdram_test/pd_check.tcl)
// driven directly on its Avalon-MM slave s1, with the sdram_model
// (IS42VM32160G-6 + timing monitor) on the 'wire' conduit. 125 MHz, one
// clock, DRAM_CLK = clk (zero-delay).
//
// Traffic (one Avalon master, address = 32-bit word address of s1):
//   - requests during the controller init (held in its FIFO)
//   - directed latency phases after idle gaps: single reads (idle), 16-read
//     streams to one row at 1 request/clk (64-byte line), 16-write line
//     then 16-read line, R/W alternation inside one row, back-to-back reads
//     to another row of the same bank / another bank (miss), and a long
//     read stream across rows that is cut by refreshes
//   - random traffic until +sim_ms: single accesses anywhere, streams of
//     reads / writes / mixed in one row, line pairs, bank hops, random
//     byte enables, random gaps (0..60 clk) and bursts with no gap
// Scoreboard: every read is checked byte by byte against a reference
// memory (written bytes) or, for never written bytes, against the model's
// fill pattern at the documented address mapping
//   bank = {addr[23], addr[9]}, row = addr[22:10], column = addr[8:0].
// At the end, every written word is compared with the model storage.
//
// Plusargs: +sim_ms=<n> (default 66, > tREF so that the 64 ms refresh
//           window is checked), +seed=<n>, +maxpend=<n> (master limit on
//           outstanding reads, default 64 = only waitrequest throttles)
// Exit: $finish after "E24A RESULT: PASS|FAIL"; FAIL also sets a non-zero
//       exit code through $fatal.
`timescale 1ns / 1ps

// TCK_PS: clock period in ps (Makefile -G, from SYS_HZ)
module tb_avl #(
    parameter int TCK_PS = 8000
);
    reg clk = 1'b0;
    reg rst_n = 1'b1;
    always #(TCK_PS / 2000.0) clk = ~clk;   // TCK_PS (default 8000 ps = 125 MHz)
    initial #1 rst_n = 1'b0;               // asynchronous reset edge before the first clock

    // Avalon master signals
    reg  [23:0] az_addr = '0;
    reg  [3:0]  az_be_n = '1;
    reg  [31:0] az_data = '0;
    reg         az_rd_n = 1'b1;
    reg         az_wr_n = 1'b1;
    wire [31:0] za_data;
    wire        za_valid;
    wire        za_waitrequest;

    // SDRAM pins
    wire [12:0] zs_addr;
    wire [1:0]  zs_ba;
    wire        zs_cas_n, zs_cke, zs_cs_n, zs_ras_n, zs_we_n;
    wire [31:0] zs_dq;
    wire [3:0]  zs_dqm;

    `SDRAM_TOP dut (
        .clk            (clk),
        .reset_n        (rst_n),
        .az_addr        (az_addr),
        .az_be_n        (az_be_n),
        .az_cs          (1'b1),
        .az_data        (az_data),
        .az_rd_n        (az_rd_n),
        .az_wr_n        (az_wr_n),
        .za_data        (za_data),
        .za_valid       (za_valid),
        .za_waitrequest (za_waitrequest),
        .zs_addr        (zs_addr),
        .zs_ba          (zs_ba),
        .zs_cas_n       (zs_cas_n),
        .zs_cke         (zs_cke),
        .zs_cs_n        (zs_cs_n),
        .zs_dq          (zs_dq),
        .zs_dqm         (zs_dqm),
        .zs_ras_n       (zs_ras_n),
        .zs_we_n        (zs_we_n)
    );

    sdram_model #(.TCK_PS(TCK_PS)) u_mem (
        .clk(clk), .pwr_ok(rst_n), .cke(zs_cke), .cs_n(zs_cs_n), .ras_n(zs_ras_n),
        .cas_n(zs_cas_n), .we_n(zs_we_n), .ba(zs_ba), .a(zs_addr), .dqm(zs_dqm),
        .dq(zs_dq), .ctl_oe(dut.`SDRAM_CORE.oe)
    );

    // ------------------------------------------------------------------
    // Reference memory and address mapping
    // ------------------------------------------------------------------
    bit [31:0] rmem [int];
    bit [3:0]  rval [int];

    function automatic bit [31:0] fill(bit [23:0] wa);
        bit [1:0]  b = {wa[23], wa[9]};
        bit [12:0] r = wa[22:10];
        bit [8:0]  c = wa[8:0];
        return {8'hA5, b, r, c} ^ 32'h1234_5678;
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
    // Operation queue
    // ------------------------------------------------------------------
    typedef struct {
        bit        rd;
        bit [23:0] addr;
        bit [3:0]  be;          // active-high byte enables
        bit [31:0] data;
        int        gap;         // idle cycles before presenting
        bit        drain;       // wait until all reads returned first
        int        tag;         // measurement tag (0 = none)
    } op_t;
    op_t ops [$];

    typedef struct {
        bit [23:0] addr;
        bit [31:0] exp;
        longint    t_acc;
        int        tag;
        longint    nref;        // REF count at acceptance
    } rd_t;
    rd_t pend [$];

    // measurement tags
    localparam int T_IDLE = 1, T_LINE_FIRST = 2, T_LINE = 3, T_LINE_LAST = 4,
                   T_MISS_BANK = 5, T_MISS_ROW = 6, T_WLINE_RD_FIRST = 7,
                   T_WLINE_RD_LAST = 8, T_RW = 9, T_HIT = 10, T_LINE_W_FIRST = 11,
                   T_LINE_W_LAST = 12, T_INIT = 13;

    longint cyc = 0;
    longint n_rd = 0, n_wr = 0, n_chk_bytes = 0, n_fill_bytes = 0, n_err = 0;
    int     max_pend = 0;
    int     maxpend_lim = 64;
    longint wait_cycles = 0, acc_cycles = 0;
    longint sim_end_cyc;
    int     seed = 1;

    // latency statistics per tag
    longint lat_min [int], lat_max [int], lat_sum [int], lat_n [int];
    longint lat_n_ref [int];
    // line timing: first accept of a line -> last data
    longint line_t0 = -1, line_w_t0 = -1, line_ref0 = 0;
    longint line_min = 1000, line_max = 0, line_sum = 0, line_n = 0;
    longint wline_min = 1000, wline_max = 0, wline_n = 0;
    longint wl_rd_t0 = -1, wl_min = 1000, wl_max = 0, wl_n = 0;
    // read stream throughput (accepted reads per cycle inside the long stream)
    longint long_t0 = -1, long_t1 = -1, long_n = 0, long_ref0 = 0, long_ref1 = 0;

    task automatic stat(input int tag, input longint v, input bit had_ref);
        if (had_ref) begin
            if (!lat_n_ref.exists(tag)) lat_n_ref[tag] = 0;
            lat_n_ref[tag]++;
            return;             // refresh in between: not a clean sample
        end
        if (!lat_n.exists(tag)) begin
            lat_n[tag] = 0; lat_sum[tag] = 0; lat_min[tag] = 1 << 30; lat_max[tag] = 0;
        end
        lat_n[tag]++; lat_sum[tag] += v;
        if (v < lat_min[tag]) lat_min[tag] = v;
        if (v > lat_max[tag]) lat_max[tag] = v;
    endtask

    function automatic bit [23:0] mk(bit [1:0] b, bit [12:0] r, bit [8:0] c);
        return {b[1], r, b[0], c};
    endfunction

    function automatic op_t rd_op(bit [23:0] a, int gap = 0, bit drain = 0, int tag = 0);
        op_t o;
        o.rd = 1; o.addr = a; o.be = 4'hf; o.data = '0; o.gap = gap; o.drain = drain; o.tag = tag;
        return o;
    endfunction

    function automatic op_t wr_op(bit [23:0] a, bit [3:0] be, int gap = 0, bit drain = 0, int tag = 0);
        op_t o;
        o.rd = 0; o.addr = a; o.be = be; o.data = $urandom; o.gap = gap; o.drain = drain; o.tag = tag;
        return o;
    endfunction

    // hot rows for random traffic
    bit [1:0]  hot_b [32];
    bit [12:0] hot_r [32];

    // ------------------------------------------------------------------
    // Directed phases
    // ------------------------------------------------------------------
    task automatic gen_directed();
        // during init: one write + one read (stay in the FIFO until init_done)
        ops.push_back(wr_op(mk(0, 1, 3), 4'hf, 0, 0, T_INIT));
        ops.push_back(rd_op(mk(0, 1, 3), 0, 0, T_INIT));
        // idle single reads (gap 60 after drain)
        for (int i = 0; i < 16; i++)
            ops.push_back(rd_op(mk(i % 4, 100 + i, 7 * i), 60, 1, T_IDLE));
        // 16-read line streams (one row, consecutive columns, 64-byte aligned)
        for (int l = 0; l < 16; l++)
            for (int i = 0; i < 16; i++)
                ops.push_back(rd_op(mk(l % 4, 200 + l, 16 * l + i), i == 0 ? 60 : 0, i == 0,
                                    i == 0 ? T_LINE_FIRST : (i == 15 ? T_LINE_LAST : T_LINE)));
        // write line then read line (same row)
        for (int l = 0; l < 8; l++) begin
            for (int i = 0; i < 16; i++)
                ops.push_back(wr_op(mk(l % 4, 300 + l, 32 * l + i), $urandom, i == 0 ? 60 : 0, i == 0,
                                    i == 0 ? T_LINE_W_FIRST : (i == 15 ? T_LINE_W_LAST : 0)));
            for (int i = 0; i < 16; i++)
                ops.push_back(rd_op(mk(l % 4, 300 + l, 32 * l + i), 0, 0,
                                    i == 0 ? T_WLINE_RD_FIRST : (i == 15 ? T_WLINE_RD_LAST : 0)));
        end
        // R/W alternation in one row, back to back
        for (int l = 0; l < 4; l++)
            for (int i = 0; i < 8; i++) begin
                ops.push_back(wr_op(mk(l, 400 + l, i), 4'hf, (i == 0) ? 60 : 0, i == 0));
                ops.push_back(rd_op(mk(l, 400 + l, i), 0, 0, T_RW));
            end
        // direction changes, back to back: W->R and R->W in the same row
        // and to another row (same bank / other bank)
        for (int i = 0; i < 8; i++) begin
            ops.push_back(wr_op(mk(i % 4, 450 + i, i), 4'hf, 60, 1));
            ops.push_back(rd_op(mk(i % 4, 450 + i, i + 1)));           // W->R same row
            ops.push_back(wr_op(mk(i % 4, 450 + i, i + 2), 4'hf));     // R->W same row
            ops.push_back(rd_op(mk(i % 4, 460 + i, i)));               // W->R other row, same bank
            ops.push_back(wr_op(mk((i + 1) % 4, 470 + i, i), 4'h5));   // R->W other bank
            ops.push_back(rd_op(mk((i + 1) % 4, 470 + i, i)));         // W->R same row (check data)
        end
        // writes to an open write row after a gap (OPEN -> WR) and after an
        // ACTIVATE (WAIT -> WR)
        for (int i = 0; i < 8; i++) begin
            ops.push_back(wr_op(mk(i % 4, 480 + i, 0), 4'hf, 60, 1));
            for (int j = 1; j < 6; j++)
                ops.push_back(wr_op(mk(i % 4, 480 + i, j), $urandom, j));  // gap j cycles
            for (int j = 0; j < 6; j++)
                ops.push_back(rd_op(mk(i % 4, 480 + i, j)));
        end
        // misses: read row r then immediately row r' of the same bank, or
        // another bank
        for (int i = 0; i < 8; i++) begin
            ops.push_back(rd_op(mk(1, 500 + i, i), 60, 1));
            ops.push_back(rd_op(mk(1, 600 + i, i), 0, 0, T_MISS_ROW));
            ops.push_back(rd_op(mk(2, 500 + i, i), 60, 1));
            ops.push_back(rd_op(mk(3, 500 + i, i), 0, 0, T_MISS_BANK));
        end
        // long read stream: 4096 consecutive words (8 rows), cut by refresh
        for (int i = 0; i < 4096; i++) begin
            op_t o = rd_op(mk(i[10:9] ^ 2'b01, 700 + i[12:11], i[8:0]), i == 0 ? 60 : 0, i == 0, T_HIT);
            ops.push_back(o);
        end
        ops.push_back(rd_op(mk(0, 0, 0), 60, 1, -1));   // marks end of the long stream
        // byte enable patterns on one word each
        for (int be = 0; be < 16; be++) begin
            ops.push_back(wr_op(mk(be % 4, 800, be), be[3:0], 10, 0));
            ops.push_back(rd_op(mk(be % 4, 800, be), 0, 0));
        end
    endtask

    // ------------------------------------------------------------------
    // Random traffic generator (appends one pattern)
    // ------------------------------------------------------------------
    task automatic gen_random();
        int kind = $urandom_range(0, 99);
        int h = $urandom_range(0, 31);
        bit [1:0]  b = hot_b[h];
        bit [12:0] r = hot_r[h];
        int n;
        int gap = ($urandom_range(0, 3) == 0) ? 0 : $urandom_range(0, 60);
        if (kind < 15) begin                    // single access anywhere
            bit [23:0] a = $urandom;
            if ($urandom_range(0, 1)) ops.push_back(rd_op(a, gap));
            else ops.push_back(wr_op(a, $urandom, gap));
        end else if (kind < 35) begin           // read stream in a hot row
            int c0 = $urandom_range(0, 511);
            n = $urandom_range(1, 32);
            for (int i = 0; i < n; i++)
                ops.push_back(rd_op(mk(b, r, c0 + i), i == 0 ? gap : 0));
        end else if (kind < 55) begin           // write stream in a hot row
            int c0 = $urandom_range(0, 511);
            n = $urandom_range(1, 32);
            for (int i = 0; i < n; i++)
                ops.push_back(wr_op(mk(b, r, c0 + i), ($urandom_range(0, 3) == 0) ? $urandom : 4'hf, i == 0 ? gap : 0));
        end else if (kind < 70) begin           // mixed R/W in a hot row
            n = $urandom_range(2, 24);
            for (int i = 0; i < n; i++) begin
                bit [8:0] c = $urandom_range(0, 511);
                if ($urandom_range(0, 1)) ops.push_back(rd_op(mk(b, r, c), i == 0 ? gap : $urandom_range(0, 1)));
                else ops.push_back(wr_op(mk(b, r, c), $urandom, i == 0 ? gap : $urandom_range(0, 1)));
            end
        end else if (kind < 85) begin           // cache-line pair: write line, read it back
            int c0 = $urandom_range(0, 31) * 16;
            for (int i = 0; i < 16; i++) ops.push_back(wr_op(mk(b, r, c0 + i), 4'hf, i == 0 ? gap : 0));
            for (int i = 0; i < 16; i++) ops.push_back(rd_op(mk(b, r, c0 + i), 0));
        end else begin                          // bank / row hops between hot rows
            n = $urandom_range(2, 16);
            for (int i = 0; i < n; i++) begin
                int h2 = $urandom_range(0, 31);
                bit [8:0] c = $urandom_range(0, 511);
                if ($urandom_range(0, 2) != 0) ops.push_back(rd_op(mk(hot_b[h2], hot_r[h2], c), i == 0 ? gap : 0));
                else ops.push_back(wr_op(mk(hot_b[h2], hot_r[h2], c), $urandom, i == 0 ? gap : 0));
            end
        end
    endtask

    // ------------------------------------------------------------------
    // Master + scoreboard (single clocked process)
    // ------------------------------------------------------------------
    bit     cur_v = 0;
    op_t    cur;
    int     gap_cnt = 0;
    bit     done = 0;
    bit     long_active = 0;

    always @(posedge clk) begin
        cyc++;
        if (!rst_n) begin
            // nothing
        end else begin
            // ---- response ----
            if (za_valid) begin
                rd_t p;
                if (pend.size() == 0) begin
                    $display("TB ERROR @%0t: readdatavalid without a pending read", $time);
                    n_err++;
                end else begin
                    p = pend.pop_front();
                    if (za_data !== p.exp) begin
                        n_err++;
                        if (n_err <= 20)
                            $display("TB ERROR @%0t: read 0x%06h got 0x%08h exp 0x%08h", $time,
                                     p.addr, za_data, p.exp);
                    end
                    n_chk_bytes += 4;
                    if (p.tag > 0 && p.tag != T_LINE && p.tag != T_HIT && p.tag != T_INIT)
                        stat(p.tag, cyc - p.t_acc, u_mem.n_ref != p.nref);
                    if (p.tag == T_HIT) stat(T_HIT, cyc - p.t_acc, u_mem.n_ref != p.nref);
                    if (p.tag == T_LINE_LAST && line_t0 >= 0) begin
                        if (u_mem.n_ref == line_ref0) begin
                            longint d = cyc - line_t0;
                            line_n++; line_sum += d;
                            if (d < line_min) line_min = d;
                            if (d > line_max) line_max = d;
                        end
                    end
                    if (p.tag == T_WLINE_RD_LAST && line_w_t0 >= 0) begin
                        longint d = cyc - line_w_t0;
                        wl_n++;
                        if (d < wl_min) wl_min = d;
                        if (d > wl_max) wl_max = d;
                    end
                end
            end

            // ---- request handshake (values presented before this edge) ----
            if (cur_v && (!az_rd_n || !az_wr_n)) begin
                if (!za_waitrequest) begin
                    acc_cycles++;
                    if (cur.rd) begin
                        rd_t p;
                        p.addr = cur.addr; p.exp = expect_word(cur.addr); p.t_acc = cyc;
                        p.tag = cur.tag; p.nref = u_mem.n_ref;
                        pend.push_back(p);
                        n_rd++;
                        if (cur.tag == T_LINE_FIRST) begin line_t0 = cyc; line_ref0 = u_mem.n_ref; end
                        if (cur.tag == T_HIT) begin
                            if (long_t0 < 0) begin long_t0 = cyc; long_ref0 = u_mem.n_ref; end
                            long_t1 = cyc; long_n++; long_ref1 = u_mem.n_ref;
                        end
                    end else begin
                        bit [31:0] w = rval.exists(cur.addr) ? rmem[cur.addr] : '0;
                        bit [3:0]  v = rval.exists(cur.addr) ? rval[cur.addr] : '0;
                        for (int i = 0; i < 4; i++)
                            if (cur.be[i]) w[i*8 +: 8] = cur.data[i*8 +: 8];
                        rmem[cur.addr] = w;
                        rval[cur.addr] = v | cur.be;
                        n_wr++;
                        if (cur.tag == T_LINE_W_FIRST) line_w_t0 = cyc;
                    end
                    cur_v = 0;
                end else begin
                    wait_cycles++;
                end
            end
            if (pend.size() > max_pend) max_pend = pend.size();

            // ---- next request ----
            if (!cur_v && !done) begin
                if (ops.size() == 0) begin
                    if (cyc >= sim_end_cyc) done = 1;
                    else gen_random();
                end
                if (ops.size() != 0) begin
                    cur = ops.pop_front();
                    cur_v = 1;
                    gap_cnt = cur.gap;
                end
            end
            if (cur_v && (cur.drain && pend.size() != 0)) begin
                az_rd_n <= 1'b1; az_wr_n <= 1'b1;
            end else if (cur_v && gap_cnt > 0) begin
                gap_cnt--;
                az_rd_n <= 1'b1; az_wr_n <= 1'b1;
            end else if (cur_v && cur.rd && pend.size() >= maxpend_lim) begin
                az_rd_n <= 1'b1; az_wr_n <= 1'b1;
            end else if (cur_v) begin
                cur.drain = 0;
                az_addr <= cur.addr;
                az_be_n <= cur.rd ? 4'h0 : ~cur.be;
                az_data <= cur.data;
                az_rd_n <= !cur.rd;
                az_wr_n <= cur.rd;
            end else begin
                az_rd_n <= 1'b1; az_wr_n <= 1'b1;
                az_addr <= $urandom; az_data <= $urandom; az_be_n <= $urandom;
            end
        end
    end

    // ------------------------------------------------------------------
    // Control
    // ------------------------------------------------------------------
    function automatic string lat_line(int tag, string name);
        if (!lat_n.exists(tag)) return $sformatf("  %-34s n=0", name);
        return $sformatf("  %-34s n=%0d min %0d max %0d mean %0.2f clk (%0.1f..%0.1f ns)%s", name,
                         lat_n[tag], lat_min[tag], lat_max[tag], real'(lat_sum[tag]) / lat_n[tag],
                         lat_min[tag] * TCK_PS / 1000.0, lat_max[tag] * TCK_PS / 1000.0,
                         lat_n_ref.exists(tag) ? $sformatf(", %0d sample(s) with REF excluded", lat_n_ref[tag]) : "");
    endfunction

    bit cov_ok;
    initial begin
        int sim_ms = 66;
        longint n_mem_chk = 0, n_mem_err = 0;
        if ($value$plusargs("sim_ms=%d", sim_ms)) ;
        if ($value$plusargs("seed=%d", seed)) ;
        if ($value$plusargs("maxpend=%d", maxpend_lim)) ;
        void'($urandom(seed));
        sim_end_cyc = longint'(sim_ms) * 1_000_000_000 / TCK_PS;
        for (int i = 0; i < 32; i++) begin
            hot_b[i] = $urandom; hot_r[i] = $urandom;
        end
        gen_directed();
        $display("E24A: %0d ms simulated (%0d clk), seed %0d, maxpend %0d", sim_ms, sim_end_cyc, seed, maxpend_lim);
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        wait (done);
        // drain
        repeat (200) @(posedge clk);
        if (pend.size() != 0) begin
            $display("TB ERROR: %0d reads never returned", pend.size());
            n_err++;
        end
        // final storage comparison
        foreach (rval[a]) begin
            bit [23:0] wa = a;
            bit [23:0] k = {wa[23], wa[9], wa[22:10], wa[8:0]};
            bit [31:0] m = u_mem.mem.exists(k) ? u_mem.mem[k] : fill(wa);
            bit [31:0] e = expect_word(wa);
            n_mem_chk++;
            if (m !== e) begin
                n_mem_err++;
                if (n_mem_err <= 10) $display("TB ERROR: storage 0x%06h model 0x%08h exp 0x%08h", wa, m, e);
            end
        end
        n_err += n_mem_err;

        $display("E24A traffic: %0d reads, %0d writes accepted, %0d bytes checked, %0d words compared in storage",
                 n_rd, n_wr, n_chk_bytes, n_mem_chk);
        $display("E24A waitrequest: %0d request cycles stalled, %0d accepted; max outstanding reads %0d",
                 wait_cycles, acc_cycles, max_pend);
        $display("E24A latency, Avalon accept edge -> readdatavalid edge (1 clk = %0.3f ns):", TCK_PS / 1000.0);
        $display("%s", lat_line(T_IDLE,        "single read after idle"));
        $display("%s", lat_line(T_LINE_FIRST,  "line: first read (idle)"));
        $display("%s", lat_line(T_LINE_LAST,   "line: 16th read"));
        $display("%s", lat_line(T_HIT,         "stream (row hit, 4096 reads)"));
        $display("%s", lat_line(T_WLINE_RD_FIRST, "read line right after a write line"));
        $display("%s", lat_line(T_RW,          "read after write, same row"));
        $display("%s", lat_line(T_MISS_ROW,    "read, other row same bank (miss)"));
        $display("%s", lat_line(T_MISS_BANK,   "read, other bank (miss)"));
        if (line_n > 0)
            $display("E24A line (16 reads, 64 B) first accept -> last data: min %0d max %0d mean %0.2f clk = %0.1f..%0.1f ns (%0d lines w/o REF)",
                     line_min, line_max, real'(line_sum) / line_n, line_min * TCK_PS / 1000.0, line_max * TCK_PS / 1000.0, line_n);
        if (wl_n > 0)
            $display("E24A write line + read line: first write accept -> last read data %0d..%0d clk = %0.1f..%0.1f ns",
                     wl_min, wl_max, wl_min * TCK_PS / 1000.0, wl_max * TCK_PS / 1000.0);
        if (long_n > 1)
            $display("E24A long stream: %0d reads accepted in %0d clk (%0.3f req/clk, %0.1f MB/s), %0d REF during the stream",
                     long_n, long_t1 - long_t0 + 1, real'(long_n) / (long_t1 - long_t0 + 1),
                     real'(long_n) * 4.0 * (1.0e6 / TCK_PS) / (long_t1 - long_t0 + 1), long_ref1 - long_ref0);
        u_mem.report();
        cov_ok = u_mem.coverage_ok();
        if (n_err == 0 && u_mem.errors == 0 && cov_ok && max_pend <= 7) begin
            $display("E24A RESULT: PASS");
            $finish;
        end else begin
            if (max_pend > 7) $display("TB ERROR: more than 7 outstanding reads accepted (%0d)", max_pend);
            $display("E24A RESULT: FAIL (tb errors %0d, monitor errors %0d)", n_err, u_mem.errors);
            $fatal(1, "E24A FAIL");
        end
    end
endmodule
