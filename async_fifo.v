`timescale 1ns/1ps
//------------------------------------------------------------------------------
// async_fifo.v
// Asynchronous FIFO with gray-code pointers (Cummings-style).
//
//   write side (wclk)                          read side (rclk)
//   wbin -> wptr (gray) ----2FF sync---->  rq2_wptr : compare for EMPTY
//   wq2_rptr <----2FF sync---- rptr (gray) <- rbin
//   compare for FULL
//
// Why gray code: only one bit changes per increment, so if the synchronizer
// samples a pointer mid-change, it sees either the old or the new value,
// never a corrupted mix of both.
//
// Pointers are ADDR_W+1 bits. The extra MSB tells "full" apart from "empty"
// when the address bits are equal.
//
// Full and empty are pessimistic: the far-side pointer is 2 cycles old, so
// the FIFO may report full/empty slightly late in clearing, but never lets
// a write overflow or a read underflow.
//
// rdata is first-word fall-through: valid whenever rempty is low.
//------------------------------------------------------------------------------
module async_fifo #(
    parameter DATA_W = 8,
    parameter ADDR_W = 4                 // depth = 2**ADDR_W (16), ADDR_W >= 2
) (
    // write domain
    input  wire              wclk,
    input  wire              wrst_n,
    input  wire              winc,       // write request
    input  wire [DATA_W-1:0] wdata,
    output reg               wfull,

    // read domain
    input  wire              rclk,
    input  wire              rrst_n,
    input  wire              rinc,       // read request (pop)
    output wire [DATA_W-1:0] rdata,
    output reg               rempty
);

    localparam DEPTH = 1 << ADDR_W;

    reg [DATA_W-1:0] mem [0:DEPTH-1];

    //--------------------------------------------------------------------------
    // Write domain
    //--------------------------------------------------------------------------
    reg  [ADDR_W:0] wbin, wptr;
    wire [ADDR_W:0] wq2_rptr;                    // read pointer, synced into wclk
    wire [ADDR_W:0] wbin_next  = wbin + {{ADDR_W{1'b0}}, (winc & ~wfull)};
    wire [ADDR_W:0] wgray_next = (wbin_next >> 1) ^ wbin_next;

    // Full: write pointer has wrapped once more than the read pointer.
    // In gray code that means the top two bits differ and the rest match.
    wire wfull_next = (wgray_next == {~wq2_rptr[ADDR_W:ADDR_W-1], wq2_rptr[ADDR_W-2:0]});

    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            wbin  <= {(ADDR_W+1){1'b0}};
            wptr  <= {(ADDR_W+1){1'b0}};
            wfull <= 1'b0;
        end else begin
            wbin  <= wbin_next;
            wptr  <= wgray_next;
            wfull <= wfull_next;
        end
    end

    always @(posedge wclk) begin
        if (winc && !wfull)
            mem[wbin[ADDR_W-1:0]] <= wdata;
    end

    //--------------------------------------------------------------------------
    // Read domain
    //--------------------------------------------------------------------------
    reg  [ADDR_W:0] rbin, rptr;
    wire [ADDR_W:0] rq2_wptr;                    // write pointer, synced into rclk
    wire [ADDR_W:0] rbin_next  = rbin + {{ADDR_W{1'b0}}, (rinc & ~rempty)};
    wire [ADDR_W:0] rgray_next = (rbin_next >> 1) ^ rbin_next;

    // Empty: read pointer has caught up with the (synced) write pointer.
    wire rempty_next = (rgray_next == rq2_wptr);

    always @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n) begin
            rbin   <= {(ADDR_W+1){1'b0}};
            rptr   <= {(ADDR_W+1){1'b0}};
            rempty <= 1'b1;
        end else begin
            rbin   <= rbin_next;
            rptr   <= rgray_next;
            rempty <= rempty_next;
        end
    end

    assign rdata = mem[rbin[ADDR_W-1:0]];

    //--------------------------------------------------------------------------
    // Pointer synchronizers: the only signals that cross between domains
    //--------------------------------------------------------------------------
    sync_2ff #(.WIDTH(ADDR_W+1)) u_sync_r2w (
        .clk (wclk), .rst_n (wrst_n), .d (rptr), .q (wq2_rptr)
    );

    sync_2ff #(.WIDTH(ADDR_W+1)) u_sync_w2r (
        .clk (rclk), .rst_n (rrst_n), .d (wptr), .q (rq2_wptr)
    );

endmodule
