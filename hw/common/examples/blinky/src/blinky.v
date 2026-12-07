// Blinky for the Terasic Atum A3 Nano (Agilex 3).
// A free running counter clocked by CLOCK0_50 (50 MHz) shows its top bits on
// LED[3:0] (active low, LED[0] blinks fastest at ~3 Hz). The counter is held in
// reset until the device has entered user mode (Reset Release IP) and
// while KEY[0] is pressed (active low).

`default_nettype none

module blinky (
    input  wire       CLOCK0_50,
    input  wire [0:0] KEY,
    output wire [3:0] LED
);

    // Reset Release IP (Platform Designer system blinky_sys, src/qsys/blinky_sys.tcl):
    // ninit_done is high until the whole device has entered user mode
    wire ninit_done;

    blinky_sys u_sys (
        .ninit_done_ninit_done (ninit_done)
    );

    // asynchronous assertion, synchronous release
    wire       arst_n = KEY[0] & ~ninit_done;
    reg  [2:0] rst_sync = 3'b000;

    always @(posedge CLOCK0_50 or negedge arst_n) begin
        if (!arst_n)
            rst_sync <= 3'b000;
        else
            rst_sync <= {rst_sync[1:0], 1'b1};
    end

    wire rst_n = rst_sync[2];

    reg [26:0] cnt = 27'd0;

    always @(posedge CLOCK0_50 or negedge rst_n) begin
        if (!rst_n)
            cnt <= 27'd0;
        else
            cnt <= cnt + 27'd1;
    end

    // LED[0] fastest, LED[3] slowest; a 1 bit lights the LED
    assign LED = ~cnt[26:23];

endmodule

`default_nettype wire
