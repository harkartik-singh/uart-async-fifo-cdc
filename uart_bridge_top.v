`timescale 1ns/1ps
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
