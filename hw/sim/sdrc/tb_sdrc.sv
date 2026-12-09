// E10.2 testbench: sdr_ctrl_avalon (hw/ip/sdr_ctrl/sdr_ctrl.v) driven on its
// Avalon-MM burst slave, with sdram_model (hw/sim/sdram/sdram_model.sv,
// IS42VM32160G-6 + timing / protocol monitor) on the SDRAM pins. One clock,
// DRAM_CLK = clk (zero-delay, cycle based, see the model header).
//
// Address: 32-bit word address, mapping of sdr_ctrl {row, bank, col}:
//   row = addr[23:11], bank = addr[10:9], col = addr[8:0]
// so a linear burst past column 511 continues in the next bank (same row),
// and past column 511 of bank 3 in bank 0 of the next row.
//
// Phases:
//   1. requests presented during the controller init (held by waitrequest)
//   2. throughput (each phase starts with an idle, drained bus):
//      seq/random 16-beat write and read bursts, a random 16-beat R/W mix,
//      sequential single-word (burstcount 1) read and write streams
//   3. random traffic until +sim_ms: burstcount 1..16, bursts across the
//      end of a row (bank step and row step), all banks, partial byte
//      enables, read-after-write, R/W interleaving in hot rows, master idle
//      cycles inside write bursts, random gaps; address / burstcount are
//      randomised on non-first write beats (the slave must ignore them)
// Scoreboard: every read word is compared with a reference memory (written
// bytes) or the model fill pattern (never written bytes); at the end every
// written word is compared with the model storage.
//
// Plusargs: +sim_ms=<n> (default 70), +seed=<n>, +maxpend=<n> (master limit
//           on outstanding read words, default 0 = unlimited)
// Exit: "SDRC RESULT: PASS" and $finish, or $fatal (non-zero exit code).
`timescale 1ns / 1ps

`ifndef SDRC_OE
`define SDRC_OE dut.dq_oe
`endif

