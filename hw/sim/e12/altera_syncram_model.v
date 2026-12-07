// Behavioural stand-in for altera_syncram, used only by the E1.2-V Verilator
// testbench (the Altera simulation library is not available to Verilator).
// Covers what intel_onchip_memory instantiates in the pd_sim system:
// SINGLE_PORT, port A, byte enables, unregistered output (read latency 1),
// clock enable. Contents start at zero; the 1024-word instance (the "ROM" on
// m_axi_periph) is loaded from the +rom=<hex> plusarg (one 32-bit word per
// line). The testbench reads 'mem' hierarchically.
`timescale 1 ps / 1 ps
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off WIDTHEXPAND */
/* verilator lint_off WIDTHTRUNC */
module altera_syncram #(
    parameter intended_device_family        = "unused",
    parameter lpm_type                      = "altera_syncram",
    parameter operation_mode                = "SINGLE_PORT",
    parameter ram_block_type                = "AUTO",
    parameter byte_size                     = 8,
    parameter numwords_a                    = 1024,
    parameter width_a                       = 32,
    parameter widthad_a                     = 10,
    parameter width_byteena_a               = 4,
    parameter outdata_reg_a                 = "UNREGISTERED",
    parameter outdata_aclr_a                = "NONE",
    parameter outdata_sclr_a                = "NONE",
    parameter clock_enable_input_a          = "NORMAL",
    parameter clock_enable_output_a         = "BYPASS",
    parameter read_during_write_mode_port_a = "DONT_CARE",
    // port B / DUAL_PORT parameters: accepted for elaboration of the PD
    // FIFOs (they use the DUAL_PORT branch only with USE_MEMORY_BLOCKS = 1,
    // which this system does not), port B itself is not modelled
    parameter address_aclr_b                     = "NONE",
    parameter address_reg_b                      = "CLOCK0",
    parameter clock_enable_input_b               = "BYPASS",
    parameter clock_enable_output_b              = "BYPASS",
    parameter enable_ecc                         = "FALSE",
    parameter numwords_b                         = 1,
    parameter outdata_aclr_b                     = "NONE",
    parameter outdata_sclr_b                     = "NONE",
    parameter outdata_reg_b                      = "UNREGISTERED",
    parameter power_up_uninitialized             = "FALSE",
    parameter read_during_write_mode_mixed_ports = "DONT_CARE",
    parameter widthad_b                          = 1,
    parameter width_b                            = 1
) (
    input  wire [widthad_a-1:0]       address_a,
    input  wire [width_byteena_a-1:0] byteena_a,
    input  wire                       clock0,
    input  wire                       clocken0,
    input  wire [width_a-1:0]         data_a,
    output reg  [width_a-1:0]         q_a,
    input  wire                       rden_a,
    input  wire                       wren_a,
    input  wire                       aclr0,
    input  wire                       aclr1,
    input  wire                       address2_a,
    input  wire                       address2_b,
    input  wire [widthad_b-1:0]       address_b,
    input  wire                       addressstall_a,
    input  wire                       addressstall_b,
    input  wire                       byteena_b,
    input  wire                       clock1,
    input  wire                       clocken1,
    input  wire                       clocken2,
    input  wire                       clocken3,
    input  wire [width_b-1:0]         data_b,
    input  wire                       eccencbypass,
    input  wire [7:0]                 eccencparity,
    output wire [1:0]                 eccstatus,
    output wire [width_b-1:0]         q_b,
    input  wire                       rden_b,
    input  wire                       sclr,
    input  wire                       wren_b
);
    reg [width_a-1:0] mem [0:numwords_a-1];
    integer i;
    reg [1023:0] rom_file;

    initial begin
        for (i = 0; i < numwords_a; i = i + 1)
            mem[i] = {width_a{1'b0}};
        q_a = {width_a{1'b0}};
        if (numwords_a == 1024 && $value$plusargs("rom=%s", rom_file))
            $readmemh(rom_file, mem);
    end

    always @(posedge clock0) begin
        if (clocken0) begin
            if (wren_a) begin
                for (i = 0; i < width_byteena_a; i = i + 1)
                    if (byteena_a[i])
                        mem[address_a][i*byte_size +: byte_size] <= data_a[i*byte_size +: byte_size];
            end
            q_a <= mem[address_a];
        end
    end

    assign eccstatus = 2'b00;
    assign q_b       = {width_b{1'b0}};
    initial if (operation_mode != "SINGLE_PORT") $fatal(1, "altera_syncram model: only SINGLE_PORT");
endmodule
/* verilator lint_on WIDTHTRUNC */
/* verilator lint_on WIDTHEXPAND */
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on UNUSEDPARAM */

// Behavioural stand-in for altsyncram as used by the altera_16550_uart FIFO
// memory (altr_uart_fifomem): DUAL_PORT, write on port A, read on port B
// with a registered address (address_reg_b = CLOCK0) and unregistered
// output, i.e. read latency 1.
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off UNUSEDSIGNAL */
module altsyncram #(
    parameter address_aclr_b                     = "NONE",
    parameter address_reg_b                      = "CLOCK0",
    parameter clock_enable_input_a               = "BYPASS",
    parameter clock_enable_input_b               = "BYPASS",
    parameter clock_enable_output_b              = "BYPASS",
    parameter intended_device_family             = "unused",
    parameter lpm_type                           = "altsyncram",
    parameter numwords_a                         = 16,
    parameter numwords_b                         = 16,
    parameter operation_mode                     = "DUAL_PORT",
    parameter outdata_aclr_b                     = "NONE",
    parameter outdata_reg_b                      = "UNREGISTERED",
    parameter power_up_uninitialized             = "FALSE",
    parameter ram_block_type                     = "AUTO",
    parameter read_during_write_mode_mixed_ports = "DONT_CARE",
    parameter widthad_a                          = 4,
    parameter widthad_b                          = 4,
    parameter width_a                            = 8,
    parameter width_b                            = 8,
    parameter width_byteena_a                    = 1
) (
    input  wire [widthad_a-1:0] address_a,
    input  wire [widthad_b-1:0] address_b,
    input  wire                 clock0,
    input  wire [width_a-1:0]   data_a,
    input  wire                 wren_a,
    output wire [width_b-1:0]   q_b,
    input  wire                 aclr0,
    input  wire                 aclr1,
    input  wire                 addressstall_a,
    input  wire                 addressstall_b,
    input  wire                 byteena_a,
    input  wire                 byteena_b,
    input  wire                 clock1,
    input  wire                 clocken0,
    input  wire                 clocken1,
    input  wire                 clocken2,
    input  wire                 clocken3,
    input  wire [width_b-1:0]   data_b,
    output wire [1:0]           eccstatus,
    output wire [width_a-1:0]   q_a,
    input  wire                 rden_a,
    input  wire                 rden_b,
    input  wire                 wren_b
);
    reg [width_a-1:0]   mem [0:numwords_a-1];
    reg [widthad_b-1:0] rd_addr_q = {widthad_b{1'b0}};
    integer i;
    initial begin
        for (i = 0; i < numwords_a; i = i + 1) mem[i] = {width_a{1'b0}};
        if (operation_mode != "DUAL_PORT" || width_a != width_b)
            $fatal(1, "altsyncram model: only DUAL_PORT with width_a = width_b");
    end
    always @(posedge clock0) begin
        if (wren_a) mem[address_a] <= data_a;
        rd_addr_q <= address_b;
    end
    assign q_b       = mem[rd_addr_q];
    assign q_a       = {width_a{1'b0}};
    assign eccstatus = 2'b00;
endmodule
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on UNUSEDPARAM */
