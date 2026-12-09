`timescale 1ns/1ps
//------------------------------------------------------------------------------
// tb_uart_bridge.sv
// End-to-end test: bytes go in on rx (clk_a domain) and must come out on tx
// (clk_b domain), unchanged and in order.
//
// A UART "driver" task serializes bytes onto rx; a UART "monitor" decodes
// whatever appears on tx. A queue scoreboard compares the two streams.
// For simulation speed the baud rate is 1 Mbaud (100 and 75 clocks per bit).
//
// Tests: corner bytes, random bytes with random gaps, a back-to-back burst,
// and a deliberately bad stop bit (must set frame_err and be dropped).
//------------------------------------------------------------------------------
module tb_uart_bridge;

    localparam CLK_A_HZ = 100_000_000;
    localparam CLK_B_HZ = 75_000_000;
    localparam BAUD     = 1_000_000;
    localparam real BIT_NS = 1.0e9 / BAUD;

    logic clk_a = 0, clk_b = 0;
    always #5        clk_a = ~clk_a;    // 100 MHz
    always #6.6667   clk_b = ~clk_b;    // 75 MHz, unrelated to clk_a

    logic arst_n = 0;
    logic rx     = 1;                   // idle line is high
    logic tx, overflow, frame_err;

    uart_bridge_top #(
        .CLK_A_HZ (CLK_A_HZ),
        .CLK_B_HZ (CLK_B_HZ),
        .BAUD     (BAUD)
    ) dut (.*);

    //--------------------------------------------------------------------------
    // Scoreboard
    //--------------------------------------------------------------------------
    logic [7:0] expected [$];
    int sent, received, errors;

    //--------------------------------------------------------------------------
    // UART driver: send one 8N1 frame on rx
    //--------------------------------------------------------------------------
    task automatic send_byte(logic [7:0] b, bit good_stop = 1);
        if (good_stop) begin                      // only good frames are expected out
            expected.push_back(b);
            sent++;
        end
        rx = 0;                    #(BIT_NS);     // start bit
        for (int i = 0; i < 8; i++) begin
            rx = b[i];             #(BIT_NS);     // data, LSB first
        end
        rx = good_stop;            #(BIT_NS);     // stop bit
        rx = 1;
    endtask

    task automatic idle_bits(int n);
        rx = 1;
        #(n * BIT_NS);
    endtask

    //--------------------------------------------------------------------------
    // UART monitor: decode every frame that appears on tx
    //--------------------------------------------------------------------------
    initial begin
        logic [7:0] b;
        @(posedge arst_n);
        forever begin
            @(negedge tx);                       // start bit begins
            #(BIT_NS / 2);
            if (tx !== 1'b0) begin
                errors++;
                $error("TX: start bit not low at its centre");
                continue;
            end
            for (int i = 0; i < 8; i++) begin
                #(BIT_NS);
                b[i] = tx;
            end
            #(BIT_NS);
            if (tx !== 1'b1) begin
                errors++;
                $error("TX: stop bit not high");
            end
            received++;
            if (expected.size() == 0) begin
                errors++;
                $error("TX: unexpected byte %02h", b);
            end else begin
                logic [7:0] exp;
                exp = expected.pop_front();
                if (b !== exp) begin
                    errors++;
                    $error("TX: got %02h, expected %02h", b, exp);
                end
            end
        end
    end

    //--------------------------------------------------------------------------
    // Test sequence
    //--------------------------------------------------------------------------
    initial begin
        int n_random;
        int seed;
        n_random = 200;
        if ($value$plusargs("SEED=%d", seed)) void'($urandom(seed));
        if ($value$plusargs("N=%d", n_random)) ;

        #100 arst_n = 1;
        idle_bits(2);

        $display("[%0t] corner bytes", $time);
        send_byte(8'h00); send_byte(8'hFF); send_byte(8'h55);
        send_byte(8'hAA); send_byte(8'h01); send_byte(8'h80);
        idle_bits(3);

        $display("[%0t] %0d random bytes with random gaps", $time, n_random);
        repeat (n_random) begin
            send_byte($urandom);
            idle_bits($urandom_range(3));
        end

        $display("[%0t] 40-byte back-to-back burst", $time);
        repeat (40) send_byte($urandom);
        idle_bits(5);

        $display("[%0t] bad stop bit (must be dropped, frame_err set)", $time);
        send_byte(8'hC3, 0);
        idle_bits(3);
        send_byte(8'h3C);                        // line must recover afterwards

        // Wait for everything to come out of tx (or give up).
        fork
            wait (expected.size() == 0);
            #(50 * 10 * BIT_NS);
        join_any
        idle_bits(12);

        if (!frame_err) begin
            errors++;
            $error("frame_err was not set by the bad stop bit");
        end
        if (overflow) begin
            errors++;
            $error("overflow set: FIFO should never fill at equal baud rates");
        end

        $display("");
        $display("============ uart_bridge testbench summary ============");
        $display("  Bytes sent      : %0d", sent);
        $display("  Bytes received  : %0d", received);
        $display("  Still expected  : %0d", expected.size());
        $display("  frame_err       : %0b (expected 1)", frame_err);
        $display("  overflow        : %0b (expected 0)", overflow);
        $display("  Errors          : %0d", errors);
        if (errors == 0 && sent == received && expected.size() == 0)
            $display("  RESULT          : PASS");
        else
            $display("  RESULT          : FAIL");
        $display("=======================================================");
        $finish;
    end

    initial begin
        $dumpfile("dump.vcd");
        $dumpvars(0, tb_uart_bridge);
    end

endmodule
