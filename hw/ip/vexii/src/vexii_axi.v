//-----------------------------------------------------------------
// vexii_axi - Platform Designer component top for the VexiiRiscv SoC
// netlist
//
// The core (rtl/VexiiAtum.v) is generated with fixed options by
// vexiiriscv.soc.litex.SocGen (see gen.args): RV32IMA + S/U + Sv32,
// I$/D$ 8 KiB 2-way, BTB + gshare + RAS, CLINT @ 0xF001_0000 and
// PLIC @ 0xF0C0_0000 inside.
// The wrapper has no parameters: nothing here is configurable.
// Bus interfaces are described by the component (vexii_axi_hw.tcl),
// not by attributes in this file.
//
// - aclk / aresetn: single clock domain. aresetn is synchronised to
//   aclk (asynchronous assertion, synchronous release, 2 FF) and
//   inverted to the active-high litex_reset of the netlist, so the
//   wrapper is safe even without a reset synchroniser in front of it.
// - m_axi_mem (AXI4, 32-bit, ID 4): mBus, cacheable SDRAM region
//   0x8000_0000..0x83FF_FFFF, 64-byte cache lines = 16-beat INCR
//   bursts. The netlist ID is 8 bits wide but only [1:0] is used,
//   so it is cut to 4 bits; response IDs are zero-extended back.
//   Signals the netlist does not generate (LOCK, CACHE, PROT, QOS,
//   REGION) are constants. mBus_awallStrb (sideband hint) is not
//   exported.
// - m_axi_periph (AXI4-Lite, 32-bit): pBus, boot ROM and peripherals
//   (0x0000_0000 and 0x9000_0000..0x9FFF_FFFF).
// - irq[31:1]: active-high level interrupts, irq[n] is PLIC source n
//   (PLIC source 0 does not exist, port bit 0 is tied to 0). All
//   sources use the upstream level gateways (PlicGatewayActiveHigh),
//   which ignore the source between claim and complete, so a pulse
//   arriving then is lost: only level interrupts may be connected
//   (e.g. altera_16550_uart).
// - The debug[7:0] output of the netlist is left unconnected.
//-----------------------------------------------------------------
`timescale 1ns / 1ps
`default_nettype none

