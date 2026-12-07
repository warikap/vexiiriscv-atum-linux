// E1.2-V testbench: pd_sim (vexii_axi + PD interconnect + 16550 UART +
// on-chip memories) at 125 MHz, single clock domain.
//
// Checks (all on the generated PD system, through hierarchical references):
//  m_axi_mem (AXI4, between the CPU and the PD master NI)
//   - AR/AW: INCR, size 4 B, len 0 or 15 (64-byte line, 64-byte aligned),
//     address in the RAM window
//   - no ID reused on the same channel while outstanding; peak outstanding
//     reads / writes / total, IDs seen on each channel, IDs shared R/W
//   - W beats per AW = len+1 with WLAST on the last beat only,
//     R beats per AR = len+1 with RLAST on the last beat only, RESP = OKAY
//   - R data equal to a shadow memory updated by the AXI W beats
//  ram.s1 (Avalon, behind the burst adapter)
//   - every Avalon write equals the next expanded AXI W beat (address,
//     data, byte enables), every Avalon read address equals the next
//     expanded AXI AR beat address (bursts split 1:1 and in order)
//   - number of Avalon reads / writes = number of AXI R / W beats
//  m_axi_periph (AXI4-Lite): peak outstanding reads / writes
//  uart: THR writes (DLAB = 0) form the console; the run stops at '\n'
//  irq: UART intr and the CPU irq[1] input (PD IRQ 0) seen high
//  end: RAM contents of SRC and DST equal the test pattern
`timescale 1ns / 1ps

module tb_top;
    localparam [31:0] RAM_BASE  = 32'h8000_0000;
    localparam [31:0] RAM_BYTES = 32'd65536;
    localparam int    REG_WORDS = 4096;
    localparam [31:0] GOLDEN    = 32'h9E37_79B1;
    localparam [31:0] SEED      = 32'h5A5A_0000;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    always #4 clk = ~clk;                  // 125 MHz

    wire sout, sout_oe, rts_n, dtr_n, out1_n, out2_n;

    pd_sim dut (
        .clk_clk             (clk),
        .reset_reset_n       (rst_n),
        .uart_serial_sin     (1'b1),
        .uart_serial_sout    (sout),
        .uart_serial_sout_oe (sout_oe),
        .uart_modem_cts_n    (1'b0),
        .uart_modem_rts_n    (rts_n),
        .uart_modem_dsr_n    (1'b0),
        .uart_modem_dcd_n    (1'b0),
        .uart_modem_ri_n     (1'b1),
        .uart_modem_dtr_n    (dtr_n),
        .uart_modem_out1_n   (out1_n),
        .uart_modem_out2_n   (out2_n)
    );

    //-------------------------------------------------------------
    // Bookkeeping
    //-------------------------------------------------------------
    int errors = 0;
    longint cyc = 0;
    longint maxcyc = 3000000;
    // issuing capabilities declared in vexii_axi_hw.tcl (passed by the Makefile)
    int mcap_rd = 0, mcap_wr = 0, mcap_tot = 0, pcap_rd = 0, pcap_wr = 0;

    task automatic err(input string s);
        errors++;
        if (errors <= 20) $display("[%0d] ERROR: %s", cyc, s);
    endtask

    // shadow of the RAM as written by AXI W beats (word address -> data)
    bit [31:0] shadow [int unsigned];

    // m_axi_mem
    typedef struct { bit [31:0] addr; bit [7:0] len; bit [3:0] id; } cmd_t;
    cmd_t   aw_q[$];                        // AW waiting for W beats
    bit [35:0] w_q[$];                      // {strb, data} beats waiting for AW (+last in bit 36)
    bit        wl_q[$];
    int        w_beat = 0;                  // next beat index in aw_q[0]
    int     rd_beats_left [int];            // per ARID: beats outstanding (one burst per ID)
    bit [31:0] rd_addr_next [int];
    int     wr_out [int];                   // per AWID: B outstanding
    int     n_rd_out = 0, n_wr_out = 0;
    int     max_rd_out = 0, max_wr_out = 0, max_tot_out = 0;
    int     n_ar = 0, n_aw = 0, n_ar16 = 0, n_aw16 = 0, n_rbeats = 0, n_wbeats = 0, n_b = 0;
    bit [15:0] arids_seen = 0, awids_seen = 0;
    int     same_id_rw = 0;
    // expanded beats expected on Avalon ram.s1
    bit [31:0] av_rd_exp[$];
    bit [67:0] av_wr_exp[$];                // {strb, addr, data}
    int     n_av_rd = 0, n_av_wr = 0;
    // m_axi_periph
    int     p_rd_out = 0, p_wr_out = 0, p_max_rd_out = 0, p_max_wr_out = 0, n_p_ar = 0, n_p_aw = 0;
    // hard limits of the netlist AxiLite4Bridge (E1.2-F1V): 16 reads (one
    // 64-byte GET), 1 write, never reads and writes in flight together
    localparam int P_RD_LIMIT = 16, P_WR_LIMIT = 1;
    longint p_rw_overlap_cyc = 0;
    int     p_max_rd_while_wr = 0;
    // uart
    bit     dlab = 0;
    string  console = "";
    bit     done = 0;
    bit     uart_irq_seen = 0, cpu_irq1_seen = 0;

    //-------------------------------------------------------------
    // Monitors (sampled at the rising edge, before the update)
    //-------------------------------------------------------------
    always @(posedge clk) if (rst_n) begin
        cyc <= cyc + 1;

        //---------------- m_axi_mem AR ----------------
        if (dut.cpu_m_axi_mem_arvalid && dut.cpu_m_axi_mem_arready) begin
            automatic bit [31:0] a = dut.cpu_m_axi_mem_araddr;
            automatic int id = dut.cpu_m_axi_mem_arid;
            automatic int len = dut.cpu_m_axi_mem_arlen;
            n_ar++;
            if (len == 15) n_ar16++;
            arids_seen[id] = 1;
            if (dut.cpu_m_axi_mem_arburst != 2'b01) err($sformatf("ARBURST %0d", dut.cpu_m_axi_mem_arburst));
            if (dut.cpu_m_axi_mem_arsize != 3'd2) err($sformatf("ARSIZE %0d", dut.cpu_m_axi_mem_arsize));
            if (len != 0 && len != 15) err($sformatf("ARLEN %0d", len));
            if (len == 15 && a[5:0] != 0) err($sformatf("AR burst not line aligned %h", a));
            if (a < RAM_BASE || a + 4*(len+1) > RAM_BASE + RAM_BYTES) err($sformatf("AR outside RAM %h", a));
            if (rd_beats_left.exists(id) && rd_beats_left[id] != 0) err($sformatf("ARID %0d reused while outstanding", id));
            if (wr_out.exists(id) && wr_out[id] != 0) same_id_rw++;
            rd_beats_left[id] = len + 1;
            rd_addr_next[id] = a;
            for (int k = 0; k <= len; k++) av_rd_exp.push_back(a + 4*k);
            n_rd_out++;
        end
        //---------------- m_axi_mem R ----------------
        if (dut.cpu_m_axi_mem_rvalid && dut.cpu_m_axi_mem_rready) begin
            automatic int id = dut.cpu_m_axi_mem_rid;
            n_rbeats++;
            if (!rd_beats_left.exists(id) || rd_beats_left[id] == 0) err($sformatf("R beat for idle RID %0d", id));
            else begin
                automatic bit [31:0] a = rd_addr_next[id];
                automatic bit [31:0] exp = shadow.exists(a >> 2) ? shadow[a >> 2] : 32'h0;
                if (dut.cpu_m_axi_mem_rdata !== exp)
                    err($sformatf("R data @%h: %h expected %h (RID %0d)", a, dut.cpu_m_axi_mem_rdata, exp, id));
                if (dut.cpu_m_axi_mem_rresp != 2'b00) err($sformatf("RRESP %0d @%h", dut.cpu_m_axi_mem_rresp, a));
                rd_beats_left[id]--;
                rd_addr_next[id] = a + 4;
                if (dut.cpu_m_axi_mem_rlast != (rd_beats_left[id] == 0))
                    err($sformatf("RLAST %0d with %0d beats left (RID %0d)", dut.cpu_m_axi_mem_rlast, rd_beats_left[id], id));
                if (rd_beats_left[id] == 0) n_rd_out--;
            end
        end
        //---------------- m_axi_mem AW ----------------
        if (dut.cpu_m_axi_mem_awvalid && dut.cpu_m_axi_mem_awready) begin
            automatic cmd_t c;
            c.addr = dut.cpu_m_axi_mem_awaddr;
            c.len  = dut.cpu_m_axi_mem_awlen;
            c.id   = dut.cpu_m_axi_mem_awid;
            n_aw++;
            if (c.len == 15) n_aw16++;
            awids_seen[c.id] = 1;
            if (dut.cpu_m_axi_mem_awburst != 2'b01) err($sformatf("AWBURST %0d", dut.cpu_m_axi_mem_awburst));
            if (dut.cpu_m_axi_mem_awsize != 3'd2) err($sformatf("AWSIZE %0d", dut.cpu_m_axi_mem_awsize));
            if (c.len != 0 && c.len != 15) err($sformatf("AWLEN %0d", c.len));
            if (c.len == 15 && c.addr[5:0] != 0) err($sformatf("AW burst not line aligned %h", c.addr));
            if (c.addr < RAM_BASE || c.addr + 4*(c.len+1) > RAM_BASE + RAM_BYTES) err($sformatf("AW outside RAM %h", c.addr));
            if (wr_out.exists(c.id) && wr_out[c.id] != 0) err($sformatf("AWID %0d reused while outstanding", c.id));
            if (rd_beats_left.exists(c.id) && rd_beats_left[c.id] != 0) same_id_rw++;
            wr_out[c.id] = (wr_out.exists(c.id) ? wr_out[c.id] : 0) + 1;
            aw_q.push_back(c);
            n_wr_out++;
        end
        //---------------- m_axi_mem W ----------------
        if (dut.cpu_m_axi_mem_wvalid && dut.cpu_m_axi_mem_wready) begin
            n_wbeats++;
            w_q.push_back({dut.cpu_m_axi_mem_wstrb, dut.cpu_m_axi_mem_wdata});
            wl_q.push_back(dut.cpu_m_axi_mem_wlast);
        end
        //---------------- m_axi_mem B ----------------
        if (dut.cpu_m_axi_mem_bvalid && dut.cpu_m_axi_mem_bready) begin
            automatic int id = dut.cpu_m_axi_mem_bid;
            n_b++;
            if (!wr_out.exists(id) || wr_out[id] == 0) err($sformatf("B for idle BID %0d", id));
            else begin wr_out[id]--; n_wr_out--; end
            if (dut.cpu_m_axi_mem_bresp != 2'b00) err($sformatf("BRESP %0d", dut.cpu_m_axi_mem_bresp));
        end
        if (n_rd_out > max_rd_out) max_rd_out = n_rd_out;
        if (n_wr_out > max_wr_out) max_wr_out = n_wr_out;
        if (n_rd_out + n_wr_out > max_tot_out) max_tot_out = n_rd_out + n_wr_out;

        // match W beats with AW commands (W may lead AW)
        // beat by beat: the PD NI forwards beats before the burst is complete
        while (aw_q.size() > 0 && w_q.size() > 0) begin
            automatic cmd_t c = aw_q[0];
            automatic int k = w_beat;
            automatic bit [35:0] b = w_q.pop_front();
            automatic bit l = wl_q.pop_front();
            automatic bit [31:0] wa = (c.addr + 4*k) >> 2;
            automatic bit [31:0] old = shadow.exists(wa) ? shadow[wa] : 32'h0;
            if (l != (k == c.len)) err($sformatf("WLAST %0d on beat %0d of %0d @%h", l, k, c.len + 1, c.addr));
            for (int j = 0; j < 4; j++) if (b[32+j]) old[8*j +: 8] = b[8*j +: 8];
            shadow[wa] = old;
            av_wr_exp.push_back({b[35:32], c.addr + 4*k, b[31:0]});
            if (k == c.len) begin
                void'(aw_q.pop_front());
                w_beat = 0;
            end else
                w_beat = k + 1;
        end

        //---------------- ram.s1 (Avalon) ----------------
        if (dut.mm_interconnect_0_ram_s1_read) begin
            automatic bit [31:0] a = RAM_BASE + {dut.mm_interconnect_0_ram_s1_address, 2'b00};
            n_av_rd++;
            if (av_rd_exp.size() == 0) err($sformatf("Avalon read @%h without AXI AR", a));
            else begin
                automatic bit [31:0] e = av_rd_exp.pop_front();
                if (a != e) err($sformatf("Avalon read @%h, expected @%h", a, e));
            end
        end
        if (dut.mm_interconnect_0_ram_s1_write) begin
            automatic bit [31:0] a = RAM_BASE + {dut.mm_interconnect_0_ram_s1_address, 2'b00};
            n_av_wr++;
            if (av_wr_exp.size() == 0) err($sformatf("Avalon write @%h without AXI W", a));
            else begin
                automatic bit [67:0] e = av_wr_exp.pop_front();
                if (a != e[63:32] || dut.mm_interconnect_0_ram_s1_writedata != e[31:0] ||
                    dut.mm_interconnect_0_ram_s1_byteenable != e[67:64])
                    err($sformatf("Avalon write @%h %h be %h, expected @%h %h be %h", a,
                        dut.mm_interconnect_0_ram_s1_writedata, dut.mm_interconnect_0_ram_s1_byteenable,
                        e[63:32], e[31:0], e[67:64]));
            end
        end

        //---------------- m_axi_periph (AXI4-Lite) ----------------
        if (dut.cpu_m_axi_periph_arvalid && dut.cpu_m_axi_periph_arready) begin p_rd_out++; n_p_ar++; end
        if (dut.cpu_m_axi_periph_rvalid && dut.cpu_m_axi_periph_rready) p_rd_out--;
        if (dut.cpu_m_axi_periph_awvalid && dut.cpu_m_axi_periph_awready) begin p_wr_out++; n_p_aw++; end
        if (dut.cpu_m_axi_periph_bvalid && dut.cpu_m_axi_periph_bready) p_wr_out--;
        if (p_rd_out > p_max_rd_out) p_max_rd_out = p_rd_out;
        if (p_wr_out > p_max_wr_out) p_max_wr_out = p_wr_out;
        if (p_rd_out > P_RD_LIMIT) err($sformatf("m_axi_periph: %0d reads in flight > %0d", p_rd_out, P_RD_LIMIT));
        if (p_wr_out > P_WR_LIMIT) err($sformatf("m_axi_periph: %0d writes in flight > %0d", p_wr_out, P_WR_LIMIT));
        if (p_rd_out > 0 && p_wr_out > 0) begin
            p_rw_overlap_cyc++;
            if (p_rd_out > p_max_rd_while_wr) p_max_rd_while_wr = p_rd_out;
            err($sformatf("m_axi_periph: reads (%0d) and writes (%0d) in flight together", p_rd_out, p_wr_out));
        end

        //---------------- uart / irq ----------------
        if (dut.irq_mapper_receiver0_irq) uart_irq_seen = 1;
        if (dut.cpu.irq[0]) cpu_irq1_seen = 1;     // port bit 0 of the 31-bit PD port
        if (dut.mm_interconnect_1_uart_avalon_slave_write) begin
            automatic int r = dut.mm_interconnect_1_uart_avalon_slave_address[8:2];
            automatic bit [7:0] d = dut.mm_interconnect_1_uart_avalon_slave_writedata[7:0];
            if (r == 3) dlab = d[7];
            else if (r == 0 && !dlab) begin
                if (d == 8'h0a) begin
                    $display("UART: %s", console);
                    done = 1;
                end else console = {console, string'(d)};
            end
        end
    end

    //-------------------------------------------------------------
    // Run
    //-------------------------------------------------------------
    initial begin
        if ($value$plusargs("maxcyc=%d", maxcyc)) ;
        if (!$value$plusargs("mcap_rd=%d", mcap_rd) || !$value$plusargs("mcap_wr=%d", mcap_wr) ||
            !$value$plusargs("mcap_tot=%d", mcap_tot) || !$value$plusargs("pcap_rd=%d", pcap_rd) ||
            !$value$plusargs("pcap_wr=%d", pcap_wr))
            $fatal(1, "missing +mcap_rd/+mcap_wr/+mcap_tot/+pcap_rd/+pcap_wr");
        repeat (20) @(posedge clk);
        rst_n = 1'b1;
        while (!done && cyc < maxcyc) @(posedge clk);
        repeat (50) @(posedge clk);
        finish_check();
        $finish;
    end

    task automatic finish_check();
        int ram_bad = 0;
        string ids_r = "", ids_w = "";
        for (int i = 0; i < 16; i++) begin
            if (arids_seen[i]) ids_r = {ids_r, $sformatf(" %0d", i)};
            if (awids_seen[i]) ids_w = {ids_w, $sformatf(" %0d", i)};
        end
        // RAM contents: SRC at word 0, DST at word REG_WORDS, pattern by index
        for (int i = 0; i < REG_WORDS; i++) begin
            automatic bit [31:0] exp = (i * GOLDEN) ^ SEED;
            if (dut.ram.ram.altera_syncram_component.mem[i] != exp) ram_bad++;
            if (dut.ram.ram.altera_syncram_component.mem[REG_WORDS + i] != exp) ram_bad++;
        end
        $display("---------------------------------------------------------------");
        $display("cycles                    : %0d", cyc);
        $display("console                   : \"%s\"", console);
        $display("m_axi_mem AR / 16-beat    : %0d / %0d, ARIDs:%s", n_ar, n_ar16, ids_r);
        $display("m_axi_mem AW / 16-beat    : %0d / %0d, AWIDs:%s", n_aw, n_aw16, ids_w);
        $display("m_axi_mem R beats / W beats / B : %0d / %0d / %0d", n_rbeats, n_wbeats, n_b);
        $display("m_axi_mem peak outstanding: rd %0d, wr %0d, total %0d", max_rd_out, max_wr_out, max_tot_out);
        $display("m_axi_mem same ID on R and W in flight: %0d", same_id_rw);
        $display("ram.s1 Avalon reads / writes : %0d / %0d (pending exp rd %0d wr %0d)",
                 n_av_rd, n_av_wr, av_rd_exp.size(), av_wr_exp.size());
        $display("m_axi_periph AR %0d, peak outstanding rd %0d, wr %0d", n_p_ar, p_max_rd_out, p_max_wr_out);
        $display("m_axi_periph AW %0d, cycles with rd and wr in flight together: %0d (limits rd %0d, wr %0d)",
                 n_p_aw, p_rw_overlap_cyc, P_RD_LIMIT, P_WR_LIMIT);
        $display("irq: uart intr seen %0d, cpu irq port bit 0 (irq[1]) seen %0d", uart_irq_seen, cpu_irq1_seen);
        $display("RAM SRC/DST words wrong   : %0d", ram_bad);
        if (!done) err("timeout: no console line");
        if (console != "PASS") err($sformatf("program reported \"%s\"", console));
        if (n_av_rd != n_rbeats) err("Avalon reads != AXI R beats");
        if (n_av_wr != n_wbeats) err("Avalon writes != AXI W beats");
        if (n_ar16 == 0 || n_aw16 == 0) err("no 16-beat bursts seen");
        $display("declared capability       : m_axi_mem rd %0d wr %0d total %0d, m_axi_periph rd %0d wr %0d",
                 mcap_rd, mcap_wr, mcap_tot, pcap_rd, pcap_wr);
        if (max_rd_out > mcap_rd)   err($sformatf("m_axi_mem: %0d reads in flight > readIssuingCapability %0d", max_rd_out, mcap_rd));
        if (max_wr_out > mcap_wr)   err($sformatf("m_axi_mem: %0d writes in flight > writeIssuingCapability %0d", max_wr_out, mcap_wr));
        if (max_tot_out > mcap_tot) err($sformatf("m_axi_mem: %0d in flight > combinedIssuingCapability %0d", max_tot_out, mcap_tot));
        if (p_max_rd_out > pcap_rd) err($sformatf("m_axi_periph: %0d reads in flight > readIssuingCapability %0d", p_max_rd_out, pcap_rd));
        if (p_max_wr_out > pcap_wr) err($sformatf("m_axi_periph: %0d writes in flight > writeIssuingCapability %0d", p_max_wr_out, pcap_wr));
        if (!uart_irq_seen || !cpu_irq1_seen) err("UART interrupt not seen at the CPU irq port");
        if (ram_bad != 0) err("RAM contents wrong");
        $display("errors                    : %0d", errors);
        $display("E12 RESULT: %s", errors == 0 ? "PASS" : "FAIL");
    endtask
endmodule
