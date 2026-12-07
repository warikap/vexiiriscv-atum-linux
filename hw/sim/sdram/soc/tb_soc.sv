// E2.4 SoC testbench: the board Platform Designer system (derived from
// hw/AtumVexii/src/qsys/system.tcl by gen_soc_tcl.py: IOPLL, Reset Release
// and the DRAM_CLK DDIO removed, everything else unchanged) with the boot
// ROM image hw/bootrom/bootrom.mem, the generated SDRAM controller and
// sdram_model.sv (IS42VM32160G-6 + timing monitor) on the SDRAM conduit.
// One clock, period TCK_PS (Makefile -G, from SYS_HZ of the system); DRAM_CLK phase / I/O delays are not modelled.
//
// The console is taken from the UART THR writes (DLAB = 0). The run ends
// after the boot memtest line ("DDR test ... PASS (...)" or "... FAIL:
// ...") or at +maxcyc.
// Result "E24S RESULT: PASS": memtest PASS and 0 monitor errors.
// Plusargs: +rom=<bootrom.mem> (required), +maxcyc=<n> (default 60M),
//           SDRAM model fault injection (+fault_rd_hi / +fault_wr_hi)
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
        .dq(zs_dq), .ctl_oe(dut.sdram.sdram.oe)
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

    always @(posedge clk) begin
        cyc++;
        if (dut.mm_interconnect_1_uart_avalon_slave_write) begin
            automatic int r = dut.mm_interconnect_1_uart_avalon_slave_address[8:2];
            automatic bit [7:0] d = dut.mm_interconnect_1_uart_avalon_slave_writedata[7:0];
            if (r == 3) dlab = d[7];
            else if (r == 0 && !dlab) begin
                if (d == 8'h0a) begin
                    $display("UART @%0d: %s", cyc, line);
                    if (line.len() >= 8 && line.substr(0, 7) == "DDR test") begin
                        memtest_line = line;
                        done = 1;
                    end
                    line = "";
                end else if (d != 8'h0d) begin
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

    initial begin
        string rom;
        if (!$value$plusargs("rom=%s", rom)) $fatal(1, "+rom=<bootrom.mem> required");
        if ($value$plusargs("maxcyc=%d", maxcyc)) ;
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        wait (done);
        repeat (10) @(posedge clk);
        if (line.len() != 0) $display("UART (no newline yet): %s", line);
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
endmodule