module vexii_axi
(
    // Clock / reset / interrupts
     input  wire        aclk
    ,input  wire        aresetn
    ,input  wire [31:1] irq

    // Memory master (AXI4) -> SDRAM controller
    ,output wire [ 3:0] m_axi_mem_awid
    ,output wire [31:0] m_axi_mem_awaddr
    ,output wire [ 7:0] m_axi_mem_awlen
    ,output wire [ 2:0] m_axi_mem_awsize
    ,output wire [ 1:0] m_axi_mem_awburst
    ,output wire        m_axi_mem_awlock
    ,output wire [ 3:0] m_axi_mem_awcache
    ,output wire [ 2:0] m_axi_mem_awprot
    ,output wire [ 3:0] m_axi_mem_awqos
    ,output wire [ 3:0] m_axi_mem_awregion
    ,output wire        m_axi_mem_awvalid
    ,input  wire        m_axi_mem_awready
    ,output wire [31:0] m_axi_mem_wdata
    ,output wire [ 3:0] m_axi_mem_wstrb
    ,output wire        m_axi_mem_wlast
    ,output wire        m_axi_mem_wvalid
    ,input  wire        m_axi_mem_wready
    ,input  wire [ 3:0] m_axi_mem_bid
    ,input  wire [ 1:0] m_axi_mem_bresp
    ,input  wire        m_axi_mem_bvalid
    ,output wire        m_axi_mem_bready
    ,output wire [ 3:0] m_axi_mem_arid
    ,output wire [31:0] m_axi_mem_araddr
    ,output wire [ 7:0] m_axi_mem_arlen
    ,output wire [ 2:0] m_axi_mem_arsize
    ,output wire [ 1:0] m_axi_mem_arburst
    ,output wire        m_axi_mem_arlock
    ,output wire [ 3:0] m_axi_mem_arcache
    ,output wire [ 2:0] m_axi_mem_arprot
    ,output wire [ 3:0] m_axi_mem_arqos
    ,output wire [ 3:0] m_axi_mem_arregion
    ,output wire        m_axi_mem_arvalid
    ,input  wire        m_axi_mem_arready
    ,input  wire [ 3:0] m_axi_mem_rid
    ,input  wire [31:0] m_axi_mem_rdata
    ,input  wire [ 1:0] m_axi_mem_rresp
    ,input  wire        m_axi_mem_rlast
    ,input  wire        m_axi_mem_rvalid
    ,output wire        m_axi_mem_rready

    // Peripheral master (AXI4-Lite) -> boot ROM, UART, PIO
    ,output wire [31:0] m_axi_periph_awaddr
    ,output wire [ 2:0] m_axi_periph_awprot
    ,output wire        m_axi_periph_awvalid
    ,input  wire        m_axi_periph_awready
    ,output wire [31:0] m_axi_periph_wdata
    ,output wire [ 3:0] m_axi_periph_wstrb
    ,output wire        m_axi_periph_wvalid
    ,input  wire        m_axi_periph_wready
    ,input  wire [ 1:0] m_axi_periph_bresp
    ,input  wire        m_axi_periph_bvalid
    ,output wire        m_axi_periph_bready
    ,output wire [31:0] m_axi_periph_araddr
    ,output wire [ 2:0] m_axi_periph_arprot
    ,output wire        m_axi_periph_arvalid
    ,input  wire        m_axi_periph_arready
    ,input  wire [31:0] m_axi_periph_rdata
    ,input  wire [ 1:0] m_axi_periph_rresp
    ,input  wire        m_axi_periph_rvalid
    ,output wire        m_axi_periph_rready
);

//-----------------------------------------------------------------
// Reset synchroniser: async assert, sync release (2 FF)
// (Quartus counterpart of the Xilinx ASYNC_REG attribute)
//-----------------------------------------------------------------
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
reg [1:0] rst_sync_q;

