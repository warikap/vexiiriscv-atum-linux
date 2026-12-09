// E2.4 SoC testbench: the board Platform Designer system (derived from
// hw/AtumVexii/src/qsys/system.tcl by gen_soc_tcl.py: IOPLL, Reset Release
// and the DRAM_CLK DDIO removed, everything else unchanged) with the boot
// ROM image hw/bootrom/bootrom.mem, the SDRAM controller sdr_ctrl and
// sdram_model.sv (IS42VM32160G-6 + timing monitor) on the SDRAM conduit.
// One clock, period TCK_PS (Makefile -G, from SYS_HZ of the system); DRAM_CLK phase / I/O delays are not modelled.
//
// The console is taken from the UART THR writes (DLAB = 0). The run ends
// after the boot memtest line ("DDR test ... PASS (...)" or "... FAIL:
// ...") or at +maxcyc.
// Result "E24S RESULT: PASS": memtest PASS and 0 monitor errors.
// Plusargs: +rom=<bootrom.mem> (required), +maxcyc=<n> (default 60M),
//           SDRAM model fault injection (+fault_rd_hi / +fault_wr_hi)
//
// E10.5 additions:
//   the controller is sdr_ctrl (the only one since E10.8): DQ output
//             enable dut.sdram.sdram.dq_oe, word address mapping
//             {row, bank, col}
//   +ddr_load=<file.bin>  preload the SDRAM model with a binary image at
//             SDRAM offset 0 (CPU address 0x8000_0000), little endian
//   +osbi     OpenSBI mode (with +ddr_load=fw_payload.bin and the stub ROM
//             of hw/sim/tests/opensbi): the run ends at the console line
//             "SRST returned" (default test payload) or at +maxcyc.
//             Result "E24O RESULT: PASS": banner "OpenSBI v1.4",
//             "PAYLOAD RESULT: PASS", "SRST returned" seen, no "[FAIL]",
//             "UNEXPECTED S-MODE TRAP" or "unhandled local interrupt",
//             0 monitor errors. Cycle stamps of the key lines are printed.
`timescale 1ns / 1ps

module tb_soc #(
    parameter int TCK_PS = 8000
);
    reg clk = 1'b0;
    reg rst_n = 1'b1;
    always #(TCK_PS / 2000.0) clk = ~clk;   // TCK_PS (default 8000 ps = 125 MHz)
    initial #1 rst_n = 1'b0;

    wire [12:0] zs_addr; wire [1:0] zs_ba; wire zs_cas_n, zs_cke, zs_cs_n, zs_ras_n, zs_we_n;
    wire [31:0] zs_dq; wire [3:0] zs_dqm;
    wire sys_clk, sout, sout_oe, rts_n, dtr_n, out1_n, out2_n;
    wire [3:0] pio_out;

    atum_soc dut (
        .clk_clk             (clk),
        .sys_clk_clk         (sys_clk),
        .pio_in_export       (3'b100),      // SW[1:0] = 0 (UART boot), KEY1 released (high)
        .pio_out_export      (pio_out),
        .reset_reset_n       (rst_n),
        .sdram_addr          (zs_addr),
        .sdram_ba            (zs_ba),
        .sdram_cas_n         (zs_cas_n),
        .sdram_cke           (zs_cke),
        .sdram_cs_n          (zs_cs_n),
        .sdram_dq            (zs_dq),
        .sdram_dqm           (zs_dqm),
        .sdram_ras_n         (zs_ras_n),
        .sdram_we_n          (zs_we_n),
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

    sdram_model #(.TCK_PS(TCK_PS)) u_mem (
        .clk(clk), .pwr_ok(rst_n), .cke(zs_cke), .cs_n(zs_cs_n), .ras_n(zs_ras_n),
        .cas_n(zs_cas_n), .we_n(zs_we_n), .ba(zs_ba), .a(zs_addr), .dqm(zs_dqm),
        .dq(zs_dq), .ctl_oe(dut.sdram.sdram.dq_oe)
    );

    // ------------------------------------------------------------------
    // console
    // ------------------------------------------------------------------
    bit     dlab = 0;
    string  line = "";
    string  memtest_line = "";
    bit     done = 0;
    longint cyc = 0;
    longint maxcyc = 60_000_000;
    bit     osbi = 0;
    int     n_fail = 0;              // osbi: lines with a failure marker
    longint c_first = -1, c_banner = -1, c_payload = -1, c_srst = -1;
    string  payload_line = "";

    always @(posedge clk) begin
        cyc++;
        if (dut.mm_interconnect_1_uart_avalon_slave_write) begin
            automatic int r = dut.mm_interconnect_1_uart_avalon_slave_address[8:2];
            automatic bit [7:0] d = dut.mm_interconnect_1_uart_avalon_slave_writedata[7:0];
            if (r == 3) dlab = d[7];
            else if (r == 0 && !dlab) begin
                if (d == 8'h0a) begin
                    $display("UART @%0d: %s", cyc, line);
                    if (osbi) begin
                        if (c_banner < 0 && contains(line, "OpenSBI v1.4")) c_banner = cyc;
                        if (c_payload < 0 && contains(line, "PAYLOAD RESULT: ")) begin
                            c_payload = cyc; payload_line = line;
                        end
                        if (contains(line, "[FAIL]") || contains(line, "UNEXPECTED S-MODE TRAP") ||
                            contains(line, "unhandled local interrupt")) n_fail++;
                        if (contains(line, "SRST returned")) begin c_srst = cyc; done = 1; end
                    end else if (line.len() >= 8 && line.substr(0, 7) == "DDR test") begin
                        memtest_line = line;
                        done = 1;
                    end
                    line = "";
                end else if (d != 8'h0d) begin
                    if (c_first < 0) c_first = cyc;
                    line = {line, string'(d)};
                end
            end
        end
        if (cyc >= maxcyc) done = 1;
    end

    function automatic bit contains(string s, string p);
        if (p.len() > s.len()) return 0;
        for (int i = 0; i + p.len() <= s.len(); i++)
            if (s.substr(i, i + p.len() - 1) == p) return 1;
        return 0;
    endfunction

    // SDRAM model key {bank, row, col} of a 32-bit word index (offset / 4)
    function automatic bit [23:0] map_key(int unsigned w);
        return {w[10:9], w[23:11], w[8:0]};          // sdr_ctrl {row, bank, col}
    endfunction

    task automatic ddr_load(input string fn);
        int fd, c, n;
        int unsigned w;
        bit [31:0] word;
        fd = $fopen(fn, "rb");
        if (fd == 0) $fatal(1, "+ddr_load: cannot open %s", fn);
        n = 0; w = 0; word = 0;
        while (1) begin
            c = $fgetc(fd);
            if (c < 0) break;
            word[(n % 4) * 8 +: 8] = c[7:0];
            n++;
            if (n % 4 == 0) begin u_mem.mem[map_key(w)] = word; w++; word = 0; end
        end
        if (n % 4 != 0) begin u_mem.mem[map_key(w)] = word; w++; end
        $fclose(fd);
        $display("E24 ddr_load: %s, %0d bytes, %0d words at SDRAM offset 0", fn, n, w);
    endtask

    initial begin
        string rom;
        string ddr;
        if (!$value$plusargs("rom=%s", rom)) $fatal(1, "+rom=<bootrom.mem> required");
        if ($value$plusargs("maxcyc=%d", maxcyc)) ;
        osbi = $test$plusargs("osbi");
        if ($value$plusargs("ddr_load=%s", ddr)) ddr_load(ddr);
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        wait (done);
        repeat (10) @(posedge clk);
        if (line.len() != 0) $display("UART (no newline yet): %s", line);
        if (osbi) begin
            $display("E24O cycles %0d (%0.3f ms): first char @%0d, banner @%0d, PAYLOAD RESULT @%0d, SRST returned @%0d",
                     cyc, cyc * TCK_PS * 1.0e-9, c_first, c_banner, c_payload, c_srst);
            u_mem.report();
            void'(u_mem.coverage_ok());
            if (c_banner >= 0 && c_srst >= 0 && payload_line == "PAYLOAD RESULT: PASS" &&
                n_fail == 0 && u_mem.errors == 0) begin
                $display("E24O RESULT: PASS");
                $finish;
            end else begin
                $display("E24O RESULT: FAIL (payload \"%s\", %0d failure lines, %0d monitor errors)",
                         payload_line, n_fail, u_mem.errors);
                $fatal(1, "E24O FAIL");
            end
        end else begin
            $display("E24S cycles %0d (%0.3f ms), memtest: \"%s\"", cyc, cyc * TCK_PS * 1.0e-9, memtest_line);
            u_mem.report();
            void'(u_mem.coverage_ok());
            if (contains(memtest_line, " PASS (") && u_mem.errors == 0) begin
                $display("E24S RESULT: PASS");
                $finish;
            end else begin
                $display("E24S RESULT: FAIL");
                $fatal(1, "E24S FAIL");
            end
        end
    end
endmodule
