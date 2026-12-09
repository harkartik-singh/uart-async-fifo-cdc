`timescale 1ns/1ps
//------------------------------------------------------------------------------
// EDA Playground design pane: all RTL files from rtl/ in one file.
//------------------------------------------------------------------------------

// ===== sync_2ff.v =====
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

// ===== rst_sync.v =====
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

// ===== async_fifo.v =====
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

// ===== uart_rx.v =====
//------------------------------------------------------------------------------
// uart_rx.v
// UART receiver, 8 data bits, no parity, 1 stop bit (8N1), LSB first.
//
// The rx pin is asynchronous to clk, so it goes through a 2-FF synchronizer
// first (reset value 1, because an idle UART line is high).
// Each bit is sampled once, in the middle of the bit period.
//------------------------------------------------------------------------------
module uart_rx #(
    parameter CLKS_PER_BIT = 868          // clk_hz / baud, e.g. 100 MHz / 115200
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx,                 // asynchronous serial input
    output reg  [7:0] data,
    output reg        valid,              // 1-cycle pulse: data holds a new byte
    output reg        frame_err           // 1-cycle pulse: stop bit was 0
);

    localparam CNT_W = $clog2(CLKS_PER_BIT);

    localparam [1:0] S_IDLE  = 2'd0,
                     S_START = 2'd1,
                     S_DATA  = 2'd2,
                     S_STOP  = 2'd3;

    wire rx_s;
    sync_2ff #(.WIDTH(1), .RESET_VAL(1)) u_sync_rx (
        .clk (clk), .rst_n (rst_n), .d (rx), .q (rx_s)
    );

    reg [1:0]       state;
    reg [CNT_W-1:0] cnt;        // clocks within the current bit
    reg [2:0]       bit_idx;
    reg [7:0]       shift;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            cnt       <= 0;
            bit_idx   <= 0;
            shift     <= 8'h00;
            data      <= 8'h00;
            valid     <= 1'b0;
            frame_err <= 1'b0;
        end else begin
            valid     <= 1'b0;
            frame_err <= 1'b0;

            case (state)
                S_IDLE: begin
                    cnt <= 0;
                    if (rx_s == 1'b0)                 // falling edge: start bit
                        state <= S_START;
                end

                // Wait half a bit, then confirm the start bit is still low
                // (rejects short glitches on the line).
                S_START: begin
                    if (cnt == CLKS_PER_BIT/2 - 1) begin
                        cnt     <= 0;
                        bit_idx <= 0;
                        state   <= (rx_s == 1'b0) ? S_DATA : S_IDLE;
                    end else
                        cnt <= cnt + 1'b1;
                end

                // Now in the middle of each bit: wait one full bit, sample.
                S_DATA: begin
                    if (cnt == CLKS_PER_BIT - 1) begin
                        cnt   <= 0;
                        shift <= {rx_s, shift[7:1]};  // LSB arrives first
                        if (bit_idx == 3'd7)
                            state <= S_STOP;
                        else
                            bit_idx <= bit_idx + 1'b1;
                    end else
                        cnt <= cnt + 1'b1;
                end

                S_STOP: begin
                    if (cnt == CLKS_PER_BIT - 1) begin
                        cnt   <= 0;
                        state <= S_IDLE;
                        if (rx_s == 1'b1) begin
                            data  <= shift;
                            valid <= 1'b1;
                        end else
                            frame_err <= 1'b1;        // byte is dropped
                    end else
                        cnt <= cnt + 1'b1;
                end
            endcase
        end
    end

endmodule

// ===== uart_tx.v =====
//------------------------------------------------------------------------------
// uart_tx.v
// UART transmitter, 8N1, LSB first. Accepts a byte when start is high and
// busy is low. The tx output is registered so it never glitches.
//------------------------------------------------------------------------------
module uart_tx #(
    parameter CLKS_PER_BIT = 651          // clk_hz / baud, e.g. 75 MHz / 115200
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       start,              // load data and begin sending
    input  wire [7:0] data,
    output reg        tx,
    output wire       busy
);

    localparam CNT_W = $clog2(CLKS_PER_BIT);

    localparam [1:0] S_IDLE  = 2'd0,
                     S_START = 2'd1,
                     S_DATA  = 2'd2,
                     S_STOP  = 2'd3;

    reg [1:0]       state;
    reg [CNT_W-1:0] cnt;
    reg [2:0]       bit_idx;
    reg [7:0]       shift;

    assign busy = (state != S_IDLE);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state   <= S_IDLE;
            cnt     <= 0;
            bit_idx <= 0;
            shift   <= 8'h00;
            tx      <= 1'b1;                  // idle line is high
        end else begin
            case (state)
                S_IDLE: begin
                    tx  <= 1'b1;
                    cnt <= 0;
                    if (start) begin
                        shift <= data;
                        state <= S_START;
                        tx    <= 1'b0;        // start bit
                    end
                end

                S_START: begin
                    if (cnt == CLKS_PER_BIT - 1) begin
                        cnt     <= 0;
                        bit_idx <= 0;
                        tx      <= shift[0];
                        state   <= S_DATA;
                    end else
                        cnt <= cnt + 1'b1;
                end

                S_DATA: begin
                    if (cnt == CLKS_PER_BIT - 1) begin
                        cnt <= 0;
                        if (bit_idx == 3'd7) begin
                            tx    <= 1'b1;    // stop bit
                            state <= S_STOP;
                        end else begin
                            bit_idx <= bit_idx + 1'b1;
                            tx      <= shift[bit_idx + 1'b1];
                        end
                    end else
                        cnt <= cnt + 1'b1;
                end

                S_STOP: begin
                    if (cnt == CLKS_PER_BIT - 1) begin
                        cnt   <= 0;
                        state <= S_IDLE;
                    end else
                        cnt <= cnt + 1'b1;
                end
            endcase
        end
    end

endmodule

// ===== uart_bridge_top.v =====
//------------------------------------------------------------------------------
// uart_bridge_top.v
// UART bridge across two unrelated clock domains.
//
//   rx ─► uart_rx (clk_a) ─► async_fifo ─► uart_tx (clk_b) ─► tx
//
// Every byte received on rx is re-transmitted on tx, in order.
// Clock-domain crossings in this design:
//   1. rx pin -> clk_a              : 2-FF synchronizer inside uart_rx
//   2. FIFO pointers clk_a <-> clk_b: gray code + 2-FF synchronizers
//   3. arst_n -> clk_a and clk_b    : one reset synchronizer per domain
//
// Status outputs (sticky until reset, both in the clk_a domain):
//   overflow  : a byte arrived while the FIFO was full and was dropped
//   frame_err : a byte had a bad stop bit and was dropped
//------------------------------------------------------------------------------
module uart_bridge_top #(
    parameter CLK_A_HZ   = 100_000_000,
    parameter CLK_B_HZ   = 75_000_000,
    parameter BAUD       = 115_200,
    parameter FIFO_ADDR_W = 4                 // 16-entry FIFO
) (
    input  wire clk_a,
    input  wire clk_b,
    input  wire arst_n,                       // asynchronous, active-low
    input  wire rx,
    output wire tx,
    output reg  overflow,
    output reg  frame_err
);

    localparam CLKS_PER_BIT_A = CLK_A_HZ / BAUD;
    localparam CLKS_PER_BIT_B = CLK_B_HZ / BAUD;

    //--------------------------------------------------------------------------
    // Reset synchronizers
    //--------------------------------------------------------------------------
    wire rst_a_n, rst_b_n;
    rst_sync u_rst_a (.clk (clk_a), .arst_n (arst_n), .rst_n (rst_a_n));
    rst_sync u_rst_b (.clk (clk_b), .arst_n (arst_n), .rst_n (rst_b_n));

    //--------------------------------------------------------------------------
    // clk_a domain: receive
    //--------------------------------------------------------------------------
    wire [7:0] rx_data;
    wire       rx_valid, rx_ferr;
    wire       fifo_full;

    uart_rx #(.CLKS_PER_BIT (CLKS_PER_BIT_A)) u_rx (
        .clk       (clk_a),
        .rst_n     (rst_a_n),
        .rx        (rx),
        .data      (rx_data),
        .valid     (rx_valid),
        .frame_err (rx_ferr)
    );

    always @(posedge clk_a or negedge rst_a_n) begin
        if (!rst_a_n) begin
            overflow  <= 1'b0;
            frame_err <= 1'b0;
        end else begin
            if (rx_valid && fifo_full) overflow  <= 1'b1;
            if (rx_ferr)               frame_err <= 1'b1;
        end
    end

    //--------------------------------------------------------------------------
    // Clock-domain crossing
    //--------------------------------------------------------------------------
    wire [7:0] fifo_rdata;
    wire       fifo_empty;
    wire       fifo_rd;

    async_fifo #(.DATA_W (8), .ADDR_W (FIFO_ADDR_W)) u_fifo (
        .wclk   (clk_a),
        .wrst_n (rst_a_n),
        .winc   (rx_valid),
        .wdata  (rx_data),
        .wfull  (fifo_full),
        .rclk   (clk_b),
        .rrst_n (rst_b_n),
        .rinc   (fifo_rd),
        .rdata  (fifo_rdata),
        .rempty (fifo_empty)
    );

    //--------------------------------------------------------------------------
    // clk_b domain: transmit
    // Pop a byte whenever one is waiting and the transmitter is free.
    //--------------------------------------------------------------------------
    wire tx_busy;
    assign fifo_rd = !fifo_empty && !tx_busy;

    uart_tx #(.CLKS_PER_BIT (CLKS_PER_BIT_B)) u_tx (
        .clk   (clk_b),
        .rst_n (rst_b_n),
        .start (fifo_rd),
        .data  (fifo_rdata),
        .tx    (tx),
        .busy  (tx_busy)
    );

endmodule