always @(posedge aclk or negedge aresetn)
    if (!aresetn)
        rst_sync_q <= 2'b11;
    else
        rst_sync_q <= {rst_sync_q[0], 1'b0};

wire litex_reset = rst_sync_q[1];

//-----------------------------------------------------------------
// Constant AXI4 attributes not generated by the netlist
//-----------------------------------------------------------------
localparam [3:0] AXI_CACHE  = 4'b0011; // normal non-cacheable bufferable
localparam [2:0] AXI_PROT   = 3'b000;  // unprivileged, secure, data
localparam [3:0] AXI_QOS    = 4'b0000;
localparam [3:0] AXI_REGION = 4'b0000;

assign m_axi_mem_awlock   = 1'b0;
assign m_axi_mem_awcache  = AXI_CACHE;
assign m_axi_mem_awprot   = AXI_PROT;
assign m_axi_mem_awqos    = AXI_QOS;
assign m_axi_mem_awregion = AXI_REGION;
assign m_axi_mem_arlock   = 1'b0;
assign m_axi_mem_arcache  = AXI_CACHE;
assign m_axi_mem_arprot   = AXI_PROT;
assign m_axi_mem_arqos    = AXI_QOS;
assign m_axi_mem_arregion = AXI_REGION;

//-----------------------------------------------------------------
// mBus ID: 8 bits in the netlist, only [1:0] used -> 4 bits on AXI
//-----------------------------------------------------------------
wire [7:0] mbus_awid;
wire [7:0] mbus_arid;

assign m_axi_mem_awid = mbus_awid[3:0];
assign m_axi_mem_arid = mbus_arid[3:0];

// Outputs of the netlist that are intentionally not exported
wire       mbus_awallstrb;
wire [7:0] core_debug;

/* verilator lint_off UNUSEDSIGNAL */
wire unused_ok = &{1'b0, mbus_awid[7:4], mbus_arid[7:4], mbus_awallstrb, core_debug};
/* verilator lint_on UNUSEDSIGNAL */

//-----------------------------------------------------------------
// Core
//-----------------------------------------------------------------
VexiiAtum u_core
(
     .litex_clk                          (aclk)
    ,.litex_reset                        (litex_reset)
    ,.peripheral_externalInterrupts_port ({irq, 1'b0})

    ,.mBus_awvalid   (m_axi_mem_awvalid)
    ,.mBus_awready   (m_axi_mem_awready)
    ,.mBus_awaddr    (m_axi_mem_awaddr)
    ,.mBus_awid      (mbus_awid)
    ,.mBus_awlen     (m_axi_mem_awlen)
    ,.mBus_awsize    (m_axi_mem_awsize)
    ,.mBus_awburst   (m_axi_mem_awburst)
    ,.mBus_awallStrb (mbus_awallstrb)
    ,.mBus_wvalid    (m_axi_mem_wvalid)
    ,.mBus_wready    (m_axi_mem_wready)
    ,.mBus_wdata     (m_axi_mem_wdata)
    ,.mBus_wstrb     (m_axi_mem_wstrb)
    ,.mBus_wlast     (m_axi_mem_wlast)
    ,.mBus_bvalid    (m_axi_mem_bvalid)
    ,.mBus_bready    (m_axi_mem_bready)
    ,.mBus_bid       ({4'b0000, m_axi_mem_bid})
    ,.mBus_bresp     (m_axi_mem_bresp)
    ,.mBus_arvalid   (m_axi_mem_arvalid)
    ,.mBus_arready   (m_axi_mem_arready)
    ,.mBus_araddr    (m_axi_mem_araddr)
    ,.mBus_arid      (mbus_arid)
    ,.mBus_arlen     (m_axi_mem_arlen)
    ,.mBus_arsize    (m_axi_mem_arsize)
    ,.mBus_arburst   (m_axi_mem_arburst)
    ,.mBus_rvalid    (m_axi_mem_rvalid)
    ,.mBus_rready    (m_axi_mem_rready)
    ,.mBus_rdata     (m_axi_mem_rdata)
    ,.mBus_rid       ({4'b0000, m_axi_mem_rid})
    ,.mBus_rresp     (m_axi_mem_rresp)
    ,.mBus_rlast     (m_axi_mem_rlast)

    ,.pBus_awvalid   (m_axi_periph_awvalid)
    ,.pBus_awready   (m_axi_periph_awready)
    ,.pBus_awaddr    (m_axi_periph_awaddr)
    ,.pBus_awprot    (m_axi_periph_awprot)
    ,.pBus_wvalid    (m_axi_periph_wvalid)
    ,.pBus_wready    (m_axi_periph_wready)
    ,.pBus_wdata     (m_axi_periph_wdata)
    ,.pBus_wstrb     (m_axi_periph_wstrb)
    ,.pBus_bvalid    (m_axi_periph_bvalid)
    ,.pBus_bready    (m_axi_periph_bready)
    ,.pBus_bresp     (m_axi_periph_bresp)
    ,.pBus_arvalid   (m_axi_periph_arvalid)
    ,.pBus_arready   (m_axi_periph_arready)
    ,.pBus_araddr    (m_axi_periph_araddr)
    ,.pBus_arprot    (m_axi_periph_arprot)
    ,.pBus_rvalid    (m_axi_periph_rvalid)
    ,.pBus_rready    (m_axi_periph_rready)
    ,.pBus_rdata     (m_axi_periph_rdata)
    ,.pBus_rresp     (m_axi_periph_rresp)

    ,.debug          (core_debug)
);

endmodule

`default_nettype wire
