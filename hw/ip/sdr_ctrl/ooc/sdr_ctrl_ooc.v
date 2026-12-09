// SPDX-License-Identifier: BSD-3-Clause
// Copyright (c) 2026 Marcin Zaremba
//-----------------------------------------------------------------
// sdr_ctrl_ooc - out-of-context top for sdr_ctrl_avalon (timing and
// resource check only, not a board design)
//
// The SDRAM ports carry the board pin names of
// hw/AtumVexii/src/constr/pins.tcl (real I/O pins, so that the I/O
// cell registers are placed), the Avalon ports and the reset are
// virtual pins (ooc_settings.tcl). The clock is the outclk0 of an IOPLL
// (Platform Designer system ooc_pll, ooc_pll.tcl) with the 50 MHz board
// reference on CLOCK0_50, as the system clock of the board design.
//-----------------------------------------------------------------
`default_nettype none

module sdr_ctrl_ooc #(
    parameter CLK_HZ   = 166666667,   // must match the ooc_pll output
    parameter RD_IOREG = 1
) (
    input  wire        CLOCK0_50,
    input  wire        reset,

    input  wire [23:0] avs_address,
    input  wire        avs_read,
    input  wire        avs_write,
    input  wire [31:0] avs_writedata,
    input  wire [3:0]  avs_byteenable,
    input  wire [4:0]  avs_burstcount,
    output wire        avs_waitrequest,
    output wire [31:0] avs_readdata,
    output wire        avs_readdatavalid,

    output wire [12:0] DRAM_ADDR,
    output wire [1:0]  DRAM_BA,
    output wire        DRAM_CAS_N,
    output wire        DRAM_CKE,
    output wire        DRAM_CS_N,
    inout  wire [31:0] DRAM_DQ,
    output wire [3:0]  DRAM_DQM,
    output wire        DRAM_RAS_N,
    output wire        DRAM_WE_N
);

    wire clk;
    wire pll_locked;

    ooc_pll u_pll (
        .refclk_clk        (CLOCK0_50),
        .pll_reset_reset   (1'b0),
        .pll_locked_export (pll_locked),
        .outclk_clk        (clk)
    );

    // reset: external (virtual pin) or IOPLL not locked, synchronised
    reg [1:0] rst_sync;
    always @(posedge clk)
        rst_sync <= {rst_sync[0], reset | ~pll_locked};

    sdr_ctrl_avalon #(
        .CLK_HZ   (CLK_HZ),
        .RD_IOREG (RD_IOREG)
    ) u_sdrc (
        .clk               (clk),
        .reset             (rst_sync[1]),
        .avs_address       (avs_address),
        .avs_read          (avs_read),
        .avs_write         (avs_write),
        .avs_writedata     (avs_writedata),
        .avs_byteenable    (avs_byteenable),
        .avs_burstcount    (avs_burstcount),
        .avs_waitrequest   (avs_waitrequest),
        .avs_readdata      (avs_readdata),
        .avs_readdatavalid (avs_readdatavalid),
        .sdram_addr        (DRAM_ADDR),
        .sdram_ba          (DRAM_BA),
        .sdram_cas_n       (DRAM_CAS_N),
        .sdram_cke         (DRAM_CKE),
        .sdram_cs_n        (DRAM_CS_N),
        .sdram_dq          (DRAM_DQ),
        .sdram_dqm         (DRAM_DQM),
        .sdram_ras_n       (DRAM_RAS_N),
        .sdram_we_n        (DRAM_WE_N)
    );

endmodule

`default_nettype wire
