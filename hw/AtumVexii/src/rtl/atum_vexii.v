//-----------------------------------------------------------------
// atum_vexii - top level of the VexiiRiscv SoC on the Terasic Atum A3
// Nano (Agilex 3, A3CZ135BB18AE7S)
//
// - Platform Designer system atum_soc (src/qsys/system.tcl): IOPLL,
//   VexiiRiscv (vexii_axi), boot ROM (on-chip RAM with init file),
//   16550 UART, PIO in/out, SDR SDRAM controller, Reset Release IP,
//   DDIO output for DRAM_CLK. Pin names follow src/constr/pins.tcl.
// - Single clock domain: sys_clk (IOPLL outclk0, SYS_HZ = 133.33 MHz by
//   default, 125 MHz fallback) runs the whole SoC and the logic here.
//   IOPLL outclk1 (same frequency, phase DRAM_PHASE_PS) clocks only the
//   DDIO output register that forwards the SDRAM clock to the DRAM_CLK
//   pin (see 'DRAM_CLK').
// - Reset (active low into the system reset bridge, asynchronous
//   assertion, release synchronised to sys_clk inside the system; the
//   vexii_axi wrapper synchronises it once more):
//     KEY[0] pressed, IOPLL not locked, device not yet in user mode
//     (ninit_done of the Reset Release IP) or soft reset running.
//   The IOPLL itself is held in reset only until user mode (ninit_done);
//   KEY[0] and the soft reset do not stop the clock, so the soft reset
//   logic below runs on sys_clk.
// - Soft reset (Linux 'reboot' through OpenSBI syscon-reboot): a rising
//   edge of PIO output bit 3 (pio_out @ 0x9401_0000, mask 0x8) starts a
//   pulse of 2^16 sys_clk cycles (492 us at 133.33 MHz) that resets the
//   whole SoC (CPU, interconnect, SDRAM controller incl. its power-up
//   sequence, peripherals). The PIO register itself is cleared by that
//   reset; only a rising edge outside a running pulse starts one, so the
//   clearing does not retrigger. The registers here have no reset
//   (power-up value 0), so there is no pulse after configuration.
// - LEDs (active low on the board): LED[0] on steadily while the IOPLL
//   is not locked, blinking (heartbeat, ~1 Hz) when the system
//   clock runs; LED[3:1] = PIO output bits [2:0] (1 = LED on).
// - Inputs: SW[1:0] and KEY[1] (asynchronous) pass 2-FF synchronisers
//   to PIO input bits {KEY[1], SW[1:0]} (KEY[1] reads 0 when pressed).
// - UART: uart_rxd (PIN_L1) passes a 2-FF synchroniser (power-up value 1,
//   the idle level) before the 16550 sin; uart_txd (PIN_T6) is the 16550
//   sout. Modem inputs are tied to their active level (CTS, DSR, DCD
//   asserted, RI inactive); hardware flow control is off in the IP.
// - DRAM_CLK: altera_gpio in DDIO output mode, clocked by IOPLL outclk1,
//   datainhi = 1 (driven after the rising edge), datainlo = 0: the pin
//   follows outclk1, delayed by the same I/O output path (DDIO + output
//   buffer) as the SDRAM address/command/data registers in the I/O
//   cells, so the clock and the signals leave the device with matched
//   delays and the timing analyser sees the forwarded clock on the pin
//   (create_generated_clock in src/constr/sdram.sdc). This is the
//   recommended way to forward a clock off chip on Agilex devices; a
//   PLL output routed through the core clock network to a general
//   purpose pin would add an uncompensated, corner dependent delay.
// - DRAM_DQ: tri-state inside the SDRAM controller (output enable
//   register), connected straight through.
//-----------------------------------------------------------------
`default_nettype none

module atum_vexii
(
    // 50 MHz oscillator (LMK3C0105)
     input  wire        CLOCK0_50

    // push buttons (active low), slide switches, LEDs (active low)
    ,input  wire [ 1:0] KEY
    ,input  wire [ 1:0] SW
    ,output wire [ 3:0] LED

    // console UART (FT2232H of the USB-Blaster III)
    ,input  wire        uart_rxd
    ,output wire        uart_txd

    // SDR SDRAM ISSI IS42VM32160G-6 (x32, 64 MiB, 1.8 V)
    ,output wire        DRAM_CLK
    ,output wire        DRAM_CKE
    ,output wire        DRAM_CS_N
    ,output wire        DRAM_RAS_N
    ,output wire        DRAM_CAS_N
    ,output wire        DRAM_WE_N
    ,output wire [ 1:0] DRAM_BA
    ,output wire [12:0] DRAM_ADDR
    ,output wire [ 3:0] DRAM_DQM
    ,inout  wire [31:0] DRAM_DQ
);

wire        sys_clk;        // IOPLL outclk0: the single system clock
wire        dram_clk;       // IOPLL outclk1: DRAM_CLK DDIO only
wire        pll_locked;
wire        ninit_done;     // 1 until the device has entered user mode
wire [ 3:0] pio_out;        // [2:0] LED[3:1], [3] soft reset request
wire        uart_sout;

//-----------------------------------------------------------------
// Synchronisers for the asynchronous inputs (no reset)
//-----------------------------------------------------------------
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED\"" *)
reg [1:0] uart_rx_sync = 2'b11;

(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED\"" *)
reg [2:0] pio_in_sync0 = 3'b000;
reg [2:0] pio_in_sync1 = 3'b000;

always @(posedge sys_clk) begin
    uart_rx_sync <= {uart_rx_sync[0], uart_rxd};
    pio_in_sync0 <= {KEY[1], SW[1:0]};
    pio_in_sync1 <= pio_in_sync0;
end

//-----------------------------------------------------------------
// Soft reset pulse stretcher (sys_clk, power-up value 0, no reset)
//-----------------------------------------------------------------
reg        srst_prev   = 1'b0;
reg        srst_active = 1'b0;
reg [15:0] srst_cnt    = 16'd0;

always @(posedge sys_clk) begin
    srst_prev <= pio_out[3];

    if (srst_active) begin
        srst_cnt <= srst_cnt + 16'd1;
        if (&srst_cnt)
            srst_active <= 1'b0;
    end else if (pio_out[3] && !srst_prev) begin
        srst_active <= 1'b1;
    end
end

// system reset, active low (asynchronous assertion)
wire soc_rst_n = KEY[0] & pll_locked & ~ninit_done & ~srst_active;

//-----------------------------------------------------------------
// LEDs (active low)
//-----------------------------------------------------------------
reg [26:0] heartbeat = 27'd0;

always @(posedge sys_clk)
    heartbeat <= heartbeat + 27'd1;

assign LED[0]   = pll_locked ? heartbeat[26] : 1'b0;
assign LED[3:1] = ~pio_out[2:0];

assign uart_txd = uart_sout;

//-----------------------------------------------------------------
// Platform Designer system
//-----------------------------------------------------------------
atum_soc u_soc
(
     .refclk_clk              (CLOCK0_50)
    ,.pll_reset_reset         (ninit_done)
    ,.pll_locked_export       (pll_locked)
    ,.sys_clk_clk             (sys_clk)
    ,.dram_clk_clk            (dram_clk)
    ,.ninit_done_ninit_done   (ninit_done)
    ,.reset_reset_n           (soc_rst_n)

    ,.dram_clk_out_ck_export  (dram_clk)
    ,.dram_clk_out_din_export (2'b10)       // {datainhi, datainlo}
    ,.dram_clk_out_pad_export (DRAM_CLK)

    ,.pio_in_export           (pio_in_sync1)
    ,.pio_out_export          (pio_out)

    ,.uart_serial_sin         (uart_rx_sync[1])
    ,.uart_serial_sout        (uart_sout)
    ,.uart_serial_sout_oe     ()
    ,.uart_modem_cts_n        (1'b0)
    ,.uart_modem_rts_n        ()
    ,.uart_modem_dsr_n        (1'b0)
    ,.uart_modem_dcd_n        (1'b0)
    ,.uart_modem_ri_n         (1'b1)
    ,.uart_modem_dtr_n        ()
    ,.uart_modem_out1_n       ()
    ,.uart_modem_out2_n       ()

    ,.sdram_addr              (DRAM_ADDR)
    ,.sdram_ba                (DRAM_BA)
    ,.sdram_cas_n             (DRAM_CAS_N)
    ,.sdram_cke               (DRAM_CKE)
    ,.sdram_cs_n              (DRAM_CS_N)
    ,.sdram_dq                (DRAM_DQ)
    ,.sdram_dqm               (DRAM_DQM)
    ,.sdram_ras_n             (DRAM_RAS_N)
    ,.sdram_we_n              (DRAM_WE_N)
);

endmodule

`default_nettype wire
