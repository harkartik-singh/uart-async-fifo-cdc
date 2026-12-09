`timescale 1ns/1ps
//------------------------------------------------------------------------------
// tb_async_fifo.sv
// Stress test for the asynchronous FIFO on its own.
//
// Two unrelated clocks (10 ns and 17 ns), random write/read requests, and
// four phases that push the FIFO into every corner: fill to full, drain to
// empty, fast-writer/slow-reader, slow-writer/fast-reader.
//
// Checking
//   - Scoreboard: a queue models the FIFO. Every accepted write is pushed,
//     every accepted read must match the oldest entry (data and order).
//   - Overflow/underflow: the DUT must never accept a write when the model
//     holds DEPTH items, or a read when the model is empty.
//   - Assertions: gray pointers change at most one bit per clock, reset
//     state is correct, rdata is never X when the FIFO isn't empty.
// Coverage: full, empty, write-while-full, read-while-empty, fill levels.
//------------------------------------------------------------------------------
module tb_async_fifo;

    localparam DATA_W = 8;
    localparam ADDR_W = 4;
    localparam DEPTH  = 1 << ADDR_W;

    // Unrelated clocks: 100 MHz write, ~58.8 MHz read
    logic wclk = 0, rclk = 0;
    always #5    wclk = ~wclk;
    always #8.5  rclk = ~rclk;

    logic              wrst_n = 0, rrst_n = 0;
    logic              winc = 0, rinc = 0;
    logic [DATA_W-1:0] wdata = '0;
    logic [DATA_W-1:0] rdata;
    logic              wfull, rempty;

    async_fifo #(.DATA_W (DATA_W), .ADDR_W (ADDR_W)) dut (.*);

    //--------------------------------------------------------------------------
    // Reference model and scoreboard
    //--------------------------------------------------------------------------
    logic [DATA_W-1:0] model [$];
    int writes, reads, errors;
    int write_pct = 50, read_pct = 50;      // request probability per cycle

    // Write side: an accepted write pushes onto the model.
    always @(posedge wclk) if (wrst_n && winc && !wfull) begin
        if (model.size() >= DEPTH) begin
            errors++;
            $error("OVERFLOW: write accepted while FIFO already held %0d items", DEPTH);
        end
        model.push_back(wdata);
        writes++;
    end

    // Read side: an accepted read must return the oldest item.
    always @(posedge rclk) if (rrst_n && rinc && !rempty) begin
        logic [DATA_W-1:0] exp;
        if (model.size() == 0) begin
            errors++;
            $error("UNDERFLOW: read accepted while FIFO was empty");
        end else begin
            exp = model.pop_front();
            if (rdata !== exp) begin
                errors++;
                $error("DATA: read %02h, expected %02h", rdata, exp);
            end
        end
        reads++;
    end

    //--------------------------------------------------------------------------
    // Stimulus: drive new requests just after each edge
    //--------------------------------------------------------------------------
    always @(posedge wclk) begin
        #1;
        winc  <= wrst_n && ($urandom_range(99) < write_pct);
        wdata <= $urandom;
    end

    always @(posedge rclk) begin
        #1;
        rinc <= rrst_n && ($urandom_range(99) < read_pct);
    end

    task automatic phase(string name, int wp, int rp, int cycles);
        $display("[%0t] phase: %s (write %0d%%, read %0d%%)", $time, name, wp, rp);
        write_pct = wp;
        read_pct  = rp;
        repeat (cycles) @(posedge wclk);
    endtask

    initial begin
        int seed;
        if ($value$plusargs("SEED=%d", seed)) void'($urandom(seed));

        // Release the two resets at different times, like real hardware.
        repeat (3) @(posedge wclk); wrst_n = 1;
        repeat (2) @(posedge rclk); rrst_n = 1;

        phase("fill to full",              100,   0,  100);
        phase("drain to empty",              0, 100,  100);
        phase("fast writer, slow reader",   90,  20, 3000);
        phase("slow writer, fast reader",   20,  90, 3000);
        phase("random",                     50,  50, 5000);
        phase("final drain",                 0, 100,  200);

        $display("");
        $display("============ async_fifo testbench summary ============");
        $display("  Writes accepted : %0d", writes);
        $display("  Reads accepted  : %0d", reads);
        $display("  Left in model   : %0d", model.size());
        $display("  Errors          : %0d", errors);
`ifndef NO_COV
        $display("  Coverage write  : %6.2f %%", cg_w.get_coverage());
        $display("  Coverage read   : %6.2f %%", cg_r.get_coverage());
`endif
        if (errors == 0 && reads > 0 && model.size() == 0)
            $display("  RESULT          : PASS");
        else
            $display("  RESULT          : FAIL");
        $display("=====================================================");
        $finish;
    end

    //--------------------------------------------------------------------------
    // Assertions
    //--------------------------------------------------------------------------
    // Gray-code pointers: at most one bit changes per clock. This is the
    // property that makes it safe to synchronize them.
    a_wptr_gray: assert property (@(posedge wclk) disable iff (!wrst_n)
        $onehot0(dut.wptr ^ $past(dut.wptr)))
        else $error("[SVA] wptr changed more than one bit");

    a_rptr_gray: assert property (@(posedge rclk) disable iff (!rrst_n)
        $onehot0(dut.rptr ^ $past(dut.rptr)))
        else $error("[SVA] rptr changed more than one bit");

    // Reset leaves the FIFO empty and not full.
    a_reset_w: assert property (@(posedge wclk) !wrst_n |=> !wfull)
        else $error("[SVA] wfull set coming out of reset");
    a_reset_r: assert property (@(posedge rclk) !rrst_n |=> rempty)
        else $error("[SVA] rempty clear coming out of reset");

    // Data at the output is never unknown when the FIFO says it has data.
    a_rdata_known: assert property (@(posedge rclk) disable iff (!rrst_n)
        !rempty |-> !$isunknown(rdata))
        else $error("[SVA] rdata is X/Z while not empty");

    //--------------------------------------------------------------------------
    // Functional coverage
    //--------------------------------------------------------------------------
`ifndef NO_COV
    covergroup cg_write @(posedge wclk);
        option.per_instance = 1;
        cp_full:      coverpoint wfull iff (wrst_n) { bins not_full = {0}; bins full = {1}; }
        cp_blocked:   coverpoint (winc && wfull) iff (wrst_n) { bins write_while_full = {1}; }
        cp_level:     coverpoint model.size() iff (wrst_n) {
            bins empty    = {0};
            bins low      = {[1:DEPTH/2-1]};
            bins high     = {[DEPTH/2:DEPTH-2]};
            bins one_left = {DEPTH-1};
            bins full     = {DEPTH};
        }
    endgroup

    covergroup cg_read @(posedge rclk);
        option.per_instance = 1;
        cp_empty:   coverpoint rempty iff (rrst_n) { bins not_empty = {0}; bins empty = {1}; }
        cp_blocked: coverpoint (rinc && rempty) iff (rrst_n) { bins read_while_empty = {1}; }
        cp_wrap:    coverpoint dut.rbin[ADDR_W] iff (rrst_n) { bins lap0 = {0}; bins lap1 = {1}; }
    endgroup

    cg_write cg_w = new();
    cg_read  cg_r = new();
`endif

    initial begin
        $dumpfile("dump.vcd");
        $dumpvars(0, tb_async_fifo);
    end

endmodule
