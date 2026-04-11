// =============================================================================
//  tb_sdram_model.v — Testbench for sdram_model skeleton
//  Drives CKE low for 20 cycles, then high, then NOPs for 100 cycles.
//  Passes if no assertion fires.
//
//  Run with:
//    iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_model \
//        rtl/memory/sdram_model.v sim/tb_sdram_model.v
//    vvp sim/tb_sdram_model
// =============================================================================
`timescale 1ns/1ps

module tb_sdram_model;

    // -------------------------------------------------------------------------
    //  Clock generation — 100 MHz (10 ns period)
    // -------------------------------------------------------------------------
    reg clk = 0;
    always #5 clk = ~clk;

    // -------------------------------------------------------------------------
    //  SDRAM signal regs
    // -------------------------------------------------------------------------
    reg        cke   = 0;
    reg        cs_n  = 1;   // deselect by default
    reg        ras_n = 1;
    reg        cas_n = 1;
    reg        we_n  = 1;
    reg  [1:0] ba    = 0;
    reg [12:0] addr  = 0;
    reg  [1:0] dqm   = 2'b11;
    wire [15:0] dq;

    // -------------------------------------------------------------------------
    //  DUT
    // -------------------------------------------------------------------------
    sdram_model dut (
        .clk   (clk),
        .cke   (cke),
        .cs_n  (cs_n),
        .ras_n (ras_n),
        .cas_n (cas_n),
        .we_n  (we_n),
        .ba    (ba),
        .addr  (addr),
        .dqm   (dqm),
        .dq    (dq)
    );

    // -------------------------------------------------------------------------
    //  Test infrastructure
    // -------------------------------------------------------------------------
    integer pass_count = 0;
    integer fail_count = 0;

    initial begin
        $dumpfile("sim/tb_sdram_model.vcd");
        $dumpvars(0, tb_sdram_model);
    end

    // -------------------------------------------------------------------------
    //  NOP helper — assert CS=0 with RAS/CAS/WE all high
    // -------------------------------------------------------------------------
    task drive_nop;
        begin
            cs_n  = 0;
            ras_n = 1;
            cas_n = 1;
            we_n  = 1;
            ba    = 0;
            addr  = 0;
        end
    endtask

    // -------------------------------------------------------------------------
    //  ACTIVE command helper
    // -------------------------------------------------------------------------
    task act(input [1:0] bank, input [11:0] row);
        begin
            @(negedge clk);    // setup on falling edge
            cs_n  = 0;
            ras_n = 0;
            cas_n = 1;
            we_n  = 1;
            ba    = bank;
            addr  = {1'b0, row};
            @(posedge clk);
            drive_nop;
        end
    endtask

    // -------------------------------------------------------------------------
    //  PRECHARGE command helper
    // -------------------------------------------------------------------------
    task pre(input [1:0] bank, input allbanks);
        begin
            @(negedge clk);    // setup on falling edge
            cs_n  = 0;
            ras_n = 0;
            cas_n = 1;
            we_n  = 0;
            ba    = bank;
            addr  = allbanks ? 13'h400 : 13'h000;  // A10 = allbanks
            @(posedge clk);
            drive_nop;
        end
    endtask

    // -------------------------------------------------------------------------
    //  Main test sequence
    // -------------------------------------------------------------------------
    integer i;

    initial begin
        // --- Phase 1: CKE low for 20 cycles (power-up delay) ----------------
        cke  = 0;
        cs_n = 1;  // deselect
        for (i = 0; i < 20; i = i + 1)
            @(posedge clk);

        // --- Phase 2: CKE high, drive NOP for 100 cycles --------------------
        cke = 1;
        drive_nop;
        for (i = 0; i < 100; i = i + 1)
            @(posedge clk);

        // --- Test 1: NOP-only -----------------------------------------------
        pass_count = pass_count + 1;
        $display("OK   NOP-only sequence (100 cyc), no assertion");

        // --- Test 2: ACT / PRE bank state tracking --------------------------
        act(2'd0, 12'd5);      // ACTIVE bank 0, row 5
        @(posedge clk);        // wait for state to update
        if (dut.bank_active[0] == 1) begin
            pass_count = pass_count + 1;
            $display("OK   bank_active[0] = 1 after ACT");
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL bank_active[0] = %0d, expected 1", dut.bank_active[0]);
        end

        // Satisfy tRAS (3 cycles) — we already consumed 1 from act + 1 wait
        @(posedge clk);
        @(posedge clk);

        pre(2'd0, 1'b0);       // PRECHARGE bank 0
        @(posedge clk);        // wait for state to update
        if (dut.bank_active[0] == 0) begin
            pass_count = pass_count + 1;
            $display("OK   bank_active[0] = 0 after PRE");
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL bank_active[0] = %0d, expected 0", dut.bank_active[0]);
        end

        // --- Summary (before violation test) --------------------------------
        $display("--------------------------------------------------");
        if (fail_count == 0)
            $display("=== %0d/%0d tests passed (pre-violation) ===", pass_count, pass_count);
        else
            $display("*** %0d PASSED, %0d FAILED ***", pass_count, fail_count);

        // --- Deliberate timing violation test --------------------------------
        // ACT bank 0 row 1, then PRE after only 1 cycle (needs 3 for tRAS).
        $display("");
        $display("--- Deliberate tRAS violation test (expect FATAL below) ---");

        // ACT bank 0, row 1
        act(2'd0, 12'd1);
        // Only 1 cycle elapsed (from act's posedge). tRAS requires 3.
        // PRE immediately — should trigger tRAS FATAL
        pre(2'd0, 1'b0);

        // If we reach here, the model failed to detect the violation
        #100;
        $display("FAIL: timing violation was NOT detected!");
        fail_count = fail_count + 1;
        $finish;
    end

endmodule