module tb_sdrc #(
    parameter int     TCK_PS   = 7500,
    parameter longint CLK_HZ   = 133333333,
    parameter int     CAS_LAT  = 3,
    parameter int     MAX_RD_BURSTS = 8,   // DUT parameter (read bursts in flight)
    parameter int     MAXPEND_DECL = 0     // declared maximumPendingReadTransactions (0 = no check)
);
    localparam int AW = 24;
    localparam int BCW = 5;

    reg clk = 1'b0;
    reg reset = 1'b1;
    always #(TCK_PS / 2000.0) clk = ~clk;

    // Avalon master (testbench side, burst interface)
    reg  [AW-1:0]  m_addr = '0;
    reg            m_read = 1'b0, m_write = 1'b0;
    reg  [31:0]    m_wdata = '0;
    reg  [3:0]     m_be = '0;
    reg  [BCW-1:0] m_bc = 1;
    wire           m_wait;
    wire [31:0]    m_rdata;
    wire           m_rvalid;

    // SDRAM pins
    wire [12:0] s_addr;
    wire [1:0]  s_ba;
    wire        s_cas_n, s_cke, s_cs_n, s_ras_n, s_we_n;
    wire [31:0] s_dq;
    wire [3:0]  s_dqm;
    wire        ctl_oe;

    sdr_ctrl_avalon #(
        .CLK_HZ(CLK_HZ), .CAS_LAT(CAS_LAT), .MAX_RD_BURSTS(MAX_RD_BURSTS)
    ) dut (
        .clk(clk), .reset(reset),
        .avs_address(m_addr), .avs_read(m_read), .avs_write(m_write),
        .avs_writedata(m_wdata), .avs_byteenable(m_be), .avs_burstcount(m_bc),
        .avs_waitrequest(m_wait), .avs_readdata(m_rdata), .avs_readdatavalid(m_rvalid),
        .sdram_addr(s_addr), .sdram_ba(s_ba), .sdram_cas_n(s_cas_n), .sdram_cke(s_cke),
        .sdram_cs_n(s_cs_n), .sdram_dq(s_dq), .sdram_dqm(s_dqm), .sdram_ras_n(s_ras_n),
        .sdram_we_n(s_we_n)
    );
    assign ctl_oe = `SDRC_OE;

    sdram_model #(.TCK_PS(TCK_PS)) u_mem (
        .clk(clk), .pwr_ok(!reset), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n),
        .cas_n(s_cas_n), .we_n(s_we_n), .ba(s_ba), .a(s_addr), .dqm(s_dqm),
        .dq(s_dq), .ctl_oe(ctl_oe)
    );

    // ------------------------------------------------------------------
    // Address mapping and reference memory
    // ------------------------------------------------------------------
    function automatic bit [23:0] model_key(bit [23:0] wa);   // {bank, row, col}
        return {wa[10:9], wa[23:11], wa[8:0]};
    endfunction
    function automatic bit [1:0] bank_of(bit [23:0] wa);
        bit [23:0] k = model_key(wa);
        return k[23:22];
    endfunction
    function automatic bit [23:0] mk(bit [1:0] b, bit [12:0] r, bit [8:0] c);
        return {r, b, c};
    endfunction

    function automatic bit [31:0] fill(bit [23:0] wa);
        return {8'hA5, model_key(wa)} ^ 32'h1234_5678;
    endfunction

    bit [31:0] rmem [int];
    bit [3:0]  rval [int];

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
    // Operations
    // ------------------------------------------------------------------
    typedef struct {
        bit        rd;
        bit [23:0] addr;
        int        bc;
        bit [3:0]  be   [16];
        bit [31:0] data [16];
        bit [15:0] widle;      // master idle cycle before write beat i (i > 0)
        int        gap;        // idle cycles before the command
        bit        drain;      // wait for all outstanding reads first
        int        ph;         // throughput phase (0 = none)
    } op_t;
    op_t ops [$];

    typedef struct {
        bit [23:0] addr;
        bit [31:0] exp;
        int        ph;
        bit        last;       // last word of a burst
    } rd_t;
    rd_t pend [$];

    function automatic op_t mk_op(bit rd, bit [23:0] a, int bc, int gap = 0, bit drain = 0,
                                  int ph = 0, bit part_be = 0, bit idles = 0);
        op_t o;
        o.rd = rd; o.addr = a; o.bc = bc; o.gap = gap; o.drain = drain; o.ph = ph; o.widle = '0;
        for (int i = 0; i < 16; i++) begin
            o.data[i] = $urandom;
            o.be[i] = 4'hf;
            if (part_be && $urandom_range(0, 3) == 0) begin
                o.be[i] = $urandom_range(1, 14);
            end
            if (idles && i > 0 && $urandom_range(0, 7) == 0) o.widle[i] = 1'b1;
        end
        return o;
    endfunction

    // ------------------------------------------------------------------
    // Throughput phases
    // ------------------------------------------------------------------
    localparam int NPH = 8;
    string  ph_name [NPH] = '{"", "seq write, burst 16", "seq read, burst 16", "random write, burst 16",
                              "random read, burst 16", "random R/W mix, burst 16",
                              "seq read, burstcount 1", "seq write, burstcount 1"};
    longint ph_t0 [NPH], ph_t1 [NPH], ph_bytes [NPH], ph_ref0 [NPH], ph_ref1 [NPH];
    localparam int PH_BURSTS = 2048;

    function automatic bit [23:0] rnd_line();
        bit [23:0] a = $urandom;
        return {a[23:4], 4'h0};
    endfunction

    task automatic gen_bw();
        bit [23:0] base = 24'h10_0000;
        for (int i = 0; i < PH_BURSTS; i++)
            ops.push_back(mk_op(0, base + 16 * i, 16, i == 0 ? 50 : 0, i == 0, 1));
        for (int i = 0; i < PH_BURSTS; i++)
            ops.push_back(mk_op(1, base + 16 * i, 16, i == 0 ? 50 : 0, i == 0, 2));
        for (int i = 0; i < PH_BURSTS; i++)
            ops.push_back(mk_op(0, rnd_line(), 16, i == 0 ? 50 : 0, i == 0, 3));
        for (int i = 0; i < PH_BURSTS; i++)
            ops.push_back(mk_op(1, rnd_line(), 16, i == 0 ? 50 : 0, i == 0, 4));
        for (int i = 0; i < PH_BURSTS; i++)
            ops.push_back(mk_op(i % 2 == 0, rnd_line(), 16, i == 0 ? 50 : 0, i == 0, 5));
        for (int i = 0; i < 16 * PH_BURSTS; i++)
            ops.push_back(mk_op(1, base + i, 1, i == 0 ? 50 : 0, i == 0, 6));
        for (int i = 0; i < 16 * PH_BURSTS; i++)
            ops.push_back(mk_op(0, base + 24'h8_0000 + i, 1, i == 0 ? 50 : 0, i == 0, 7));
        // end marker: drain before the random traffic
        ops.push_back(mk_op(1, 24'h0, 1, 50, 1, 0));
    endtask

    // ------------------------------------------------------------------
    // Random traffic
    // ------------------------------------------------------------------
    bit [1:0]  hot_b [16];
    bit [12:0] hot_r [16];

    function automatic int rnd_bc();
        return $urandom_range(0, 3) == 0 ? 16 : $urandom_range(1, 16);
    endfunction

    function automatic int rnd_gap();
        int s = $urandom_range(0, 15);
        if (s < 9) return 0;
        if (s < 14) return $urandom_range(1, 8);
        return $urandom_range(9, 150);
    endfunction

    function automatic bit [23:0] clip(bit [23:0] a, int bc);
        if (int'(a) > (1 << 24) - bc) return 24'((1 << 24) - bc);
        return a;
    endfunction

    task automatic gen_random();
        int kind = $urandom_range(0, 9);
        int bc, k, h;
        bit [23:0] a;
        bit rd;
        case (kind)
            0, 1: begin     // anywhere
                bc = rnd_bc();
                a = clip($urandom, bc);
                ops.push_back(mk_op($urandom_range(0, 1), a, bc, rnd_gap(), 0, 0, 1, 1));
            end
            2, 3: begin     // across the end of a row (column 511 -> 0)
                k = $urandom_range(1, 15);
                bc = $urandom_range(k + 1, 16);
                a = mk($urandom, $urandom, 9'(512 - k));
                a = clip(a, bc);
                ops.push_back(mk_op($urandom_range(0, 1), a, bc, rnd_gap(), 0, 0, 1, 1));
                if ($urandom_range(0, 1)) ops.push_back(mk_op(1, a, bc, 0));   // read back
            end
            4, 5, 6: begin  // hot rows: R/W interleaving in open rows
                for (int i = 0; i < $urandom_range(2, 8); i++) begin
                    h = $urandom_range(0, 15);
                    bc = rnd_bc();
                    a = clip(mk(hot_b[h], hot_r[h], 9'($urandom_range(0, 511))), bc);
                    ops.push_back(mk_op($urandom_range(0, 1), a, bc, i == 0 ? rnd_gap() : 0, 0, 0, 1, 1));
                end
            end
            7: begin        // write burst then read back immediately
                bc = rnd_bc();
                a = clip($urandom, bc);
                ops.push_back(mk_op(0, a, bc, rnd_gap(), 0, 0, 1, 1));
                ops.push_back(mk_op(1, a + $urandom_range(0, bc - 1), $urandom_range(1, 16), 0));
            end
            8: begin        // back-to-back read bursts, other banks / rows
                for (int i = 0; i < $urandom_range(2, 6); i++) begin
                    bc = rnd_bc();
                    ops.push_back(mk_op(1, clip($urandom, bc), bc, 0));
                end
            end
            default: begin  // writes to several banks, then reads
                for (int i = 0; i < 4; i++) begin
                    bc = rnd_bc();
                    a = clip(mk(2'(i), $urandom, $urandom), bc);
                    ops.push_back(mk_op(0, a, bc, 0, 0, 0, 1, 1));
                    ops.push_back(mk_op(1, a, bc, 0));
                end
            end
        endcase
    endtask

    // ------------------------------------------------------------------
    // Master + scoreboard
    // ------------------------------------------------------------------
    longint cyc = 0, sim_end_cyc;
    int     seed = 1, maxpend_lim = 0;
    longint n_err = 0, n_rd_bursts = 0, n_wr_bursts = 0, n_rd_words = 0, n_wr_words = 0;
    longint n_chk_words = 0;
    longint n_wait_cmd = 0, n_wait_wbeat_mid = 0, n_widle = 0, n_part_be = 0;
    longint n_cross_bank [2], n_cross_row [2];   // [rd]
    longint n_bc [2][17];
    longint n_bank [4];
    int     max_pend_words = 0, max_pend_bursts = 0, pend_bursts = 0;
    longint stall_cnt = 0, max_stall = 0;

    bit     cur_v = 0;
    op_t    cur;
    int     gap_cnt = 0, beat = 0;
    bit     idle_done = 0;
    bit     done = 0;
    bit     presented = 0;

    task automatic fail_now(input string s);
        $display("TB ERROR @%0t (cycle %0d): %s", $time, cyc, s);
        $display("SDRC RESULT: FAIL");
        $fatal(1, "SDRC FAIL");
    endtask

    task automatic note_burst(input op_t o);
        bit [23:0] last = o.addr + o.bc - 1;
        n_bc[o.rd][o.bc]++;
        n_bank[bank_of(o.addr)]++;
        if (o.addr[8:0] + o.bc > 512) begin
            if (o.addr[10:9] == 2'd3) n_cross_row[o.rd]++;
            else n_cross_bank[o.rd]++;
        end
        if (o.ph != 0 && ph_t0[o.ph] < 0) begin
            ph_t0[o.ph] = cyc; ph_ref0[o.ph] = u_mem.n_ref;
        end
        if (o.ph != 0) ph_bytes[o.ph] += 4 * o.bc;
    endtask

    always @(posedge clk) begin
        cyc++;
        if (!reset) begin
            // ---- read data ----
            if (m_rvalid) begin
                rd_t p;
                if (pend.size() == 0) begin
                    n_err++;
                    $display("TB ERROR @%0t: readdatavalid without a pending read", $time);
                end else begin
                    p = pend.pop_front();
                    n_chk_words++;
                    if (m_rdata !== p.exp) begin
                        n_err++;
                        if (n_err <= 20)
                            $display("TB ERROR @%0t (cycle %0d): read 0x%06h (bank %0d row %0d col %0d) got 0x%08h exp 0x%08h",
                                     $time, cyc, p.addr, bank_of(p.addr), model_key(p.addr) >> 9 & 13'h1fff,
                                     p.addr[8:0], m_rdata, p.exp);
                    end
                    if (p.last) pend_bursts--;
                    if (p.ph != 0) begin ph_t1[p.ph] = cyc; ph_ref1[p.ph] = u_mem.n_ref; end
                end
            end

            // ---- handshake of the values presented before this edge ----
            if (presented) begin
                if (!m_wait) begin
                    stall_cnt = 0;
                    if (cur.rd) begin
                        note_burst(cur);
                        n_rd_bursts++;
                        for (int i = 0; i < cur.bc; i++) begin
                            rd_t p;
                            p.addr = cur.addr + i; p.exp = expect_word(cur.addr + i);
                            p.ph = cur.ph; p.last = (i == cur.bc - 1);
                            pend.push_back(p);
                        end
                        n_rd_words += cur.bc;
                        pend_bursts++;
                        cur_v = 0;
                    end else begin
                        bit [23:0] wa = cur.addr + beat;
                        bit [31:0] w = rval.exists(wa) ? rmem[wa] : '0;
                        bit [3:0]  v = rval.exists(wa) ? rval[wa] : '0;
                        if (beat == 0) begin note_burst(cur); n_wr_bursts++; end
                        for (int i = 0; i < 4; i++)
                            if (cur.be[beat][i]) w[i*8 +: 8] = cur.data[beat][i*8 +: 8];
                        if (cur.be[beat] != 4'hf) n_part_be++;
                        rmem[wa] = w;
                        rval[wa] = v | cur.be[beat];
                        n_wr_words++;
                        if (cur.ph != 0) begin ph_t1[cur.ph] = cyc; ph_ref1[cur.ph] = u_mem.n_ref; end
                        beat++;
                        idle_done = 0;
                        if (beat == cur.bc) cur_v = 0;
                    end
                end else begin
                    if (beat == 0) n_wait_cmd++;
                    else n_wait_wbeat_mid++;
                    stall_cnt++;
                    if (stall_cnt > max_stall) max_stall = stall_cnt;
                    if (stall_cnt > 20000) fail_now("waitrequest stuck (deadlock)");
                end
            end
            if (pend.size() > max_pend_words) max_pend_words = pend.size();
            if (pend_bursts > max_pend_bursts) max_pend_bursts = pend_bursts;

            // ---- next request ----
            if (!cur_v && !done) begin
                if (ops.size() == 0) begin
                    if (cyc >= sim_end_cyc) done = 1;
                    else gen_random();
                end
                if (ops.size() != 0) begin
                    cur = ops.pop_front();
                    cur_v = 1; beat = 0; idle_done = 0;
                    gap_cnt = cur.gap;
                end
            end
            presented = 0;
            if (cur_v && beat == 0 && cur.drain && (pend.size() != 0)) begin
                m_read <= 1'b0; m_write <= 1'b0;
            end else if (cur_v && beat == 0 && gap_cnt > 0) begin
                gap_cnt--;
                m_read <= 1'b0; m_write <= 1'b0;
            end else if (cur_v && cur.rd && maxpend_lim > 0 && pend.size() + cur.bc > maxpend_lim) begin
                m_read <= 1'b0; m_write <= 1'b0;
            end else if (cur_v && !cur.rd && beat > 0 && cur.widle[beat] && !idle_done) begin
                // master idle cycle inside a write burst (write deasserted)
                idle_done = 1;
                n_widle++;
                m_read <= 1'b0; m_write <= 1'b0;
                m_addr <= $urandom; m_bc <= $urandom; m_wdata <= $urandom; m_be <= $urandom;
            end else if (cur_v) begin
                cur.drain = 0;
                presented = 1;
                m_read  <= cur.rd;
                m_write <= !cur.rd;
                if (beat == 0) begin
                    m_addr <= cur.addr;
                    m_bc   <= BCW'(cur.bc);
                end else begin
                    // Avalon: address and burstcount are sampled on the first beat only
                    m_addr <= $urandom;
                    m_bc   <= $urandom;
                end
                m_be    <= cur.rd ? $urandom : cur.be[beat];
                m_wdata <= cur.rd ? $urandom : cur.data[beat];
            end else begin
                m_read <= 1'b0; m_write <= 1'b0;
                m_addr <= $urandom; m_bc <= $urandom; m_wdata <= $urandom; m_be <= $urandom;
            end
        end
    end

    // ------------------------------------------------------------------
    // Control and report
    // ------------------------------------------------------------------
    initial begin
        int sim_ms = 70;
        longint n_mem_chk = 0, n_mem_err = 0;
        bit cov_ok = 1;
        real mhz = 1.0e6 / TCK_PS;
        bit [12:0] mr_exp = 13'(CAS_LAT << 4);   // BL1, sequential, CL, burst write
        if ($value$plusargs("sim_ms=%d", sim_ms)) ;
        if ($value$plusargs("seed=%d", seed)) ;
        if ($value$plusargs("maxpend=%d", maxpend_lim)) ;
        void'($urandom(seed));
        sim_end_cyc = longint'(sim_ms) * 1_000_000_000 / TCK_PS;
        for (int i = 0; i < NPH; i++) begin
            ph_t0[i] = -1; ph_t1[i] = -1; ph_bytes[i] = 0;
        end
        for (int i = 0; i < 16; i++) begin hot_b[i] = $urandom; hot_r[i] = $urandom; end
        // requests during init: held by waitrequest until the controller is ready
        ops.push_back(mk_op(0, mk(1, 5, 500), 16, 0, 0, 0, 1, 1));
        ops.push_back(mk_op(1, mk(1, 5, 500), 16, 0));
        gen_bw();
        $display("SDRC: DUT = sdr_ctrl_avalon, CLK_HZ %0d, CAS_LAT %0d, MAX_RD_BURSTS %0d, declared %0d",
                 CLK_HZ, CAS_LAT, MAX_RD_BURSTS, MAXPEND_DECL);
        $display("SDRC: %0d ms simulated (%0d clk, tCK %0d ps), seed %0d, maxpend %0d",
                 sim_ms, sim_end_cyc, TCK_PS, seed, maxpend_lim);
        repeat (10) @(posedge clk);
        reset = 1'b0;
        wait (done);
        repeat (500) @(posedge clk);
        if (pend.size() != 0) begin
            $display("TB ERROR: %0d read words never returned", pend.size());
            n_err++;
        end
        foreach (rval[a]) begin
            bit [23:0] wa = a;
            bit [23:0] k = model_key(wa);
            bit [31:0] m = u_mem.mem.exists(k) ? u_mem.mem[k] : fill(wa);
            bit [31:0] e = expect_word(wa);
            n_mem_chk++;
            if (m !== e) begin
                n_mem_err++;
                if (n_mem_err <= 10) $display("TB ERROR: storage 0x%06h model 0x%08h exp 0x%08h", wa, m, e);
            end
        end
        n_err += n_mem_err;

        $display("SDRC traffic: %0d read bursts (%0d words), %0d write bursts (%0d words), %0d read words checked, %0d words compared in storage",
                 n_rd_bursts, n_rd_words, n_wr_bursts, n_wr_words, n_chk_words, n_mem_chk);
        $display("SDRC waitrequest: %0d stalled command cycles, %0d stalled write beats inside a burst (beat > 0), max stall %0d clk",
                 n_wait_cmd, n_wait_wbeat_mid, max_stall);
        $display("SDRC master: %0d idle cycles inside write bursts, %0d partial byteenable beats, max outstanding reads %0d words / %0d bursts",
                 n_widle, n_part_be, max_pend_words, max_pend_bursts);
        $display("SDRC row-end crossings: read bank-step %0d row-step %0d, write bank-step %0d row-step %0d",
                 n_cross_bank[1], n_cross_row[1], n_cross_bank[0], n_cross_row[0]);
        $display("SDRC bursts per bank: %0d %0d %0d %0d", n_bank[0], n_bank[1], n_bank[2], n_bank[3]);
        begin
            string s = "SDRC burstcount histogram (rd/wr):";
            for (int b = 1; b <= 16; b++) begin
                s = {s, $sformatf(" %0d:%0d/%0d", b, n_bc[1][b], n_bc[0][b])};
                if (n_bc[1][b] == 0 || n_bc[0][b] == 0) cov_ok = 0;
            end
            $display("%s", s);
        end
        $display("SDRC throughput (tCK %0.3f ns, peak %0.1f MB/s = 4 B/clk; first command presented -> last beat accepted / last read data):",
                 TCK_PS / 1000.0, 4.0 * mhz);
        for (int p = 1; p < NPH; p++) begin
            longint c = ph_t1[p] - ph_t0[p] + 1;
            if (ph_t0[p] >= 0 && ph_t1[p] >= 0)
                $display("SDRC BW %-26s %8d B in %7d clk: %7.1f MB/s (%5.3f B/clk), %0d REF",
                         ph_name[p], ph_bytes[p], c, real'(ph_bytes[p]) * mhz / c,
                         real'(ph_bytes[p]) / c, ph_ref1[p] - ph_ref0[p]);
        end
        u_mem.report();

        // coverage
        if (n_cross_bank[0] == 0 || n_cross_bank[1] == 0 || n_cross_row[0] == 0 || n_cross_row[1] == 0) cov_ok = 0;
        if (n_bank[0] == 0 || n_bank[1] == 0 || n_bank[2] == 0 || n_bank[3] == 0) cov_ok = 0;
        if (n_part_be == 0 || n_widle == 0) cov_ok = 0;
        if (u_mem.n_r2w_same == 0 || u_mem.n_r2w_diff == 0 || u_mem.n_w2r_same == 0 || u_mem.n_w2r_diff == 0) cov_ok = 0;
        if (u_mem.ref_win_checks == 0) begin
            cov_ok = 0;
            $display("TB ERROR: no complete %0d-REF window (simulate > 64 ms)", u_mem.NREF);
        end
        if (n_wait_wbeat_mid == 0) cov_ok = 0;
        // init sequence: MRS value, init refreshes (the monitor checks order and timing)
        if (u_mem.mr_val != mr_exp) begin
            n_err++;
            $display("TB ERROR: MRS 0x%04h, expected 0x%04h (BL1, sequential, CL%0d, burst write)",
                     u_mem.mr_val, mr_exp, CAS_LAT);
        end
        if (!u_mem.init_pre || u_mem.n_ref_init < 2 || !u_mem.mrs_done) begin
            n_err++;
            $display("TB ERROR: incomplete init sequence");
        end
        if (MAXPEND_DECL > 0 && max_pend_bursts > MAXPEND_DECL) begin
            n_err++;
            $display("TB ERROR: %0d outstanding read bursts > declared maximumPendingReadTransactions %0d",
                     max_pend_bursts, MAXPEND_DECL);
        end
        if (cov_ok) $display("SDRC coverage: OK");
        else $display("SDRC coverage: MISSING (see the counters above)");
        $display("SDRC errors: data/protocol %0d, monitor %0d, DQ conflicts %0d, DQ turnaround %0d",
                 n_err, u_mem.errors, u_mem.n_dq_conflict, u_mem.n_dq_margin);
        if (n_err == 0 && u_mem.errors == 0 && cov_ok) begin
            $display("SDRC RESULT: PASS");
            $finish;
        end else begin
            $display("SDRC RESULT: FAIL");
            $fatal(1, "SDRC FAIL");
        end
    end
endmodule
