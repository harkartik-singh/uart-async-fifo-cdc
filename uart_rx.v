`timescale 1ns/1ps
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
