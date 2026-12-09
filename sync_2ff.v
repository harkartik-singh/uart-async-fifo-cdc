`timescale 1ns/1ps
//------------------------------------------------------------------------------
// sync_2ff.v
// Two-flip-flop synchronizer for bringing a signal into a new clock domain.
// The first flop may go metastable; the second gives it a full clock period
// to settle before anything downstream uses it.
//
// Only use this for single bits, or for multi-bit values where at most one
// bit changes at a time (e.g. gray-code pointers). Binary counters must NOT
// be synchronized this way.
//------------------------------------------------------------------------------
module sync_2ff #(
    parameter WIDTH     = 1,
    parameter RESET_VAL = 0
) (
    input  wire             clk,
    input  wire             rst_n,
    input  wire [WIDTH-1:0] d,
    output wire [WIDTH-1:0] q
);

    // ASYNC_REG tells Vivado these are synchronizer flops: keep them close
    // together and report them in the CDC report. Quartus detects them
    // automatically.
    (* ASYNC_REG = "TRUE" *) reg [WIDTH-1:0] meta;
    (* ASYNC_REG = "TRUE" *) reg [WIDTH-1:0] sync;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            meta <= {WIDTH{RESET_VAL[0]}};
            sync <= {WIDTH{RESET_VAL[0]}};
        end else begin
            meta <= d;
            sync <= meta;
        end
    end

    assign q = sync;

endmodule
