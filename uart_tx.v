`timescale 1ns/1ps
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
