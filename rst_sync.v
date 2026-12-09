`timescale 1ns/1ps
//------------------------------------------------------------------------------
// rst_sync.v
// Reset synchronizer: asynchronous assert, synchronous de-assert.
//   - Reset takes effect immediately, even with no clock running.
//   - Reset is released on a clock edge, so every flop in the domain leaves
//     reset on the same cycle (avoids recovery/removal timing violations).
// One instance per clock domain.
//------------------------------------------------------------------------------
module rst_sync (
    input  wire clk,
    input  wire arst_n,    // asynchronous, active-low reset input
    output wire rst_n      // synchronized, active-low reset for this domain
);

    (* ASYNC_REG = "TRUE" *) reg r1;
    (* ASYNC_REG = "TRUE" *) reg r2;

    always @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            r1 <= 1'b0;
            r2 <= 1'b0;
        end else begin
            r1 <= 1'b1;
            r2 <= r1;
        end
    end

    assign rst_n = r2;

endmodule
