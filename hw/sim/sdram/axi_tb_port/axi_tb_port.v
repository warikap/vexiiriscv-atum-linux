// axi_tb_port - testbench AXI4 master port for Platform Designer.
// The AXI4 master interface m_axi (same properties as vexii_axi m_axi_mem:
// ID 4 / addr 32 / data 32, issuing capability 4, bursts up to 16 beats)
// is wired straight to the exported conduit 'tb', so that a simulation
// testbench drives the generated interconnect in place of the CPU.
`timescale 1ns / 1ps
module axi_tb_port (
    input  wire        aclk,
    input  wire        aresetn,
    // AXI4 master (to the interconnect)
    output wire [3:0]  m_axi_awid,
    output wire [31:0] m_axi_awaddr,
    output wire [7:0]  m_axi_awlen,
    output wire [2:0]  m_axi_awsize,
    output wire [1:0]  m_axi_awburst,
    output wire        m_axi_awlock,
    output wire [3:0]  m_axi_awcache,
    output wire [2:0]  m_axi_awprot,
    output wire [3:0]  m_axi_awqos,
    output wire [3:0]  m_axi_awregion,
    output wire        m_axi_awvalid,
    input  wire        m_axi_awready,
    output wire [31:0] m_axi_wdata,
    output wire [3:0]  m_axi_wstrb,
    output wire        m_axi_wlast,
    output wire        m_axi_wvalid,
    input  wire        m_axi_wready,
    input  wire [3:0]  m_axi_bid,
    input  wire [1:0]  m_axi_bresp,
    input  wire        m_axi_bvalid,
    output wire        m_axi_bready,
    output wire [3:0]  m_axi_arid,
    output wire [31:0] m_axi_araddr,
    output wire [7:0]  m_axi_arlen,
    output wire [2:0]  m_axi_arsize,
    output wire [1:0]  m_axi_arburst,
    output wire        m_axi_arlock,
    output wire [3:0]  m_axi_arcache,
    output wire [2:0]  m_axi_arprot,
    output wire [3:0]  m_axi_arqos,
    output wire [3:0]  m_axi_arregion,
    output wire        m_axi_arvalid,
    input  wire        m_axi_arready,
    input  wire [3:0]  m_axi_rid,
    input  wire [31:0] m_axi_rdata,
    input  wire [1:0]  m_axi_rresp,
    input  wire        m_axi_rlast,
    input  wire        m_axi_rvalid,
    output wire        m_axi_rready,
    // testbench side (conduit)
    input  wire [3:0]  tb_awid,
    input  wire [31:0] tb_awaddr,
    input  wire [7:0]  tb_awlen,
    input  wire [2:0]  tb_awsize,
    input  wire [1:0]  tb_awburst,
    input  wire        tb_awvalid,
    output wire        tb_awready,
    input  wire [31:0] tb_wdata,
    input  wire [3:0]  tb_wstrb,
    input  wire        tb_wlast,
    input  wire        tb_wvalid,
    output wire        tb_wready,
    output wire [3:0]  tb_bid,
    output wire [1:0]  tb_bresp,
    output wire        tb_bvalid,
    input  wire        tb_bready,
    input  wire [3:0]  tb_arid,
    input  wire [31:0] tb_araddr,
    input  wire [7:0]  tb_arlen,
    input  wire [2:0]  tb_arsize,
    input  wire [1:0]  tb_arburst,
    input  wire        tb_arvalid,
    output wire        tb_arready,
    output wire [3:0]  tb_rid,
    output wire [31:0] tb_rdata,
    output wire [1:0]  tb_rresp,
    output wire        tb_rlast,
    output wire        tb_rvalid,
    input  wire        tb_rready
);
    assign m_axi_awid     = tb_awid;
    assign m_axi_awaddr   = tb_awaddr;
    assign m_axi_awlen    = tb_awlen;
    assign m_axi_awsize   = tb_awsize;
    assign m_axi_awburst  = tb_awburst;
    assign m_axi_awlock   = 1'b0;
    assign m_axi_awcache  = 4'b0011;
    assign m_axi_awprot   = 3'b000;
    assign m_axi_awqos    = 4'b0000;
    assign m_axi_awregion = 4'b0000;
    assign m_axi_awvalid  = tb_awvalid;
    assign tb_awready     = m_axi_awready;
    assign m_axi_wdata    = tb_wdata;
    assign m_axi_wstrb    = tb_wstrb;
    assign m_axi_wlast    = tb_wlast;
    assign m_axi_wvalid   = tb_wvalid;
    assign tb_wready      = m_axi_wready;
    assign tb_bid         = m_axi_bid;
    assign tb_bresp       = m_axi_bresp;
    assign tb_bvalid      = m_axi_bvalid;
    assign m_axi_bready   = tb_bready;
    assign m_axi_arid     = tb_arid;
    assign m_axi_araddr   = tb_araddr;
    assign m_axi_arlen    = tb_arlen;
    assign m_axi_arsize   = tb_arsize;
    assign m_axi_arburst  = tb_arburst;
    assign m_axi_arlock   = 1'b0;
    assign m_axi_arcache  = 4'b0011;
    assign m_axi_arprot   = 3'b000;
    assign m_axi_arqos    = 4'b0000;
    assign m_axi_arregion = 4'b0000;
    assign m_axi_arvalid  = tb_arvalid;
    assign tb_arready     = m_axi_arready;
    assign tb_rid         = m_axi_rid;
    assign tb_rdata       = m_axi_rdata;
    assign tb_rresp       = m_axi_rresp;
    assign tb_rlast       = m_axi_rlast;
    assign tb_rvalid      = m_axi_rvalid;
    assign m_axi_rready   = tb_rready;
endmodule
