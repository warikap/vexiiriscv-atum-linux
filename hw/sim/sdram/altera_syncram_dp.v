// Behavioural stand-in for altera_syncram in the configuration used by the
// Platform Designer altera_avalon_sc_fifo with USE_MEMORY_BLOCKS = 1 (the
// slave agent rdata FIFO of the SDRAM s1 in the E2.4 system):
// DUAL_PORT, write on port A, read on port B, address_b registered on
// clock0, q_b unregistered (read latency 1), read-during-write on mixed
// ports returns the old data. Only for the Verilator testbench
// (the Altera simulation library is not available to Verilator).
`timescale 1 ps / 1 ps
/* verilator lint_off UNUSEDPARAM */
/* verilator lint_off UNUSEDSIGNAL */
module altera_syncram #(
    parameter address_aclr_b                     = "NONE",
    parameter address_reg_b                      = "CLOCK0",
    parameter clock_enable_input_a               = "BYPASS",
    parameter clock_enable_input_b               = "BYPASS",
    parameter clock_enable_output_b              = "BYPASS",
    parameter enable_ecc                         = "FALSE",
    parameter lpm_type                           = "altera_syncram",
    parameter numwords_a                         = 8,
    parameter numwords_b                         = 8,
    parameter operation_mode                     = "DUAL_PORT",
    parameter outdata_aclr_b                     = "NONE",
    parameter outdata_sclr_b                     = "NONE",
    parameter outdata_reg_b                      = "UNREGISTERED",
    parameter power_up_uninitialized             = "TRUE",
    parameter ram_block_type                     = "AUTO",
    parameter read_during_write_mode_mixed_ports = "DONT_CARE",
    parameter widthad_a                          = 3,
    parameter widthad_b                          = 3,
    parameter width_a                            = 32,
    parameter width_b                            = 32,
    parameter width_byteena_a                    = 1
) (
    input  wire [widthad_a-1:0] address_a,
    input  wire [widthad_b-1:0] address_b,
    input  wire                 clock0,
    input  wire [width_a-1:0]   data_a,
    input  wire                 wren_a,
    output wire [width_b-1:0]   q_b,
    input  wire aclr0, input wire aclr1, input wire address2_a, input wire address2_b,
    input  wire addressstall_a, input wire addressstall_b,
    input  wire [width_byteena_a-1:0] byteena_a, input wire byteena_b,
    input  wire clock1, input wire clocken0, input wire clocken1, input wire clocken2,
    input  wire clocken3, input wire [width_b-1:0] data_b, output wire [width_a-1:0] q_a,
    output wire [1:0] eccstatus, input wire eccencbypass, input wire [7:0] eccencparity,
    input  wire sclr, input wire rden_a, input wire rden_b, input wire wren_b
);
    reg [width_a-1:0] mem [0:numwords_a-1];
    reg [width_b-1:0] q_r;
    always @(posedge clock0) begin
        q_r <= mem[address_b];
        if (wren_a) mem[address_a] <= data_a;
    end
    assign q_b = q_r;
    assign q_a = '0;
    assign eccstatus = 2'b00;
endmodule
